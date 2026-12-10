import Foundation

/// AlkuGram: the Python side of `.plugin` support — exteraGram's plugin API, reimplemented for iOS on top of
/// pocketpy. `host` is the dispatcher the app talks to; `modules` are served to `import` by path.
///
/// The send-message hook, message context menu items, settings pages, bulletins, sending text, scheduling,
/// `re`, `requests` and `threading` shims are here, and `send_request` calls the Telegram API as the signed-in
/// account. Android and Java modules (`java`, `android`, `org.telegram…`, `hook_utils`) do not exist, so a
/// plugin that imports them fails to load with an explanation instead of half-working.
enum AlkuGramPythonSources {
    static let host = #"""
import json
import _alku
import _alku_compat

_plugins = {}
_send_hooks = []
_menu_items = {}
_menu_counter = [0]
_scheduled = {}
_schedule_counter = [0]
_settings_cache = {}
_loading = [None]
_current_dialog = [None]
# The plugin whose code is running now. Timers and API callbacks it starts are tagged with it, so they stop
# when the plugin is turned off or deleted, and native state it set (alkugram_ui) is undone.
_owner = [None]
_scheduled_owner = {}
_api_owner = {}

def _run_as(pid, fn, *args):
    # No try/finally: pocketpy doesn't support it.
    previous = _owner[0]
    _owner[0] = pid
    try:
        result = fn(*args)
    except Exception as e:
        _owner[0] = previous
        raise e
    _owner[0] = previous
    return result

def native(command, value):
    return _alku.native(command, json.dumps(value))

def log(pid, level, text):
    native("log", {"id": pid, "level": level, "text": text})

class Logger:
    def __init__(self, pid):
        self.pid = pid
    def _write(self, level, args):
        log(self.pid, level, " ".join([str(a) for a in args]))
    def debug(self, *args):
        self._write("debug", args)
    def info(self, *args):
        self._write("info", args)
    def warning(self, *args):
        self._write("warning", args)
    def warn(self, *args):
        self._write("warning", args)
    def error(self, *args):
        self._write("error", args)
    def exception(self, *args):
        self._write("error", args)
    def dump(self, obj):
        self._write("debug", [repr(obj)])

def _settings(pid):
    if pid not in _settings_cache:
        raw = _alku.native("settings_load", json.dumps({"id": pid}))
        values = {}
        if raw:
            values = json.loads(raw)
        _settings_cache[pid] = values
    return _settings_cache[pid]

def get_setting(pid, key, default):
    values = _settings(pid)
    if key in values:
        return values[key]
    return default

def set_setting(pid, key, value):
    values = _settings(pid)
    values[key] = value
    native("settings_save", {"id": pid, "values": values})

def register_send(plugin, priority):
    for entry in _send_hooks:
        if entry[1] == plugin.id:
            return
    _send_hooks.append([priority, plugin.id])

def add_menu_item(plugin, data):
    _menu_counter[0] += 1
    item_id = data.item_id
    if not item_id:
        item_id = plugin.id + "-" + str(_menu_counter[0])
    _menu_items[item_id] = [plugin.id, data]
    return item_id

def remove_menu_item(item_id):
    if item_id in _menu_items:
        del _menu_items[item_id]

def schedule(fn, delay_ms):
    _schedule_counter[0] += 1
    token = _schedule_counter[0]
    _scheduled[token] = fn
    if _owner[0] is not None:
        _scheduled_owner[token] = _owner[0]
    native("schedule", {"token": token, "delay": delay_ms})

def run_scheduled(payload):
    token = int(payload)
    if token in _scheduled:
        fn = _scheduled[token]
        del _scheduled[token]
        pid = _scheduled_owner.pop(token, None)
        if pid is not None and pid not in _plugins:
            return ""
        try:
            _run_as(pid, fn)
        except Exception as e:
            log(pid or "", "error", "scheduled task: " + str(e))
    return ""

_api_callbacks = {}

def register_api_callback(token, fn):
    _api_callbacks[token] = fn
    if _owner[0] is not None:
        _api_owner[token] = _owner[0]

def clear_api_callback(token):
    if token in _api_callbacks:
        del _api_callbacks[token]
    _api_owner.pop(token, None)

def api_result(payload):
    data = json.loads(payload)
    token = data.get("token")
    fn = _api_callbacks.pop(token, None)
    pid = _api_owner.pop(token, None)
    if fn is None or (pid is not None and pid not in _plugins):
        return ""
    try:
        _run_as(pid, fn, data.get("result"), data.get("error"))
    except Exception as e:
        log("", "error", "send_request: " + str(e))
    return ""

def _find_plugin_class(module):
    import base_plugin
    found = None
    for name in dir(module):
        value = getattr(module, name)
        if isinstance(value, type) and value is not base_plugin.BasePlugin and issubclass(value, base_plugin.BasePlugin):
            found = value
    return found

def load_plugin(payload):
    data = json.loads(payload)
    pid = data["id"]
    module = __import__(data["module"])
    cls = _find_plugin_class(module)
    if cls is None:
        raise ValueError("no class derived from BasePlugin")
    _loading[0] = pid
    try:
        plugin = cls()
    except Exception as e:
        _loading[0] = None
        raise e
    _loading[0] = None
    plugin.id = pid
    plugin.logger = Logger(pid)
    _plugins[pid] = plugin
    _run_as(pid, plugin.on_plugin_load)
    return "ok"

def unload_plugin(pid):
    if pid in _plugins:
        plugin = _plugins[pid]
        del _plugins[pid]
        try:
            _run_as(pid, plugin.on_plugin_unload)
        except Exception as e:
            log(pid, "error", "on_plugin_unload: " + str(e))
    for token in list(_scheduled_owner.keys()):
        if _scheduled_owner[token] == pid:
            del _scheduled_owner[token]
            if token in _scheduled:
                del _scheduled[token]
    for token in list(_api_owner.keys()):
        if _api_owner[token] == pid:
            del _api_owner[token]
            if token in _api_callbacks:
                del _api_callbacks[token]
    # Whatever native look the plugin turned on goes away with it, even if its on_plugin_unload forgot.
    native("plugin_unloaded", {"id": pid})
    i = len(_send_hooks) - 1
    while i >= 0:
        if _send_hooks[i][1] == pid:
            _send_hooks.pop(i)
        i -= 1
    for item_id in list(_menu_items.keys()):
        if _menu_items[item_id][0] == pid:
            del _menu_items[item_id]
    if pid in _settings_cache:
        del _settings_cache[pid]
    if pid in _player_handlers:
        del _player_handlers[pid]
    return ""

def has_send_hooks(payload):
    if len(_send_hooks) > 0:
        return "1"
    return ""

class SendMessageParams:
    def __init__(self, data):
        self.message = data["text"]
        self.peer = data["peer"]
        self.replyToMsg = MessageObject(data["reply"]) if data.get("reply") else None
        self.replyToTopMsg = None
        self.entities = _entities_in(data.get("entities"))
        self.caption = None
        self.notify = True
        self.scheduleDate = 0
        # AlkuGram: True keeps the reply bar above the composer after this message is sent.
        self.keep_reply = False

def _entities_in(items):
    from org.telegram.tgnet import JList, from_json
    if not items:
        return JList([])
    try:
        return from_json(items)
    except Exception:
        return JList([])

def _entities_out(value):
    from org.telegram.tgnet import to_json
    if value is None:
        return []
    try:
        items = to_json(value)
    except Exception:
        return None
    if not isinstance(items, list):
        return None
    return items

def on_send(payload):
    import base_plugin
    data = json.loads(payload)
    _current_dialog[0] = data["peer"]
    params = SendMessageParams(data)
    entities_before = _entities_out(params.entities)
    action = "keep"
    hooks = sorted(_send_hooks, key=lambda entry: -entry[0])
    for entry in hooks:
        pid = entry[1]
        if pid not in _plugins:
            continue
        try:
            result = _run_as(pid, _plugins[pid].on_send_message_hook, data["account"], params)
        except Exception as e:
            log(pid, "error", "on_send_message_hook: " + str(e))
            continue
        if result is None:
            continue
        strategy = result.strategy
        if strategy == base_plugin.HookStrategy.CANCEL:
            return json.dumps({"action": "cancel"})
        if strategy == base_plugin.HookStrategy.MODIFY or strategy == base_plugin.HookStrategy.MODIFY_FINAL:
            if result.params is not None:
                params = result.params
            action = "modify"
            if strategy == base_plugin.HookStrategy.MODIFY_FINAL:
                break
    text = params.message
    if not isinstance(text, str):
        text = data["text"]
    keep_reply = getattr(params, "keep_reply", False) == True
    reply = {"action": action, "text": text, "keep_reply": keep_reply}
    # AlkuGram: entities a plugin set (Telegram's UTF-16 offsets) go back with the text, so styled text is sent as a
    # normal local message instead of a plugin cancelling it and re-sending through the API.
    if action == "modify":
        entities_after = _entities_out(getattr(params, "entities", None))
        if entities_after is not None and entities_after != entities_before:
            reply["entities"] = entities_after
    return json.dumps(reply)

def menu_items(payload):
    result = []
    for item_id in _menu_items:
        entry = _menu_items[item_id]
        menu_data = entry[1]
        if menu_data.menu_type == payload:
            subtext = menu_data.subtext
            result.append({"id": item_id, "text": str(menu_data.text), "subtext": "" if subtext is None else str(subtext), "priority": menu_data.priority})
    result = sorted(result, key=lambda item: -item["priority"])
    return json.dumps(result)

class PeerRef:
    def __init__(self, dialog_id):
        self.user_id = 0
        self.chat_id = 0
        self.channel_id = 0
        if dialog_id > 0:
            self.user_id = dialog_id
        elif dialog_id <= -1000000000000:
            self.channel_id = -dialog_id - 1000000000000
        elif dialog_id < 0:
            self.chat_id = -dialog_id

class MessageOwner:
    def __init__(self, data):
        self.id = data["id"]
        self.message = data["text"]
        self.dialog_id = data["dialog_id"]
        self.date = data["date"]
        self.out = data["outgoing"]
        self.from_id = PeerRef(data.get("from_id") or 0)
        self.peer_id = PeerRef(data["dialog_id"])

class MessageObject:
    def __init__(self, data):
        self.messageOwner = MessageOwner(data)
        self.messageText = data["text"]
        self.data = data
    def getId(self):
        return self.data["id"]
    def getDialogId(self):
        return self.data["dialog_id"]
    def getFromChatId(self):
        return self.data["from_id"]
    def getSenderId(self):
        return self.data["from_id"]
    def getChatId(self):
        return self.data["dialog_id"]
    def isOut(self):
        return self.data["outgoing"]
    def isOutOwner(self):
        return self.data["outgoing"]

def menu_click(payload):
    data = json.loads(payload)
    item_id = data["id"]
    if item_id not in _menu_items:
        return ""
    entry = _menu_items[item_id]
    context = {"account": 0}
    if "message" in data:
        message = MessageObject(data["message"])
        context["message"] = message
        context["dialog_id"] = data["message"]["dialog_id"]
        _current_dialog[0] = data["message"]["dialog_id"]
        context["dialogId"] = data["message"]["dialog_id"]
    if entry[0] not in _plugins:
        return ""
    try:
        _run_as(entry[0], entry[1].on_click, context)
    except Exception as e:
        log(entry[0], "error", "menu item: " + str(e))
    return ""

def _setting_rows(pid):
    if pid not in _plugins:
        return []
    rows = _plugins[pid].create_settings()
    if rows is None:
        return []
    return rows

def settings(pid):
    import ui.settings as s
    result = []
    for row in _setting_rows(pid):
        kind = getattr(row, "_kind", "unknown")
        item = {"type": kind, "text": str(getattr(row, "text", "") or "")}
        subtext = getattr(row, "subtext", None)
        if subtext is not None:
            item["subtext"] = str(subtext)
        key = getattr(row, "key", None)
        if key is not None:
            item["key"] = key
            item["value"] = get_setting(pid, key, getattr(row, "default", None))
        items = getattr(row, "items", None)
        if items is not None:
            item["items"] = [str(x) for x in items]
        result.append(item)
    return json.dumps(result)

def settings_set(payload):
    data = json.loads(payload)
    pid = data["id"]
    key = data["key"]
    value = data["value"]
    # A deleted or disabled plugin keeps no settings: a page left open must not write them back.
    if pid not in _plugins:
        return ""
    set_setting(pid, key, value)
    for row in _setting_rows(pid):
        if getattr(row, "key", None) == key:
            callback = getattr(row, "on_change", None)
            if callback is not None:
                try:
                    _run_as(pid, callback, value)
                except Exception as e:
                    log(pid, "error", "on_change: " + str(e))
    return ""

# alkugram_player: the functions each plugin gave the music player (button taps, its event listener, its music
# services, result callbacks), by plugin. The app calls player_invoke to run one; unloading the plugin drops them.
_player_handlers = {}
_player_counter = [0]

def player_slot(pid):
    slot = _player_handlers.get(pid)
    if slot is None:
        slot = {"buttons": {}, "providers": {}, "listener": None, "callbacks": {}}
        _player_handlers[pid] = slot
    return slot

def player_callback(pid, fn):
    _player_counter[0] += 1
    token = _player_counter[0]
    if fn is not None:
        player_slot(pid)["callbacks"][str(token)] = fn
    return token

def player_invoke(payload):
    data = json.loads(payload)
    pid = data.get("owner")
    if pid not in _plugins or pid not in _player_handlers:
        return ""
    slot = _player_handlers[pid]
    kind = data.get("kind")
    if kind == "search" or kind == "resolve":
        provider = slot["providers"].get(data.get("provider"))
        if provider is None:
            return json.dumps({"error": "no such service"})
        try:
            if kind == "search":
                result = _run_as(pid, provider["search"], data.get("query", ""), data.get("page", 0))
                if result is None:
                    result = []
                return json.dumps(list(result))
            fn = provider.get("resolve")
            if fn is None:
                return ""
            result = _run_as(pid, fn, data.get("track"))
            if result is None:
                return ""
            return json.dumps(result)
        except Exception as e:
            log(pid, "error", "player " + str(kind) + ": " + str(e))
            return json.dumps({"error": str(e)})
    fn = None
    args = []
    if kind == "button":
        fn = slot["buttons"].get(data.get("id"))
        args = [data.get("track")]
    elif kind == "event":
        fn = slot["listener"]
        args = [data.get("event"), data.get("data")]
    elif kind == "callback":
        fn = slot["callbacks"].pop(str(data.get("token")), None)
        args = [data.get("result")]
    if fn is not None:
        try:
            _run_as(pid, fn, *args)
        except Exception as e:
            log(pid, "error", "player " + str(kind) + ": " + str(e))
    return ""

def settings_click(payload):
    data = json.loads(payload)
    rows = _setting_rows(data["id"])
    index = data["index"]
    if index < len(rows):
        callback = getattr(rows[index], "on_click", None)
        if callback is not None:
            try:
                _run_as(data["id"], callback, None)
            except Exception as e:
                log(data["id"], "error", "on_click: " + str(e))
    return ""
"""#

    static let modules: [String: String] = [
        "base_plugin.py": #"""
import _alku_host as _host

class HookStrategy:
    DEFAULT = 0
    CANCEL = 1
    MODIFY = 2
    MODIFY_FINAL = 3

class HookResult:
    def __init__(self, strategy=0, request=None, response=None, update=None, updates=None, params=None):
        self.strategy = strategy
        self.request = request
        self.response = response
        self.update = update
        self.updates = updates
        self.params = params

class AppEvent:
    START = "START"
    STOP = "STOP"
    PAUSE = "PAUSE"
    RESUME = "RESUME"

class MenuItemType:
    MESSAGE_CONTEXT_MENU = "MESSAGE_CONTEXT_MENU"
    DRAWER_MENU = "DRAWER_MENU"
    MAIN_MENU = "MAIN_MENU"
    CHAT_ACTION_MENU = "CHAT_ACTION_MENU"
    PROFILE_ACTION_MENU = "PROFILE_ACTION_MENU"

class MenuItemData:
    def __init__(self, menu_type=None, text="", on_click=None, item_id=None, icon=None, subtext=None, condition=None, priority=0):
        self.menu_type = menu_type
        self.text = text
        self.on_click = on_click
        self.item_id = item_id
        self.icon = icon
        self.subtext = subtext
        self.condition = condition
        self.priority = priority

class BasePlugin:
    def __init__(self):
        pid = _host._loading[0]
        self.id = pid if pid is not None else ""
        self.logger = _host.Logger(self.id)

