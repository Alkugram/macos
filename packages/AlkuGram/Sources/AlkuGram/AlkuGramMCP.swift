import Darwin
import Foundation
import AppKit

/// AlkuGram MCP: Telegram's own agent actions (the 344 tools of `telegram-tools.json`: chats, messages, profiles,
/// gifts…) for any MCP client, such as Claude Code.
///
/// `Telegram --alkugram-mcp` is a stdio MCP server that relays each call over a Unix socket to the running app, which
/// runs it through `LocalAgentActionService`: the same permission rules (Settings ▸ AI) and in-app confirmations as the
/// built-in assistant. The app listens only while AlkuGram ▸ MCP is on, and asks the user once per client name before
/// serving it. The socket and its folder are private to the user (0600 / 0700).
public enum AlkuGramMCP {
    public static let argument = "--alkugram-mcp"
    public static let enabledKey = "alkugram.mcpServer"

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory())
        return base.appendingPathComponent("AlkuGram", isDirectory: true)
    }

    static var socketPath: String {
        return folder.appendingPathComponent("mcp.sock").path
    }

    public static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            AlkuGramMCPHost.shared.update()
        }
    }

    /// The command that registers this build with Claude Code.
    public static var claudeCommand: String {
        let path = Bundle.main.executablePath ?? "/Applications/AlkuGram.app/Contents/MacOS/Telegram"
        return "claude mcp add alkugram -- '\(path.replacingOccurrences(of: "'", with: "'\\''"))' \(argument)"
    }

    /// Runs the stdio server when the process was started with `--alkugram-mcp`; never returns then.
    public static func runIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard arguments.count >= 2, arguments[1] == argument else { return }
        AlkuGramMCPServer().serve()
        exit(0)
    }

    // MARK: Wire (one JSON line per connection each way)

    static func exchange(_ request: [String: Any], timeout: TimeInterval) throws -> [String: Any] {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MCPError("socket failed") }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = socketPath
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw MCPError("socket path too long") }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            throw MCPError(alkuL("AlkuGram не запущен или MCP выключен (AlkuGram ▸ MCP).", "AlkuGram isn't running or MCP is off (AlkuGram ▸ MCP)."))
        }
        var time = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        var data = try JSONSerialization.data(withJSONObject: request)
        data.append(10)
        try writeAll(fd, data)
        let line = try readLine(fd)
        guard let object = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { throw MCPError("bad reply") }
        return object
    }

    static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw MCPError("write failed") }
                offset += written
            }
        }
    }

    static func readLine(_ fd: Int32, limit: Int = 16 << 20) throws -> Data {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { throw MCPError(alkuL("AlkuGram не ответил вовремя (возможно, ждёт подтверждения в приложении).", "AlkuGram didn't answer in time (it may be waiting for a confirmation in the app).")) }
            guard count > 0 else { break }
            if let end = buffer[0 ..< count].firstIndex(of: 10) {
                result.append(contentsOf: buffer[0 ..< end])
                return result
            }
            result.append(contentsOf: buffer[0 ..< count])
            guard result.count <= limit else { throw MCPError("reply too large") }
        }
        return result
    }

    struct MCPError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    // MARK: Catalog

    /// MCP tool definitions built from Telegram's agent catalog (Dictator's `telegram-tools.json`), shared parameter
    /// definitions ("@chat") resolved. `allowed` filters by the user's current permission rules.
    public static func toolDefinitions(catalogUrl: URL?, allowed: (String) -> Bool) -> [[String: Any]] {
        guard let url = catalogUrl ?? defaultCatalogUrl(), let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tools = object["tools"] as? [[String: Any]] else {
            return []
        }
        let shared = object["shared"] as? [String: Any] ?? [:]
        var result: [[String: Any]] = []
        for tool in tools {
            guard let name = tool["name"] as? String, allowed(name) else { continue }
            var properties: [String: Any] = [:]
            for (key, value) in tool["parameters"] as? [String: Any] ?? [:] {
                if let reference = value as? String, reference.hasPrefix("@") {
                    properties[key] = shared[String(reference.dropFirst())] ?? ["type": "string"]
                } else {
                    properties[key] = value
                }
            }
            var description = tool["description"] as? String ?? ""
            if name == "send_file" {
                // The MCP client runs on this Mac: AlkuGram reads the file at path itself.
                description = "Send a file from this Mac to a chat: a document, a photo, a video, audio or a voice message (.ogg). path is an absolute path on this Mac (~ allowed); AlkuGram reads it itself, up to Telegram's limit (2 GB, 4 GB with Premium)."
                properties["path"] = ["type": "string", "description": "Absolute path of the file on this Mac, e.g. /Users/me/Movies/clip.mp4."]
            }
            if (tool["rule"] as? String) == "confirm" {
                description += alkuL(" (AlkuGram попросит подтверждение.)", " (AlkuGram asks for confirmation.)")
            }
            var schema: [String: Any] = ["type": "object", "properties": properties]
            if let required = tool["required"] as? [String], !required.isEmpty {
                schema["required"] = required
            }
            result.append(["name": name, "description": description, "inputSchema": schema])
        }
        return result
    }

    static func defaultCatalogUrl() -> URL? {
        let candidates = ["/Applications/Dictator.app", NSHomeDirectory() + "/Applications/Dictator.app"].map {
            URL(fileURLWithPath: $0).appendingPathComponent("Contents/Resources/telegram-tools.json")
        }
        return candidates.first { FileManager.default.isReadableFile(atPath: $0.path) }
    }
}

