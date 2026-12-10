#ifndef ALKUPY_H
#define ALKUPY_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// AlkuGram: a thin bridge over pocketpy for running exteraGram-style `.plugin` files.
///
/// Python reaches the app only through `_alku.native(command, payload)`, which calls the handler given to
/// `alkupy_init` with two strings and returns its string (or None). Module imports that pocketpy cannot
/// resolve itself are passed to the same handler as the command "import" with a path such as
/// "ui/settings.py"; the handler returns the module source or NULL. All strings returned by the handler
/// must be allocated with malloc; the bridge frees them.
typedef char * _Nullable (*alkupy_native_handler)(const char * _Nonnull command, const char * _Nonnull payload);

/// Creates the interpreter. Call once, from the thread that will run every other call.
void alkupy_init(alkupy_native_handler _Nonnull handler);

/// Runs `source` as the body of module `module` (created if needed). Returns NULL on success, or a malloc'd
/// error text (traceback) to be released with `alkupy_free`.
char * _Nullable alkupy_exec(const char * _Nonnull module, const char * _Nonnull source, int64_t timeoutMs);

/// Calls `module.function(payload)` with one string argument. Returns the malloc'd `str()` of the result.
/// When the call raises, `*failed` is set to 1 and the result holds the traceback.
char * _Nullable alkupy_call(const char * _Nonnull module, const char * _Nonnull function, const char * _Nonnull payload, int64_t timeoutMs, int * _Nonnull failed);

void alkupy_free(char * _Nullable value);

#ifdef __cplusplus
}
#endif

#endif