    def on_plugin_load(self):
        pass

    def on_plugin_unload(self):
        pass

    def on_app_event(self, event_type):
        pass

    def create_settings(self):
        return []

    def get_setting(self, key, default=None):
        return _host.get_setting(self.id, key, default)

    def set_setting(self, key, value, reload_settings=False):
        _host.set_setting(self.id, key, value)

    def export_settings(self):
        settings = _host._settings(self.id)
        copied = {}
        for key in settings:
            copied[key] = settings[key]
        return copied

    def import_settings(self, settings, reload_settings=True):
        for key in settings:
            _host.set_setting(self.id, key, settings[key])

    def log(self, message):
        self.logger.info(message)

    def add_on_send_message_hook(self, priority=0):
        _host.register_send(self, priority)

    def add_hook(self, name, match_substring=False, priority=0):
        self.logger.warning("add_hook(" + str(name) + ") is not supported on iOS")

    def add_menu_item(self, data):
        return _host.add_menu_item(self, data)

    def remove_menu_item(self, item_id):
        _host.remove_menu_item(item_id)

    def on_send_message_hook(self, account, params):
        return HookResult()

    def pre_request_hook(self, request_name, account, request):
        return HookResult()

    def post_request_hook(self, request_name, account, response, error):
        return HookResult()

    def on_update_hook(self, update_name, account, update):
        return HookResult()