// MARK: - In the app

/// The app's side: a Unix socket that serves `tools` and `call` requests while MCP is on.
public final class AlkuGramMCPHost {
    public static let shared = AlkuGramMCPHost()

    /// Runs an agent action; `completion` gets a JSON-compatible result or an error text. Called on the main queue.
    public var perform: ((_ name: String, _ arguments: [String: Any], _ completion: @escaping (Any?, String?) -> Void) -> Void)?
    /// The tool list for the user's current permission rules.
    public var tools: (() -> [[String: Any]])?

    private let queue = DispatchQueue(label: "alkugram.mcp", attributes: .concurrent)
    private var listener: Int32 = -1
    private var source: DispatchSourceRead?
    private static let allowedClientsKey = "alkugram.mcp.allowedClients"

    public func update() {
        DispatchQueue.main.async {
            if AlkuGramMCP.isEnabled {
                self.start()
            } else {
                self.stop()
            }
        }
    }

    private func start() {
        guard listener < 0 else { return }
        let folder = AlkuGramMCP.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder.path, 0o700)
        let path = AlkuGramMCP.socketPath
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
        }
        let previousMask = umask(0o077)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(previousMask)
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            return
        }
        chmod(path, 0o600)
        self.listener = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            self?.serve(client)
        }
        source.setCancelHandler {
            close(fd)
            unlink(path)
        }
        source.resume()
        self.source = source
    }

    private func stop() {
        source?.cancel()
        source = nil
        listener = -1
    }

    private func serve(_ fd: Int32) {
        // Only processes of this user: the socket's folder is 0700, and the peer's uid is checked too.
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
            close(fd)
            return
        }
        let reply: ([String: Any]) -> Void = { object in
            if let data = try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed]) {
                try? AlkuGramMCP.writeAll(fd, data + [10])
            } else {
                try? AlkuGramMCP.writeAll(fd, Data("{\"ok\":false,\"error\":\"result is not JSON\"}\n".utf8))
            }
            close(fd)
        }
        guard let line = try? AlkuGramMCP.readLine(fd), let request = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            reply(["ok": false, "error": "bad request"])
            return
        }
        let client = (request["client"] as? String).map { String($0.prefix(64)) } ?? "MCP client"
        DispatchQueue.main.async {
            self.authorize(client) { allowed in
                guard allowed else {
                    reply(["ok": false, "error": alkuL("Доступ для «\(client)» не разрешён в AlkuGram.", "AlkuGram didn't allow access for “\(client)”.")])
                    return
                }
                switch request["op"] as? String {
                case "tools":
                    reply(["ok": true, "result": self.tools?() ?? []])
                case "call":
                    guard let name = request["name"] as? String, let perform = self.perform else {
                        reply(["ok": false, "error": "unknown tool"])
                        return
                    }
                    perform(name, request["arguments"] as? [String: Any] ?? [:]) { result, error in
                        if let error {
                            reply(["ok": false, "error": error])
                        } else {
                            reply(["ok": true, "result": result ?? NSNull()])
                        }
                    }
                default:
                    reply(["ok": false, "error": "unknown op"])
                }
            }
        }
    }

    private var pendingDecisions: [String: [(Bool) -> Void]] = [:]

    /// Asks the user once per client name; the answer "Allow" is remembered.
    private func authorize(_ client: String, completion: @escaping (Bool) -> Void) {
        let allowed = UserDefaults.standard.stringArray(forKey: AlkuGramMCPHost.allowedClientsKey) ?? []
        if allowed.contains(client) {
            completion(true)
            return
        }
        if pendingDecisions[client] != nil {
            pendingDecisions[client]?.append(completion)
            return
        }
        pendingDecisions[client] = [completion]
        NSApp.requestUserAttention(.criticalRequest)
        let alert = NSAlert()
        alert.messageText = alkuL("Доступ к Telegram через MCP", "Telegram Access over MCP")
        alert.informativeText = alkuL("«\(client)» просит доступ к вашему Telegram: читать чаты и профили, отправлять сообщения и выполнять другие действия. Действуют права из настроек ИИ-ассистента; отправка и удаление будут спрашивать подтверждение.", "“\(client)” asks for access to your Telegram: reading chats and profiles, sending messages and other actions. The AI assistant's permissions apply; sending and deleting ask for confirmation.")
        alert.addButton(withTitle: alkuL("Разрешить", "Allow"))
        alert.addButton(withTitle: alkuL("Запретить", "Deny"))
        let granted = alert.runModal() == .alertFirstButtonReturn
        if granted {
            UserDefaults.standard.set(allowed + [client], forKey: AlkuGramMCPHost.allowedClientsKey)
        }
        let waiting = pendingDecisions.removeValue(forKey: client) ?? []
        waiting.forEach { $0(granted) }
    }

    /// Forgets every allowed client (the settings page's "Revoke access").
    public func revokeClients() {
        UserDefaults.standard.removeObject(forKey: AlkuGramMCPHost.allowedClientsKey)
    }

    public var allowedClients: [String] {
        return UserDefaults.standard.stringArray(forKey: AlkuGramMCPHost.allowedClientsKey) ?? []
    }
}

