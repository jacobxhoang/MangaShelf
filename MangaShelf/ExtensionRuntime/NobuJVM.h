// The native side of Nobuyomi's extension runtime: starts the embedded Java VM and calls the
// extension host (nobuyomi.host.NativeBridge in ExtensionHost/) through JNI.
//
// The VM's static libraries are linked only into builds that bundle the runtime (the iOS
// workflow's IPA). Everything else links without them, so JNI_CreateJavaVM is looked up at run time
// and nobu_jvm_is_bundled() reports whether it is there.
#ifndef NOBU_JVM_H
#define NOBU_JVM_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Whether this build carries the Java runtime.
bool nobu_jvm_is_bundled(void);

/// Creates the VM and starts the extension host. Call once, on a thread with a large stack (the
/// interpreter recurses deeply). `class_path` is the host JARs joined with ':'. Returns a JSON
/// string (`{"ok":true}` or `{"error":...}`) to release with nobu_jvm_free.
char *nobu_jvm_start(const char *class_path, const char *data_dir, const char *tmp_dir, int max_heap_mb);

/// Calls NativeBridge.call(method, params) on the calling thread, attaching it to the VM if needed.
/// Use threads with large stacks. Returns the JSON result, to release with nobu_jvm_free.
char *nobu_jvm_call(const char *method, const char *params_json);

void nobu_jvm_free(char *string);

#ifdef __cplusplus
}
#endif

#endif