    def on_updates_hook(self, container_name, account, updates):
        return HookResult()
"""#,
        "ui/__init__.py": "",
        "ui/settings.py": #"""
class _Row:
    _kind = "unknown"

class Header(_Row):
    _kind = "header"
    def __init__(self, text="", **kwargs):
        self.text = text

class Divider(_Row):
    _kind = "divider"
    def __init__(self, text=None, **kwargs):
        self.text = text

class Text(_Row):
    _kind = "text"
    def __init__(self, text="", icon=None, accent=False, red=False, on_click=None, create_sub_fragment=None, subtext=None, **kwargs):
        self.text = text
        self.icon = icon
        self.accent = accent
        self.red = red
        self.on_click = on_click
        self.subtext = subtext

class Switch(_Row):
    _kind = "switch"
    def __init__(self, key="", text="", default=False, subtext=None, icon=None, on_change=None, on_long_click=None, **kwargs):
        self.key = key
        self.text = text
        self.default = default
        self.subtext = subtext
        self.icon = icon
        self.on_change = on_change

class Input(_Row):
    _kind = "input"
    def __init__(self, key="", text="", default="", subtext=None, icon=None, on_change=None, **kwargs):
        self.key = key
        self.text = text
        self.default = default
        self.subtext = subtext
        self.icon = icon
        self.on_change = on_change

class EditText(_Row):
    _kind = "input"
    def __init__(self, key="", hint="", default="", multiline=False, max_length=None, mask=None, on_change=None, **kwargs):
        self.key = key
        self.text = hint
        self.default = default
        self.on_change = on_change

class Selector(_Row):
    _kind = "selector"
    def __init__(self, key="", text="", default=0, items=None, icon=None, on_change=None, **kwargs):
        self.key = key
        self.text = text
        self.default = default
        self.items = items if items is not None else []
        self.icon = icon
        self.on_change = on_change
"""#,
        "ui/bulletin.py": #"""
import _alku_host as _host

class BulletinHelper:
    DURATION_SHORT = 1500
    DURATION_LONG = 2750
    DURATION_PROLONG = 5000

    @staticmethod
    def show_info(message, fragment=None):
        _host.native("toast", {"text": str(message)})

    @staticmethod
    def show_error(message, fragment=None):
        _host.native("toast", {"text": str(message)})

    @staticmethod
    def show_success(message, fragment=None):
        _host.native("toast", {"text": str(message)})

    @staticmethod
    def show_simple(text, icon_res_id=0, fragment=None):
        _host.native("toast", {"text": str(text)})

    @staticmethod
    def show_two_line(title, subtitle, icon_res_id=0, fragment=None):
        _host.native("toast", {"text": str(title) + "\n" + str(subtitle)})

    @staticmethod
    def show_with_button(text, icon_res_id=0, button_text="", on_click=None, fragment=None, duration=5000):
        _host.native("toast", {"text": str(text)})

    @staticmethod
    def show_undo(text, on_undo=None, on_action=None, subtitle=None, fragment=None):
        _host.native("toast", {"text": str(text)})
        if on_action is not None:
            _host.schedule(on_action, 3000)

    @staticmethod
    def show_copied_to_clipboard(message=None, fragment=None):
        _host.native("toast", {"text": str(message) if message is not None else "Copied"})

