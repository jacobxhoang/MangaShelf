// The JNI side of NobuHostServices, for the code that starts the VM (NobuJVM.c, the smoke test).
#ifndef NOBU_HOST_SERVICES_JNI_H
#define NOBU_HOST_SERVICES_JNI_H

#if __has_include("JNI/jni.h")
#include "JNI/jni.h"
#else
#include <jni.h>
#endif

/// Registers nobuyomi.host.NativeServices' natives. Call once, after the VM starts and before the host does.
void nobu_register_host_services(JNIEnv *env);

#endif
