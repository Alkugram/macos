#include "pocketpy.h"
#include "alkupy.h"

#include <stdlib.h>
#include <string.h>

static alkupy_native_handler alkupy_handler = NULL;

static char *alkupy_strdup(const char *value) {
    size_t length = strlen(value) + 1;
    char *result = malloc(length);
    if (result != NULL) {
        memcpy(result, value, length);
    }
    return result;
}

static char *alkupy_take_exception(void) {
    char *formatted = py_formatexc();
    char *result = alkupy_strdup(formatted != NULL ? formatted : "error");
    if (formatted != NULL) {
        free(formatted);
    }
    py_clearexc(NULL);
    return result;
}

static bool alkupy_native(int argc, py_StackRef argv) {
    PY_CHECK_ARGC(2);
    PY_CHECK_ARG_TYPE(0, tp_str);
    PY_CHECK_ARG_TYPE(1, tp_str);
    char *result = alkupy_handler != NULL ? alkupy_handler(py_tostr(py_arg(0)), py_tostr(py_arg(1))) : NULL;
    if (result != NULL) {
        py_newstr(py_retval(), result);
        free(result);
    } else {
        py_newnone(py_retval());
    }
    return true;
}

static char *alkupy_importfile(const char *path, int *data_size) {
    if (alkupy_handler == NULL) {
        return NULL;
    }
    char *source = alkupy_handler("import", path);
    if (source != NULL && data_size != NULL) {
        *data_size = (int)strlen(source);
    }
    return source;
}

static void alkupy_print(const char *text) {
    if (alkupy_handler != NULL) {
        char *result = alkupy_handler("print", text);
        if (result != NULL) {
            free(result);
        }
    }
}

static void alkupy_flush(void) {
}

void alkupy_init(alkupy_native_handler handler) {
    alkupy_handler = handler;
    py_initialize();
    py_Callbacks *callbacks = py_callbacks();
    callbacks->importfile = alkupy_importfile;
    callbacks->print = alkupy_print;
    callbacks->flush = alkupy_flush;
    py_GlobalRef module = py_newmodule("_alku");
    py_bindfunc(module, "native", alkupy_native);
}

char *alkupy_exec(const char *module, const char *source, int64_t timeoutMs) {
    py_GlobalRef target = py_getmodule(module);
    if (target == NULL) {
        target = py_newmodule(module);
    }
    py_watchdog_begin(timeoutMs);
    bool ok = py_exec(source, module, EXEC_MODE, target);
    py_watchdog_end();
    if (!ok) {
        return alkupy_take_exception();
    }
    return NULL;
}

char *alkupy_call(const char *module, const char *function, const char *payload, int64_t timeoutMs, int *failed) {
    *failed = 0;
    py_GlobalRef target = py_getmodule(module);
    if (target == NULL) {
        *failed = 1;
        return alkupy_strdup("no such module");
    }
    py_ItemRef callable = py_getdict(target, py_name(function));
    if (callable == NULL) {
        *failed = 1;
        return alkupy_strdup("no such function");
    }
    py_Ref argument = py_getreg(0);
    py_newstr(argument, payload);
    py_watchdog_begin(timeoutMs);
    bool ok = py_call(callable, 1, argument);
    py_watchdog_end();
    if (!ok) {
        *failed = 1;
        return alkupy_take_exception();
    }
    if (py_isstr(py_retval())) {
        return alkupy_strdup(py_tostr(py_retval()));
    }
    if (py_isnone(py_retval())) {
        return alkupy_strdup("");
    }
    if (!py_str(py_retval())) {
        *failed = 1;
        return alkupy_take_exception();
    }
    return alkupy_strdup(py_tostr(py_retval()));
}

void alkupy_free(char *value) {
    free(value);
}