    @staticmethod
    def show_link_copied(is_private_link_info=False, fragment=None):
        _host.native("toast", {"text": "Link copied"})
"""#,
        "__future__.py": #"""
annotations = None
division = None
print_function = None
absolute_import = None
"""#,
        "html.py": #"""
def escape(s, quote=True):
    s = str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    if quote:
        s = s.replace('"', "&quot;").replace("'", "&#x27;")
    return s

def unescape(s):
    s = str(s)
    for a, b in (("&lt;", "<"), ("&gt;", ">"), ("&quot;", '"'), ("&#x27;", "'"), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")):
        s = s.replace(a, b)
    return s
"""#,
        "org/__init__.py": "",
        "org/telegram/__init__.py": "",
        "org/telegram/tgnet/__init__.py": #"""
import json
import _alku_host as _host

# AlkuGram: Android's TLRPC classes, emulated. `TLRPC.TL_contacts_resolveUsername()` is a Python object of a
# class made on first use; `send_request` turns it into the JSON request AlkuGram's API bridge sends, and turns
# the JSON reply back into these objects. Unset TL fields read as None, like Java's null/0/false.

def _is_field(name):
    if not name or name[0] == "_":
        return False
    for ch in name:
        if not (ch == "_" or ("a" <= ch and ch <= "z") or ("0" <= ch and ch <= "9")):
            return False
    return True

class TLObject:
    _tl = ""
    _java = ""
    _abstract = True
    _vectors = ()
    _optional_vectors = ()

    def __init__(self):
        for name in type(self)._vectors:
            setattr(self, name, JList())

    def __getattr__(self, name):
        if _is_field(name):
            return None
        raise AttributeError(name)

    def __repr__(self):
        return "<" + str(type(self)._java) + ">"

class TLError(TLObject):
    _java = "TL_error"
    _tl = "error"

    def __init__(self, code=0, text=""):
        self.code = code
        self.text = text

    def __str__(self):
        return str(self.text)

class JList:
    def __init__(self, items=None):
        self.items = [] if items is None else list(items)
    def size(self):
        return len(self.items)
    def get(self, index):
        return self.items[index]
    def set(self, index, value):
        self.items[index] = value
    def add(self, a, b=None):
        if b is None:
            self.items.append(a)
        else:
            self.items.insert(a, b)
        return True
    def append(self, value):
        self.items.append(value)
    def addAll(self, values):
        for value in values:
            self.items.append(value)
    def remove(self, value):
        if isinstance(value, int) and not isinstance(value, bool) and value < len(self.items):
            return self.items.pop(value)
        if value in self.items:
            self.items.remove(value)
    def isEmpty(self):
        return len(self.items) == 0
    def contains(self, value):
        return value in self.items
    def indexOf(self, value):
        return self.items.index(value) if value in self.items else -1
    def clear(self):
        self.items = []
    def __len__(self):
        return len(self.items)
    def __getitem__(self, index):
        return self.items[index]
    def __iter__(self):
        return iter(self.items)
    def __repr__(self):
        return repr(self.items)

_classes = {}
_ns = {}

def _class(java_name):
    cls = _classes.get(java_name)
    if cls is not None:
        return cls
    base = TLObject
    info = None
    if java_name.startswith("TL_"):
        raw = _host._alku.native("tl_info", json.dumps({"java": java_name}))
        if raw:
            info = json.loads(raw)
            result_type = info.get("type")
            if result_type and not info.get("function"):
                base = _class(result_type.replace(".", "_"))
    _ns["_B"] = base
    exec("class " + java_name + "(_B):\n    pass\n", _ns)
    cls = _ns[java_name]
    cls._java = java_name
    cls._abstract = not java_name.startswith("TL_")
    if info is not None:
        cls._tl = info["name"]
        cls._vectors = tuple(info.get("vectors") or [])
        cls._optional_vectors = tuple(info.get("optionalVectors") or [])
    elif java_name.startswith("TL_"):
        cls._tl = java_name[3:]
    _classes[java_name] = cls
    return cls

class _TLRPCNamespace:
    def __getattr__(self, name):
        if name.startswith("__"):
            raise AttributeError(name)
        return _class(name)

TLRPC = _TLRPCNamespace()

class ConnectionsManager:
    RequestFlagEnableUnauthorized = 1
    RequestFlagFailOnServerErrors = 2
    RequestFlagCanCompress = 4
    RequestFlagWithoutLogin = 8
    RequestFlagTryDifferentDc = 16
    RequestFlagForceDownload = 32
    RequestFlagInvokeAfter = 64
    RequestFlagNeedQuickAck = 128
    ConnectionTypeGeneric = 1

    def sendRequest(self, request, callback=None, flags=None, connection_type=None):
        import client_utils
        return client_utils.send_request(request, callback)

    def cancelRequest(self, token, notify=False):
        import client_utils
        client_utils.cancel_request(token)

_CHANNEL_SHIFT = 1000000000000

def to_json(value):
    if isinstance(value, TLObject):
        cls = type(value)
        name = cls._tl
        data = {"_": name}
        for key, item in value.__dict__.items():
            if key.startswith("_") or item is None:
                continue
            if isinstance(item, JList) and len(item.items) == 0 and key in cls._optional_vectors:
                continue
            data[key] = to_json(item)
        # Input peers built by hand often carry no access hash; the API bridge fills it in from a dialog id.
        if not data.get("access_hash"):
            if name == "inputPeerUser" or name == "inputUser":
                return int(data.get("user_id") or 0)
            if name == "inputPeerChannel" or name == "inputChannel":
                return -_CHANNEL_SHIFT - int(data.get("channel_id") or 0)
        if name == "inputPeerChat":
            return -int(data.get("chat_id") or 0)
        if name == "inputPeerSelf" or name == "inputUserSelf":
            return "self"
        return data
    if isinstance(value, JList):
        return [to_json(item) for item in value.items]
    if isinstance(value, (list, tuple)):
        return [to_json(item) for item in value]
    if isinstance(value, dict):
        data = {}
        for key in value:
            data[key] = to_json(value[key])
        return data
    if isinstance(value, bool):
        return value
    if isinstance(value, int) and (value > 9007199254740991 or value < -9007199254740991):
        return str(value)
    return value

def _is_long_key(key):
    return key == "id" or key == "access_hash" or key == "hash" or key.endswith("_id") or key.endswith("_hash")

def from_json(value, key=None):
    if isinstance(value, dict):
        name = value.get("_")
        if name is None:
            data = {}
            for k in value:
                data[k] = from_json(value[k], k)
            return data
        obj = _class("TL_" + name.replace(".", "_"))()
        for k in value:
            if k != "_":
                setattr(obj, k, from_json(value[k], k))
        return obj
    if isinstance(value, list):
        return JList([from_json(item, key) for item in value])
    if isinstance(value, str) and key is not None and _is_long_key(key):
        text = value[1:] if value.startswith("-") else value
        if text.isdigit():
            return int(value)
    return value

def error_object(error):
    if error is None:
        return None
    if isinstance(error, dict):
        return TLError(error.get("code", 400), error.get("text", ""))
    return TLError(400, str(error))

def peer_object(query):
    raw = _host._alku.native("peer_info", json.dumps(query))
    if not raw:
        return None
    return from_json(json.loads(raw))

class TLRPCUtils:
    pass
"""#,
        "_alku_compat.py": #"""
import builtins

# AlkuGram: CPython str/dict methods and builtins that pocketpy 2.2 lacks, which plugins use freely.
_native_lower = str.lower
_native_upper = str.upper

def _lower_code(o):
    if 0x41 <= o and o <= 0x5A:
        return o + 32
    if (0xC0 <= o and o <= 0xDE and o != 0xD7) or (0x391 <= o and o <= 0x3AB and o != 0x3A2) or (0x410 <= o and o <= 0x42F):
        return o + 32
    if 0x400 <= o and o <= 0x40F:
        return o + 80
    if 0x100 <= o and o <= 0x17F and o % 2 == 0:
        return o + 1
    return o

def _upper_code(o):
    if 0x61 <= o and o <= 0x7A:
        return o - 32
    if (0xE0 <= o and o <= 0xFE and o != 0xF7) or (0x3B1 <= o and o <= 0x3CB and o != 0x3C2) or (0x430 <= o and o <= 0x44F):
        return o - 32
    if 0x450 <= o and o <= 0x45F:
        return o - 80
    if 0x100 <= o and o <= 0x17F and o % 2 == 1:
        return o - 1
    return o

def _is_ascii(s):
    for c in s:
        if ord(c) > 127:
            return False
    return True

def _str_lower(self):
    if _is_ascii(self):
        return _native_lower(self)
    return "".join([chr(_lower_code(ord(c))) for c in self])

def _str_upper(self):
    if _is_ascii(self):
        return _native_upper(self)
    return "".join([chr(_upper_code(ord(c))) for c in self])

str.lower = _str_lower
str.upper = _str_upper

# pocketpy's str.encode takes no arguments, so encode("utf-16-le") (how plugins count Telegram's UTF-16 entity
# offsets) raised and sent such plugins down their slow fallback.
_native_encode = str.encode

def _str_encode(self, encoding="utf-8", errors="strict"):
    enc = str(encoding).lower().replace("_", "-")
    if enc == "utf-8" or enc == "utf8":
        return _native_encode(self)
    if enc == "utf-16-le" or enc == "utf-16le" or enc == "utf-16-be" or enc == "utf-16be" or enc == "utf-16" or enc == "utf16":
        big = enc.endswith("be")
        out = [0xFF, 0xFE] if (enc == "utf-16" or enc == "utf16") else []
        for ch in self:
            o = ord(ch)
            units = [o]
            if o >= 0x10000:
                o -= 0x10000
                units = [0xD800 + (o >> 10), 0xDC00 + (o & 0x3FF)]
            for u in units:
                if big:
                    out.append(u >> 8)
                    out.append(u & 255)
                else:
                    out.append(u & 255)
                    out.append(u >> 8)
        return bytes(out)
    if enc == "ascii" or enc == "latin-1" or enc == "latin1" or enc == "iso-8859-1":
        limit = 128 if enc == "ascii" else 256
        out = []
        for ch in self:
            o = ord(ch)
            if o >= limit:
                if errors == "ignore":
                    continue
                if errors == "replace":
                    o = 63
                else:
                    raise ValueError("'" + enc + "' codec can't encode character")
            out.append(o)
        return bytes(out)
    raise ValueError("unknown encoding: " + str(encoding))

str.encode = _str_encode

def _is_letter(c):
    o = ord(c)
    if o < 128:
        return (0x41 <= o and o <= 0x5A) or (0x61 <= o and o <= 0x7A)
    if o == 0xD7 or o == 0xF7:
        return False
    return (0xC0 <= o and o <= 0x24F) or (0x370 <= o and o <= 0x3FF) or (0x400 <= o and o <= 0x52F) or (0x531 <= o and o <= 0x58F) or (0x5D0 <= o and o <= 0x5EA) or (0x620 <= o and o <= 0x64A) or (0x3040 <= o and o <= 0x30FF) or (0x4E00 <= o and o <= 0x9FFF) or (0xAC00 <= o and o <= 0xD7AF)

def _all(s, test):
    if len(s) == 0:
        return False
    for c in s:
        if not test(c):
            return False
    return True

def _str_isdigit(self):
    return _all(self, lambda c: "0" <= c and c <= "9")

def _str_isalpha(self):
    return _all(self, _is_letter)

def _str_isalnum(self):
    return _all(self, lambda c: _is_letter(c) or ("0" <= c and c <= "9"))

def _str_isspace(self):
    return _all(self, lambda c: c in " \t\n\r\x0b\x0c   ")

def _str_isupper(self):
    cased = False
    for c in self:
        if _is_letter(c):
            if c != c.upper():
                return False
            cased = True
    return cased

def _str_islower(self):
    cased = False
    for c in self:
        if _is_letter(c):
            if c != c.lower():
                return False
            cased = True
    return cased

def _str_isascii(self):
    return _is_ascii(self)

def _str_isidentifier(self):
    if len(self) == 0 or ("0" <= self[0] and self[0] <= "9"):
        return False
    return _all(self, lambda c: c == "_" or _is_letter(c) or ("0" <= c and c <= "9"))

def _str_capitalize(self):
    if len(self) == 0:
        return self
    return self[0].upper() + self[1:].lower()

def _str_title(self):
    out = []
    previous = False
    for c in self:
        letter = _is_letter(c)
        out.append(c.lower() if previous and letter else c.upper())
        previous = letter
    return "".join(out)

def _str_istitle(self):
    return len(self) > 0 and _str_title(self) == self and self.lower() != self

def _str_swapcase(self):
    return "".join([(_str_lower(c) if c != _str_lower(c) else _str_upper(c)) for c in self])

def _str_center(self, width, fill=" "):
    total = width - len(self)
    if total <= 0:
        return self
    left = total // 2 + (total & width & 1)
    return fill * left + self + fill * (total - left)

def _str_partition(self, sep):
    i = self.find(sep)
    if i < 0:
        return (self, "", "")
    return (self[:i], sep, self[i + len(sep):])

def _str_rfind(self, sub, start=0, end=None):
    if end is None:
        end = len(self)
    i = end - len(sub)
    while i >= start:
        if self[i:i + len(sub)] == sub:
            return i
        i -= 1
    return -1

def _str_rindex(self, sub, start=0, end=None):
    i = _str_rfind(self, sub, start, end)
    if i < 0:
        raise ValueError("substring not found")
    return i

def _str_rpartition(self, sep):
    i = _str_rfind(self, sep)
    if i < 0:
        return ("", "", self)
    return (self[:i], sep, self[i + len(sep):])

def _str_rsplit(self, sep=None, maxsplit=-1):
    if maxsplit is None or maxsplit < 0:
        return self.split(sep) if sep is not None else self.split()
    parts = self.split(sep) if sep is not None else self.split()
    if len(parts) <= maxsplit + 1:
        return parts
    joiner = sep if sep is not None else " "
    head = joiner.join(parts[:len(parts) - maxsplit])
    return [head] + parts[len(parts) - maxsplit:]

def _str_removeprefix(self, prefix):
    return self[len(prefix):] if prefix and self.startswith(prefix) else self

def _str_removesuffix(self, suffix):
    return self[:len(self) - len(suffix)] if suffix and self.endswith(suffix) else self

def _str_expandtabs(self, tabsize=8):
    return self.replace("\t", " " * tabsize)

def _str_translate(self, table):
    out = []
    for c in self:
        key = ord(c)
        if key in table:
            value = table[key]
            if value is None:
                continue
            out.append(chr(value) if isinstance(value, int) else value)
        else:
            out.append(c)
    return "".join(out)

def _str_maketrans(x, y=None, z=None):
    table = {}
    if y is None:
        for key in x:
            table[ord(key) if isinstance(key, str) else key] = x[key]
        return table
    for i in range(len(x)):
        table[ord(x[i])] = ord(y[i])
    if z is not None:
        for c in z:
            table[ord(c)] = None
    return table

def _str_format_map(self, mapping):
    return self.format(**mapping)

for _name, _fn in (("isdigit", _str_isdigit), ("isnumeric", _str_isdigit), ("isdecimal", _str_isdigit), ("isalpha", _str_isalpha), ("isalnum", _str_isalnum), ("isspace", _str_isspace), ("isupper", _str_isupper), ("islower", _str_islower), ("isascii", _str_isascii), ("isidentifier", _str_isidentifier), ("istitle", _str_istitle), ("capitalize", _str_capitalize), ("title", _str_title), ("swapcase", _str_swapcase), ("casefold", _str_lower), ("center", _str_center), ("partition", _str_partition), ("rpartition", _str_rpartition), ("rfind", _str_rfind), ("rindex", _str_rindex), ("rsplit", _str_rsplit), ("removeprefix", _str_removeprefix), ("removesuffix", _str_removesuffix), ("expandtabs", _str_expandtabs), ("translate", _str_translate), ("format_map", _str_format_map)):
    if not hasattr("", _name):
        setattr(str, _name, _fn)
if not hasattr(str, "maketrans"):
    str.maketrans = staticmethod(_str_maketrans)

# pocketpy pads by UTF-8 byte length; plugins align Cyrillic text in columns.
def _str_ljust(self, width, fill=" "):
    return self + fill * (width - len(self)) if width > len(self) else self

def _str_rjust(self, width, fill=" "):
    return fill * (width - len(self)) + self if width > len(self) else self

str.ljust = _str_ljust
str.rjust = _str_rjust

def _dict_setdefault(self, key, default=None):
    if key not in self:
        self[key] = default
    return self[key]

if not hasattr({}, "setdefault"):
    dict.setdefault = _dict_setdefault

def _vars(obj=None):
    return obj.__dict__

def _pow(base, exp, mod=None):
    result = base ** exp
    return result % mod if mod is not None else result

def _format(value, spec=""):
    return ("{:" + spec + "}").format(value) if spec else str(value)

def _oct(value):
    sign = "-" if value < 0 else ""
    value = abs(value)
    digits = ""
    while value > 0:
        digits = str(value % 8) + digits
        value //= 8
    return sign + "0o" + (digits or "0")

for _name, _fn in (("vars", _vars), ("pow", _pow), ("format", _format), ("oct", _oct), ("frozenset", set)):
    if not hasattr(builtins, _name):
        setattr(builtins, _name, _fn)
"""#,
        "java/__init__.py": #"""
# AlkuGram: the few Chaquopy helpers that make sense without a JVM. Java classes, proxies and casts do not
# exist on iPhone.
def _android_only(name):
    raise ImportError("No module named 'android' (" + str(name) + " needs Android)")

def jclass(name):
    _android_only(name)

def dynamic_proxy(*interfaces):
    _android_only("dynamic_proxy")

def cast(cls, obj):
    return obj

def jarray(kind):
    def make(values):
        return list(values)
    return make

def jint(value):
    return int(value)

def jlong(value):
    return int(value)

def jfloat(value):
    return float(value)

def jdouble(value):
    return float(value)

def jboolean(value):
    return bool(value)

def jstr(value):
    return str(value)
"""#,
        "java/lang/__init__.py": #"""
def Integer(value=0):
    return int(value)

def Long(value=0):
    return int(value)

def Boolean(value=False):
    return bool(value)

def String(value=""):
    return str(value)

def Double(value=0.0):
    return float(value)

def Float(value=0.0):
    return float(value)

class System:
    @staticmethod
    def currentTimeMillis():
        import time
        return int(time.time() * 1000)
"""#,
        "java/util/__init__.py": #"""
from org.telegram.tgnet import JList

def ArrayList(values=None):
    return JList(values)

def LinkedList(values=None):
    return JList(values)

def HashMap():
    return {}

def HashSet():
    return set()
"""#,
        "client_utils.py": #"""
import json
import random
import _alku_host as _host
from org.telegram.tgnet import TLObject, JList, to_json, from_json, error_object, peer_object, ConnectionsManager

PLUGINS_QUEUE = "pluginsQueue"
STAGE_QUEUE = "stageQueue"
GLOBAL_QUEUE = "globalQueue"
EXTERNAL_NETWORK_QUEUE = "externalNetworkQueue"

def run_on_queue(fn, queue=None, delay_ms=0):
    _host.schedule(fn, delay_ms)

_api_tokens = [0]

class TL:
    def __init__(self, name, **fields):
        self.name = name
        self.fields = fields

def _plain(value):
    if isinstance(value, TL):
        data = {"_": value.name}
        for key in value.fields:
            data[key] = _plain(value.fields[key])
        return data
    return to_json(value)

def _wrap_callback(fn, converts):
    def callback(result, error):
        if converts:
            fn(from_json(result), error_object(error))
        else:
            fn(result, error)
    return callback

def send_request(request, fn=None, account=None, **kwargs):
    _api_tokens[0] += 1
    token = _api_tokens[0]
    if fn is not None:
        _host.register_api_callback(token, _wrap_callback(fn, isinstance(request, TLObject)))
    _host.native("api", {"token": token, "request": _plain(request)})
    return token

def cancel_request(token, account=None):
    _host.clear_api_callback(token)
    _host.native("api_cancel", {"token": token})
    return token

def _random_id():
    return random.randint(1, 4611686018427387903)

def _utf16_length(text):
    n = 0
    for ch in text:
        n += 2 if ord(ch) > 0xFFFF else 1
    return n

_HTML_ENTITIES = {"b": "messageEntityBold", "strong": "messageEntityBold", "i": "messageEntityItalic", "em": "messageEntityItalic", "u": "messageEntityUnderline", "ins": "messageEntityUnderline", "s": "messageEntityStrike", "strike": "messageEntityStrike", "del": "messageEntityStrike", "code": "messageEntityCode", "pre": "messageEntityPre", "tg-spoiler": "messageEntitySpoiler", "spoiler": "messageEntitySpoiler", "blockquote": "messageEntityBlockquote", "a": "a"}
_HTML_ESCAPES = {"lt": "<", "gt": ">", "amp": "&", "quot": '"', "apos": "'", "nbsp": " "}

def _attribute(attrs, name):
    index = attrs.find(name + "=")
    if index < 0:
        return None
    rest = attrs[index + len(name) + 1:]
    if rest and (rest[0] == '"' or rest[0] == "'"):
        end = rest.find(rest[0], 1)
        return rest[1:end] if end > 0 else rest[1:]
    end = rest.find(" ")
    return rest if end < 0 else rest[:end]

def parse_html(text):
    out = []
    entities = []
    stack = []
    position = 0
    i = 0
    length = len(text)
    while i < length:
        ch = text[i]
        if ch == "<":
            end = text.find(">", i)
            if end < 0:
                out.append(text[i:])
                position += _utf16_length(text[i:])
                break
            tag = text[i + 1:end].strip()
            closing = tag.startswith("/")
            if closing:
                tag = tag[1:].strip()
            space = tag.find(" ")
            name = (tag if space < 0 else tag[:space]).lower()
            attrs = "" if space < 0 else tag[space + 1:]
            if name == "br":
                out.append("\n")
                position += 1
            elif name in _HTML_ENTITIES:
                if closing:
                    k = len(stack) - 1
                    while k >= 0:
                        if stack[k][0] == name:
                            entry = stack.pop(k)
                            size = position - entry[1]
                            kind = _HTML_ENTITIES[name]
                            if size > 0:
                                if kind == "a":
                                    url = _attribute(entry[2], "href") or ""
                                    if url.startswith("tg://user?id="):
                                        user = url[len("tg://user?id="):]
                                        if user.isdigit():
                                            entities.append({"_": "inputMessageEntityMentionName", "offset": entry[1], "length": size, "user_id": int(user)})
                                    elif url:
                                        entities.append({"_": "messageEntityTextUrl", "offset": entry[1], "length": size, "url": url})
                                elif kind == "messageEntityPre":
                                    entities.append({"_": kind, "offset": entry[1], "length": size, "language": _attribute(entry[2], "class") or ""})
                                else:
                                    entities.append({"_": kind, "offset": entry[1], "length": size})
                            break
                        k -= 1
                else:
                    stack.append([name, position, attrs])
            else:
                piece = text[i:end + 1]
                out.append(piece)
                position += _utf16_length(piece)
            i = end + 1
            continue
        if ch == "&":
            end = text.find(";", i)
            if end > i and end - i <= 8:
                code = text[i + 1:end]
                value = None
                if code in _HTML_ESCAPES:
                    value = _HTML_ESCAPES[code]
                elif code.startswith("#") and code[1:].isdigit():
                    value = chr(int(code[1:]))
                if value is not None:
                    out.append(value)
                    position += _utf16_length(value)
                    i = end + 1
                    continue
        out.append(ch)
        position += 2 if ord(ch) > 0xFFFF else 1
        i += 1
    entities = sorted(entities, key=lambda e: e["offset"])
    return "".join(out), entities

def _reply_id(reply):
    if reply is None:
        return None
    if isinstance(reply, int):
        return reply
    try:
        return int(reply.getId())
    except Exception:
        pass
    try:
        return int(reply.id)
    except Exception:
        return None

def send_text(peer_id, text, replyToMsg=None, parse_mode=None, **kwargs):
    reply = _reply_id(replyToMsg)
    text = str(text)
    mode = str(parse_mode).lower() if parse_mode is not None else ""
    if mode == "html":
        message, entities = parse_html(text)
        body = {"_": "messages.sendMessage", "peer": int(peer_id), "message": message, "random_id": _random_id()}
        if entities:
            body["entities"] = entities
        if reply is not None:
            body["reply_to"] = {"_": "inputReplyToMessage", "reply_to_msg_id": reply}
        send_request(body, kwargs.get("callback"))
        return
    _host.native("send", {"peer": peer_id, "text": text, "reply": reply})

def set_keep_reply(peer_id, enabled=True):
    # AlkuGram: while on, the reply bar in this chat stays after every sent message.
    _host.native("keep_reply", {"peer": int(peer_id), "enabled": enabled == True})

def send_message(params, parse_mode=None, **kwargs):
    if "message" in params and "peer" in params:
        send_text(params["peer"], params["message"], params.get("replyToMsg"), parse_mode, callback=params.get("callback"))
        return
    _host.log("", "warning", "send_message needs peer and message")

def edit_message(message_obj, text=None, file_path=None, parse_mode=None, with_spoiler=None, **kwargs):
    peer = None
    mid = None
    try:
        peer = message_obj.getDialogId()
        mid = message_obj.getId()
    except Exception:
        pass
    if isinstance(message_obj, dict):
        peer = message_obj.get("peer", peer)
        mid = message_obj.get("id", mid)
    if peer is None or mid is None or text is None:
        _host.log("", "warning", "edit_message needs a peer, an id and text")
        return
    body = {"_": "messages.editMessage", "peer": peer, "id": mid, "message": str(text)}
    if parse_mode is not None and str(parse_mode).lower() == "html":
        message, entities = parse_html(str(text))
        body["message"] = message
        if entities:
            body["entities"] = entities
    send_request(body)

class _MessagesController:
    users = None
    chats = None

    def getUser(self, user_id):
        if user_id is None:
            return None
        if isinstance(user_id, str) and not user_id.lstrip("-").isdigit():
            return peer_object({"username": user_id.lstrip("@")})
        return peer_object({"user": int(user_id)})

    def getChat(self, chat_id):
        if chat_id is None:
            return None
        return peer_object({"chat": abs(int(chat_id))})

    def getUserOrChat(self, value):
        return self.getUser(value)

    def getInputPeer(self, dialog_id):
        import org.telegram.tgnet as tg
        dialog_id = int(dialog_id)
        if dialog_id > 0:
            peer = tg.TLRPC.TL_inputPeerUser()
            peer.user_id = dialog_id
            user = self.getUser(dialog_id)
            peer.access_hash = int(user.access_hash or 0) if user is not None else 0
            return peer
        chat = peer_object({"dialog": dialog_id})
        if chat is not None and type(chat)._tl == "channel":
            peer = tg.TLRPC.TL_inputPeerChannel()
            peer.channel_id = int(chat.id)
            peer.access_hash = int(chat.access_hash or 0)
            return peer
        peer = tg.TLRPC.TL_inputPeerChat()
        peer.chat_id = -dialog_id
        return peer

    def getInputUser(self, value):
        import org.telegram.tgnet as tg
        user_id = int(value.id) if isinstance(value, TLObject) else int(value)
        user = self.getUser(user_id)
        peer = tg.TLRPC.TL_inputUser()
        peer.user_id = user_id
        peer.access_hash = int(user.access_hash or 0) if user is not None else 0
        return peer

    def getInputChannel(self, value):
        import org.telegram.tgnet as tg
        chat_id = int(value.id) if isinstance(value, TLObject) else abs(int(value))
        chat = self.getChat(chat_id)
        peer = tg.TLRPC.TL_inputChannel()
        peer.channel_id = chat_id
        peer.access_hash = int(chat.access_hash or 0) if chat is not None else 0
        return peer

    def putUser(self, *args):
        pass
    def putUsers(self, *args):
        pass
    def putChat(self, *args):
        pass
    def putChats(self, *args):
        pass
    def getUserFull(self, *args):
        return None
    def getChatFull(self, *args):
        return None

class _UserConfig:
    def getCurrentUser(self):
        return peer_object({"self": True})
    def getClientUserId(self):
        user = self.getCurrentUser()
        return int(user.id) if user is not None else 0
    def isClientActivated(self):
        return True
    def __getattr__(self, name):
        if name == "clientUserId":
            return self.getClientUserId()
        raise AttributeError(name)

class _Fragment:
    def __init__(self, dialog_id):
        self.dialog_id = dialog_id
        self.dialogId = dialog_id
    def getDialogId(self):
        return self.dialog_id
    def getParentActivity(self):
        return None
    def getContext(self):
        return None
    def __getattr__(self, name):
        if name == "currentChat":
            if self.dialog_id is not None and self.dialog_id < 0:
                return peer_object({"dialog": self.dialog_id})
            return None
        if name == "currentUser":
            if self.dialog_id is not None and self.dialog_id > 0:
                return peer_object({"user": self.dialog_id})
            return None
        raise AttributeError(name)

_messages_controller = _MessagesController()
_user_config = _UserConfig()
_connections_manager = ConnectionsManager()

class _AccountInstance:
    def getMessagesController(self):
        return _messages_controller
    def getUserConfig(self):
        return _user_config
    def getConnectionsManager(self):
        return _connections_manager
    def getCurrentAccount(self):
        return 0

_account_instance = _AccountInstance()

def get_last_fragment():
    if _host._current_dialog[0] is None:
        return None
    return _Fragment(_host._current_dialog[0])

def get_account_instance(account=None):
    return _account_instance

def get_messages_controller(account=None):
    return _messages_controller

def get_user_config(account=None):
    return _user_config

def get_connections_manager(account=None):
    return _connections_manager

def get_send_messages_helper(account=None):
    return None
"""#,
        "alkugram_ui.py": #"""
import _alku_host as _host

# AlkuGram (iOS) interface effects drawn natively by the app: a plugin turns them on and passes its settings.
# Nothing here is stored: everything a plugin turns on goes away when it is turned off, deleted or the app relaunches,
# even if on_plugin_unload doesn't undo it. Colours are "#RRGGBB" / "#AARRGGBB" strings or 0xRRGGBB numbers.

def _copy(values):
    # pocketpy's dict() takes only a list of pairs, not another dict, so copy key by key.
    copied = {}
    if values is not None:
        for key in values:
            copied[str(key)] = values[key]
    return copied

def _send(command, enabled, values):
    _host.native(command, {"enabled": enabled, "values": _copy(values), "owner": _host._owner[0]})

def set_festive(values=None):
    # NewYear Interface: falling snow and festive decorations. Keys: snow_enabled, snow_area, navbar_enabled,
    # glass_pills_enabled, profile_enabled, decor_style, garland_palette, active_glow, density, speed, wind,
    # snow_style, snow_size, snow_opacity, snow_color.
    _send("festive", True, values)

def clear_festive():
    _send("festive", False, None)

PARTICLE_KINDS = ["snow", "hearts", "stars", "confetti", "leaves", "petals", "bubbles", "sparkles", "emoji"]

def set_particles(kind="hearts", emoji=None, count=40, speed=1.0, size=1.0, opacity=0.9, colors=None, wind=0.0,
                  rise=False, spin=True, area=0):
    # Particles over the interface. kind: one of PARTICLE_KINDS; emoji: a string of emoji (one is picked per
    # particle, implies kind="emoji"); count 1-200; speed, size: multipliers; opacity 0-1; colors: a list of
    # colours (default: the kind's own); wind: px/s sideways; rise: float up instead of falling;
    # area: 0 everywhere, 1 chats only, 2 chats and the chat list.
    values = {"kind": kind, "count": count, "speed": speed, "size": size, "opacity": opacity, "wind": wind,
              "rise": rise, "spin": spin, "area": area}
    if emoji is not None:
        values["emoji"] = emoji
        if kind == "hearts":
            values["kind"] = "emoji"
    if colors is not None:
        values["colors"] = list(colors)
    _send("ui_particles", True, values)

def clear_particles():
    _send("ui_particles", False, None)

def set_screen_filter(tint=None, tint_alpha=None, vignette=0.0, grain=0.0):
    # A filter over the whole interface: tint colour with tint_alpha 0-0.8 (default 0.15), vignette 0-1,
    # film grain 0-1. Touches pass through.
    values = {"vignette": vignette, "grain": grain}
    if tint is not None:
        values["tint"] = tint
    if tint_alpha is not None:
        values["tint_alpha"] = tint_alpha
    _send("ui_filter", True, values)

def clear_screen_filter():
    _send("ui_filter", False, None)

def set_flow(colors=None, alpha=0.18, speed=1.0):
    # A flowing, shimmering gradient over the whole interface: colors is a list of 1-6 colours (None: violet, pink,
    # cyan, blue), alpha 0-0.6 how strongly it shows, speed 0.1-5. Touches pass through.
    values = {"alpha": alpha, "speed": speed}
    if colors is not None:
        values["colors"] = list(colors)
    _send("ui_flow", True, values)

def clear_flow():
    _send("ui_flow", False, None)

# Interface options a plugin may change while it is loaded. The user's own settings are untouched and come back
# when the plugin goes away. One plugin at a time: the last set_options call wins.
OPTIONS = ["hide_stories", "hide_group_avatars", "unread_count_on_avatars", "show_seconds", "show_message_ids",
           "show_deleted_mark", "dim_deleted", "show_edited_mark", "hide_tab_bar_search", "hide_wallet",
           "island_style", "island_caption", "tab_bar_items", "unread_button_mode", "disable_bot_widgets",
           "long_text_mode"]

def set_options(values):
    # e.g. set_options({"hide_stories": True, "show_seconds": True, "tab_bar_items": ["contacts", "chats", "settings"]})
    copied = _copy(values)
    if "tab_bar_items" in copied:
        copied["tab_bar_items"] = [str(item) for item in copied["tab_bar_items"]]
    _host.native("ui_options", {"values": copied, "owner": _host._owner[0]})

def clear_options():
    _host.native("ui_options", {"values": {}, "owner": _host._owner[0]})

def keep_alive(enabled=True, always=False, limit_minutes=0):
    # Keeps AlkuGram running after it is minimised by playing silence, mixed with other apps' audio.
    # always=False: only while something needs it (files uploading, endless activity, "always online");
    # always=True: for as long as the app is in the background (e.g. so this plugin's hooks keep working).
    # limit_minutes: stop after that many minutes in the background, 0 = no limit. Uses some battery.
    # Several plugins may ask at once; unloading the plugin withdraws its request.
    _host.native("keep_alive", {"enabled": bool(enabled), "always": bool(always), "limit_minutes": int(limit_minutes),
                                "owner": _host._owner[0]})

def clear_all():
    clear_festive()
    clear_particles()
    clear_screen_filter()
    clear_flow()
    clear_options()
    keep_alive(False)

def is_available():
    return True
"""#,
        "android_utils.py": #"""
import _alku_host as _host

def log(text):
    _host.log("", "info", str(text))

def run_on_ui_thread(fn, delay=0):
    _host.schedule(fn, delay)

def copy_to_clipboard(text):
    _host.native("copy", {"text": str(text)})
    return True

class OnClickListener:
    def __init__(self, fn):
        self.fn = fn
"""#,
        "markdown_utils.py": #"""
class ParsedMessage:
    def __init__(self, text):
        self.text = text
        self.entities = []

def parse_markdown(text):
    return ParsedMessage(text)
"""#,
        "threading.py": #"""
import _alku_host as _host

class Thread:
    def __init__(self, target=None, args=(), kwargs=None, daemon=None, name=None):
        self.target = target
        self.args = args
        self.kwargs = kwargs if kwargs is not None else {}
    def start(self):
        target = self.target
        args = self.args
        kwargs = self.kwargs
        if target is not None:
            _host.schedule(lambda: target(*args, **kwargs), 0)
    def join(self, timeout=None):
        pass

class Lock:
    def acquire(self, blocking=True, timeout=-1):
        return True
    def release(self):
        pass
    def __enter__(self):
        return self
    def __exit__(self, a, b, c):
        return False

RLock = Lock

class Timer:
    def __init__(self, interval, function, args=None, kwargs=None):
        self.interval = interval
        self.function = function
        self.args = args if args is not None else []
        self.kwargs = kwargs if kwargs is not None else {}
    def start(self):
        fn = self.function
        args = self.args
        kwargs = self.kwargs
        _host.schedule(lambda: fn(*args, **kwargs), int(self.interval * 1000))
    def cancel(self):
        pass
"""#,
        "alkugram_player.py": #"""
import _alku_host as _host

# AlkuGram (iOS) music player API, the same as JavaScript's AlkuGram.player.
# Everything a plugin sets up here (style, buttons, listener, music services, its playlist) goes away when the plugin
# is turned off, reloaded or deleted. Colours are "#RRGGBB" / "#AARRGGBB" strings or 0xRRGGBB numbers.
# The music-service part (register_provider, open_search, play_tracks, send_track) is off in App Store builds:
# info()["providers"] says whether it works.

def _pid():
    pid = _host._owner[0]
    if pid is None:
        pid = _host._loading[0]
    return pid

def _call(command, payload=None):
    data = {}
    if payload is not None:
        for key in payload:
            data[str(key)] = payload[key]
    data["owner"] = _pid()
    return _host.native("player." + command, data)

def _json(raw):
    if raw is None or raw == "":
        return None
    import json
    return json.loads(raw)

# --- Look ---

def set_style(accent=None, background=None, background_alpha=None, button_style=None, text_color=None,
              cover_radius=None, gradient=None, flow_speed=None, cover_animation=None):
    # accent: colour of the progress bar, the play button and active buttons (also in the mini player);
    # background: "cover" (the cover's colour, default), "theme" (plain blur) or a colour;
    # background_alpha 0-1; button_style: "default", "filled", "outline", "minimal"; text_color: titles and icons;
    # cover_radius: corners of the large cover in points. background="flow": a flowing, shimmering gradient of
    # gradient (a list of 1-6 colours) at flow_speed (0.1-5). cover_animation: "pulse", "spin" (a round cover turning
    # like a record), "float" or "none"; it runs only while music plays. The last plugin to call set_style wins.
    values = {}
    if accent is not None:
        values["accent"] = accent
    if background is not None:
        values["background"] = background
    if background_alpha is not None:
        values["background_alpha"] = background_alpha
    if button_style is not None:
        values["button_style"] = button_style
    if text_color is not None:
        values["text_color"] = text_color
    if cover_radius is not None:
        values["cover_radius"] = cover_radius
    if gradient is not None:
        values["gradient"] = list(gradient)
    if flow_speed is not None:
        values["flow_speed"] = flow_speed
    if cover_animation is not None:
        values["cover_animation"] = cover_animation
    if len(values) == 0:
        values["background"] = "cover"
    _call("style", {"values": values})

def clear_style():
    _call("style", {"values": {}})

# --- Buttons in the full-screen player (the row under the cover) ---

def add_button(button_id, title, on_click, icon=None):
    # on_click(track): track is current()["track"] (or None). icon: an SF Symbol name, e.g. "heart".
    _host.player_slot(_pid())["buttons"][str(button_id)] = on_click
    _call("add_button", {"id": str(button_id), "title": str(title), "icon": icon})

def remove_button(button_id):
    _host.player_slot(_pid())["buttons"].pop(str(button_id), None)
    _call("remove_button", {"id": str(button_id)})

# --- Events ---

def on_event(fn, position=False):
    # fn(event, data). event: "track" (another track), "play", "pause", "stop", and once a second while playing
    # "position" if position=True. data: {"track": {...}, "playing", "position", "duration", "rate"}.
    # track["source"] is "telegram" (title, performer, duration, chat_id, message_id) or "plugin" (the dict the
    # plugin gave, with "plugin" and "provider").
    _host.player_slot(_pid())["listener"] = fn
    _call("listen", {"enabled": True, "position": bool(position)})

def off_events():
    _host.player_slot(_pid())["listener"] = None
    _call("listen", {"enabled": False})

# --- Control ---

def current():
    # The playing track and state, or None.
    data = _json(_call("current"))
    if data is None or "track" not in data:
        return None
    return data

def play():
    _call("control", {"action": "play"})

def pause():
    _call("control", {"action": "pause"})

def toggle():
    _call("control", {"action": "toggle"})

def next():
    _call("control", {"action": "next"})

def previous():
    _call("control", {"action": "previous"})

def seek(seconds):
    _call("control", {"action": "seek", "value": float(seconds)})

def stop():
    _call("control", {"action": "stop"})

def info():
    return _json(_call("info"))

# --- Music services ---
# A track is a dict: {"id", "title", "performer", "duration" (s), "artwork" (image URL), "url" (stream or file URL),
# "headers" (dict, sent with the stream request), "mime_type"} plus anything the plugin wants to keep in it.

def register_provider(provider_id, name, search, resolve=None, icon=None):
    # search(query, page) -> list of tracks (page starts at 0; return [] when there are no more).
    # resolve(track) -> track with "url" (and "headers"), for services whose stream links expire; called right
    # before the track plays or is sent. Both run on the plugin queue and may use requests.
    slot = _host.player_slot(_pid())
    slot["providers"][str(provider_id)] = {"search": search, "resolve": resolve}
    _call("register_provider", {"id": str(provider_id), "name": str(name), "icon": icon, "resolve": resolve is not None})

def unregister_provider(provider_id):
    _host.player_slot(_pid())["providers"].pop(str(provider_id), None)
    _call("unregister_provider", {"id": str(provider_id)})

def open_search(provider_id=None, query=None):
    # The app's search screen for the plugin's service: a tap plays, the paper plane sends to a chat.
    _call("open_search", {"provider": provider_id, "query": query})

def add_tab(provider_id=None):
    # Puts the service on the bottom bar as its own tab (its start page: search with an empty query), if the bar
    # has room. The user can also add or remove it in Settings > Bottom Bar; the tab goes away with the plugin.
    _call("add_tab", {"provider": provider_id})

def remove_tab(provider_id=None):
    _call("remove_tab", {"provider": provider_id})

def play_tracks(tracks, start=0, provider=None, open_player=True):
    # Plays the tracks in the Telegram player as a playlist, from tracks[start]. provider: the service id whose
    # resolve() is used for tracks without "url".
    _call("play", {"tracks": list(tracks), "start": int(start), "provider": provider, "open": bool(open_player)})

def send_track(track, peer=None, provider=None, on_result=None):
    # Downloads the track and sends it as audio. Without peer the user picks the chat. on_result(dict) gets
    # {"ok": True, "chat_id": ...} or {"error": "..."}.
    token = _host.player_callback(_pid(), on_result)
    _call("send", {"track": track, "peer": peer, "provider": provider, "token": token})

# --- Logging in ---

def open_auth(url, callback_scheme, on_result, ephemeral=False):
    # Opens the service's login page (ASWebAuthenticationSession); the user logs in there. When the page redirects
    # to callback_scheme://..., on_result({"url": "callback_scheme://...?code=..."}) is called, otherwise
    # on_result({"error": "cancelled" | ...}). For a service that redirects to a web page instead, pass that
    # address as callback_scheme ("https://music.yandex.ru/"): the login opens in an in-app web view, which stops at
    # the first page starting with it and passes its full URL (with #access_token=...). Keep tokens in the plugin's
    # own settings.
    token = _host.player_callback(_pid(), on_result)
    _call("auth", {"url": url, "scheme": callback_scheme, "ephemeral": bool(ephemeral), "token": token})

def open_url(url):
    # Opens a web page in Safari inside the app.
    _call("open_url", {"url": url})
"""#,
        "hashlib.py": #"""
import _alku_host as _host

# hashlib: md5, sha1, sha256 and sha512 computed natively (CryptoKit). update() takes str (UTF-8) or bytes.

class _Hash:
    def __init__(self, name, data=None):
        self.name = name
        self._parts = []
        if data is not None:
            self.update(data)

    def update(self, data):
        if isinstance(data, str):
            self._parts.append(data.encode())
        else:
            self._parts.append(bytes(data))

    def _joined(self):
        result = b""
        for part in self._parts:
            result = result + part
        return result

    def hexdigest(self):
        return _host.native("hash", {"algorithm": self.name, "bytes": list(self._joined())})

    def digest(self):
        hexed = self.hexdigest()
        return bytes([int(hexed[i:i + 2], 16) for i in range(0, len(hexed), 2)])

    def copy(self):
        other = _Hash(self.name)
        other._parts = list(self._parts)
        return other

def md5(data=None):
    return _Hash("md5", data)

def sha1(data=None):
    return _Hash("sha1", data)

def sha256(data=None):
    return _Hash("sha256", data)

def sha512(data=None):
    return _Hash("sha512", data)

def new(name, data=None):
    return _Hash(str(name).lower(), data)
"""#,
        "requests.py": #"""
import json
import _alku_host as _host

class RequestException(Exception):
    pass

class Response:
    def __init__(self, data):
        self.status_code = data["status"]
        self.text = data["text"]
        self.url = data["url"]
        self.headers = data["headers"]
        self.ok = 200 <= self.status_code < 400
    def json(self):
        return json.loads(self.text)
    def raise_for_status(self):
        if not self.ok:
            raise RequestException("HTTP " + str(self.status_code))

def request(method, url, params=None, data=None, json_body=None, headers=None, timeout=15, **kwargs):
    if "json" in kwargs:
        json_body = kwargs["json"]
    body = None
    # pocketpy's dict() takes only a list of pairs, not another dict.
    all_headers = {}
    if headers is not None:
        for key in headers:
            all_headers[key] = headers[key]
    if json_body is not None:
        body = json.dumps(json_body)
        all_headers["Content-Type"] = "application/json"
    elif data is not None:
        if isinstance(data, dict):
            parts = []
            for key in data:
                parts.append(str(key) + "=" + str(data[key]))
            body = "&".join(parts)
            all_headers["Content-Type"] = "application/x-www-form-urlencoded"
        else:
            body = str(data)
    raw = _host.native("http", {"method": method, "url": url, "params": params, "body": body, "headers": all_headers, "timeout": timeout})
    result = json.loads(raw)
    if "error" in result:
        raise RequestException(result["error"])
    return Response(result)

def get(url, params=None, **kwargs):
    return request("GET", url, params=params, **kwargs)

def post(url, data=None, json=None, **kwargs):
    return request("POST", url, data=data, json_body=json, **kwargs)
"""#,
        "re.py": #"""
import json
import _alku_host as _host

IGNORECASE = 2
I = 2
LOCALE = 4
L = 4
MULTILINE = 8
M = 8
DOTALL = 16
S = 16
UNICODE = 32
U = 32
VERBOSE = 64
X = 64
ASCII = 256
A = 256
NOFLAG = 0

class Match:
    def __init__(self, string, spans, names):
        self.string = string
        self._spans = spans
        self._names = names
    def group(self, index=0):
        if isinstance(index, str):
            index = self._names[index]
        span = self._spans[index]
        if span is None:
            return None
        return self.string[span[0]:span[1]]
    def groups(self):
        return tuple([self.group(i) for i in range(1, len(self._spans))])
    def groupdict(self):
        result = {}
        for name in self._names:
            result[name] = self.group(self._names[name])
        return result
    def start(self, index=0):
        return self._spans[index][0]
    def end(self, index=0):
        return self._spans[index][1]
    def span(self, index=0):
        return (self._spans[index][0], self._spans[index][1])
    def __getitem__(self, index):
        return self.group(index)

def _call(op, pattern, string, flags, extra=None):
    payload = {"op": op, "pattern": pattern, "string": string, "flags": flags}
    if extra is not None:
        payload["extra"] = extra
    result = json.loads(_host.native("re", payload))
    if "error" in result:
        raise ValueError(result["error"])
    return result

def _match(op, pattern, string, flags):
    result = _call(op, pattern, string, flags)
    if result["spans"] is None:
        return None
    return Match(string, result["spans"], result["names"])

def search(pattern, string, flags=0):
    return _match("search", pattern, string, flags)

def match_(pattern, string, flags=0):
    return _match("match", pattern, string, flags)

def fullmatch(pattern, string, flags=0):
    return _match("fullmatch", pattern, string, flags)

def findall(pattern, string, flags=0):
    return _call("findall", pattern, string, flags)["items"]

def finditer(pattern, string, flags=0):
    result = _call("finditer", pattern, string, flags)
    return [Match(string, spans, result["names"]) for spans in result["items"]]

def split(pattern, string, maxsplit=0, flags=0):
    return _call("split", pattern, string, flags, maxsplit)["items"]

def sub(pattern, repl, string, count=0, flags=0):
    if callable(repl):
        pieces = []
        last = 0
        done = 0
        for m in finditer(pattern, string, flags):
            if count and done >= count:
                break
            pieces.append(string[last:m.start()])
            pieces.append(str(repl(m)))
            last = m.end()
            done += 1
        pieces.append(string[last:])
        return "".join(pieces)
    return _call("sub", pattern, string, flags, {"repl": repl, "count": count})["text"]

def escape(text):
    return _call("escape", "", text, 0)["text"]

class Pattern:
    def __init__(self, pattern, flags=0):
        self.pattern = pattern
        self.flags = flags
    def search(self, string):
        return search(self.pattern, string, self.flags)
    def match_(self, string):
        return match_(self.pattern, string, self.flags)
    def fullmatch(self, string):
        return fullmatch(self.pattern, string, self.flags)
    def findall(self, string):
        return findall(self.pattern, string, self.flags)
    def finditer(self, string):
        return finditer(self.pattern, string, self.flags)
    def split(self, string, maxsplit=0):
        return split(self.pattern, string, maxsplit, self.flags)
    def sub(self, repl, string, count=0):
        return sub(self.pattern, repl, string, count, self.flags)

def compile(pattern, flags=0):
    return Pattern(pattern, flags)
"""#
    ]

    /// pocketpy reserves `match` as a keyword everywhere, so `re.match(...)` or a variable named `match` would not
    /// parse. Plugin sources are rewritten so the identifier becomes `match_` (our `re` defines that name); strings,
    /// comments and a real `match … :` statement are left alone.
    static func prepare(_ source: String) -> String {
        let characters = Array(source)
        var result = ""
        result.reserveCapacity(characters.count)
        var index = 0
        var lineStart = true
        func isIdentifier(_ character: Character) -> Bool {
            return character == "_" || character.isLetter || character.isNumber
        }
        while index < characters.count {
            let character = characters[index]
            if character == "#" {
                while index < characters.count && characters[index] != "\n" {
                    result.append(characters[index])
                    index += 1
                }
                continue
            }
            if character == "\"" || character == "'" {
                let triple = index + 2 < characters.count && characters[index + 1] == character && characters[index + 2] == character
                let quoteLength = triple ? 3 : 1
                var prefixIndex = result.endIndex
                var isRaw = false
                while prefixIndex > result.startIndex {
                    let previous = result[result.index(before: prefixIndex)]
                    if "rRbBuUfF".contains(previous) {
                        if previous == "r" || previous == "R" {
                            isRaw = true
                        }
                        prefixIndex = result.index(before: prefixIndex)
                    } else {
                        break
                    }
                }
                for _ in 0 ..< quoteLength {
                    result.append(characters[index])
                    index += 1
                }
                while index < characters.count {
                    if characters[index] == "\\" && !isRaw {
                        result.append(characters[index])
                        if index + 1 < characters.count {
                            result.append(characters[index + 1])
                        }
                        index += 2
                        continue
                    }
                    if characters[index] == "\\" && isRaw && index + 1 < characters.count {
                        result.append(characters[index])
                        result.append(characters[index + 1])
                        index += 2
                        continue
                    }
                    if characters[index] == character && (!triple || (index + 2 < characters.count && characters[index + 1] == character && characters[index + 2] == character)) {
                        for _ in 0 ..< quoteLength {
                            result.append(characters[index])
                            index += 1
                        }
                        break
                    }
                    if !triple && characters[index] == "\n" {
                        break
                    }
                    result.append(characters[index])
                    index += 1
                }
                lineStart = false
                continue
            }
            if isIdentifier(character) && !character.isNumber {
                var end = index
                while end < characters.count && isIdentifier(characters[end]) {
                    end += 1
                }
                let word = String(characters[index ..< end])
                let previous = result.last
                let attachedToIdentifier = previous.map(isIdentifier) ?? false
                if word == "match" && !attachedToIdentifier {
                    var next = end
                    while next < characters.count && (characters[next] == " " || characters[next] == "\t") {
                        next += 1
                    }
                    let nextCharacter: Character? = next < characters.count ? characters[next] : nil
                    let isStatement = lineStart && next > end && nextCharacter != nil && !"=.([,):".contains(nextCharacter!)
                    result += isStatement ? word : "match_"
                } else {
                    result += word
                }
                index = end
                lineStart = false
                continue
            }
            if character == "\n" {
                lineStart = true
            } else if character != " " && character != "\t" {
                lineStart = false
            }
            result.append(character)
            index += 1
        }
        return result
    }

    /// Modules a plugin may import that only exist on Android; named in the load error.
    static let androidOnlyPrefixes = ["java", "android", "org.telegram", "com.exteragram", "hook_utils", "androidx", "dalvik"]
}