// MARK: - The stdio server

final class AlkuGramMCPServer {
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private var initialized = false
    private var clientName = "MCP client"

    func respond(_ data: Data) -> [String: Any]? {
        var id: Any = NSNull()
        func error(_ code: Int, _ message: String) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message] as [String: Any]]
        }
        guard let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let method = request["method"] as? String else {
            return error(-32700, "Invalid JSON.")
        }
        guard let value = request["id"] else { return nil }
        id = value
        let params = request["params"] as? [String: Any] ?? [:]
        let result: [String: Any]
        switch method {
        case "initialize":
            let info = params["clientInfo"] as? [String: Any]
            if let name = info?["name"] as? String, !name.isEmpty {
                clientName = name
            }
            initialized = true
            let version = params["protocolVersion"] as? String ?? Self.versions[0]
            result = ["protocolVersion": Self.versions.contains(version) ? version : Self.versions[0], "capabilities": ["tools": [:]],
                      "serverInfo": ["name": "alkugram", "version": "1"],
                      "instructions": "Telegram (AlkuGram for macOS) as the signed-in user: chats, messages, profiles, gifts and more. Chats are given as @username, a link, a title or a numeric id. Writing actions may wait for the user's confirmation in AlkuGram."]
        case "ping":
            result = [:]
        case "tools/list" where initialized:
            do {
                let reply = try AlkuGramMCP.exchange(["op": "tools", "client": clientName], timeout: 120)
                guard reply["ok"] as? Bool == true, let tools = reply["result"] as? [[String: Any]] else {
                    return error(-32603, reply["error"] as? String ?? "AlkuGram error")
                }
                result = ["tools": tools]
            } catch let failure {
                return error(-32603, failure.localizedDescription)
            }
        case "tools/call" where initialized:
            guard let name = params["name"] as? String else { return error(-32602, "Missing tool name.") }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            do {
                let reply = try AlkuGramMCP.exchange(["op": "call", "client": clientName, "name": name, "arguments": arguments], timeout: 300)
                if reply["ok"] as? Bool == true {
                    let value = reply["result"] ?? NSNull()
                    let text: String
                    if let string = value as? String {
                        text = string
                    } else if let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]) {
                        text = String(decoding: data, as: UTF8.self)
                    } else {
                        text = "\(value)"
                    }
                    result = ["content": [["type": "text", "text": text]]]
                } else {
                    result = ["isError": true, "content": [["type": "text", "text": reply["error"] as? String ?? "AlkuGram error"]]]
                }
            } catch let failure {
                result = ["isError": true, "content": [["type": "text", "text": failure.localizedDescription]]]
            }
        default:
            return error(-32601, initialized ? "Unknown method." : "Initialize the server first.")
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    func serve() {
        let output = FileHandle.standardOutput
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let received = read(STDIN_FILENO, &buffer, buffer.count)
            if received < 0 && errno == EINTR { continue }
            guard received > 0 else { return }
            var start = 0
            for index in 0 ..< received where buffer[index] == 10 {
                line.append(contentsOf: buffer[start ..< index])
                start = index + 1
                if !line.isEmpty, let response = respond(line), let bytes = try? JSONSerialization.data(withJSONObject: response) {
                    output.write(bytes + [10])
                }
                line = Data()
            }
            line.append(contentsOf: buffer[start ..< received])
        }
    }
}
