// The JNI side of YomuHostServices, for the code that starts the VM (YomuJVM.c, the smoke test).
#ifndef YOMU_HOST_SERVICES_JNI_H
#define YOMU_HOST_SERVICES_JNI_H

#if __has_include("JNI/jni.h")
#include "JNI/jni.h"
#else
#include <jni.h>
#endif

/// Registers yomu.host.NativeServices' natives. Call once, after the VM starts and before the host does.
void yomu_register_host_services(JNIEnv *env);

#endif
