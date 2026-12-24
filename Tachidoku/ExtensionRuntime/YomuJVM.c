#include "YomuJVM.h"
#include "YomuHostServicesJNI.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "JNI/jni.h"

typedef jint (*CreateJavaVM)(JavaVM **, void **, void *);

static JavaVM *vm;
static jclass bridge;
static jmethodID call_method;
static pthread_mutex_t start_lock = PTHREAD_MUTEX_INITIALIZER;

static CreateJavaVM create_java_vm(void) {
    // Present only when the VM's static libraries are linked in (with -export_dynamic).
    return (CreateJavaVM)dlsym(RTLD_DEFAULT, "JNI_CreateJavaVM");
}

bool yomu_jvm_is_bundled(void) {
    return create_java_vm() != NULL;
}

/// A JSON error object; `detail` is escaped minimally (quotes, backslashes, control characters).
static char *error_json(const char *type, const char *detail) {
    size_t n = strlen(detail);
    char *escaped = malloc(n * 6 + 1), *p = escaped;
    for (const unsigned char *s = (const unsigned char *)detail; *s; s++) {
        if (*s == '"' || *s == '\\') { *p++ = '\\'; *p++ = (char)*s; }
        else if (*s < 0x20) { p += snprintf(p, 7, "\\u%04x", *s); }
        else { *p++ = (char)*s; }
    }
    *p = '\0';
    size_t size = strlen(escaped) + strlen(type) + 32;
    char *json = malloc(size);
    snprintf(json, size, "{\"error\":\"%s\",\"type\":\"%s\"}", escaped, type);
    free(escaped);
    return json;
}

static JNIEnv *attached_env(void) {
    JNIEnv *env = NULL;
    jint rc = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_21);
    if (rc == JNI_EDETACHED) {
        // Threads stay attached: the app reuses a few long-lived worker threads.
        if ((*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&env, NULL) != JNI_OK) return NULL;
    } else if (rc != JNI_OK) {
        return NULL;
    }
    return env;
}

/// Standard UTF-8 for a Java string. JNI's GetStringUTFChars gives "modified UTF-8", which writes
/// characters outside the Basic Multilingual Plane (emoji, rarer CJK) as two 3-byte surrogates and
/// U+0000 as two bytes; neither is valid UTF-8, so JSON with such a title couldn't be decoded.
/// A lone surrogate becomes U+FFFD.
static char *utf8_from_java(JNIEnv *env, jstring s) {
    jsize length = (*env)->GetStringLength(env, s);
    const jchar *chars = (*env)->GetStringChars(env, s, NULL);
    if (!chars) return NULL;
    char *out = malloc((size_t)length * 3 + 1), *p = out;
    for (jsize i = 0; i < length; i++) {
        uint32_t c = chars[i];
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < length && chars[i + 1] >= 0xDC00 && chars[i + 1] <= 0xDFFF) {
            c = 0x10000 + ((c - 0xD800) << 10) + (chars[i + 1] - 0xDC00);
            i++;
        } else if (c >= 0xD800 && c <= 0xDFFF) {
            c = 0xFFFD;
        }
        if (c < 0x80) {
            *p++ = (char)c;
        } else if (c < 0x800) {
            *p++ = (char)(0xC0 | (c >> 6));
            *p++ = (char)(0x80 | (c & 0x3F));
        } else if (c < 0x10000) {
            *p++ = (char)(0xE0 | (c >> 12));
            *p++ = (char)(0x80 | ((c >> 6) & 0x3F));
            *p++ = (char)(0x80 | (c & 0x3F));
        } else {
            *p++ = (char)(0xF0 | (c >> 18));
            *p++ = (char)(0x80 | ((c >> 12) & 0x3F));
            *p++ = (char)(0x80 | ((c >> 6) & 0x3F));
            *p++ = (char)(0x80 | (c & 0x3F));
        }
    }
    *p = '\0';
    (*env)->ReleaseStringChars(env, s, chars);
    return out;
}

/// A Java string from standard UTF-8, the counterpart of utf8_from_java (NewStringUTF expects
/// modified UTF-8 and mangles 4-byte characters). Invalid bytes become U+FFFD.
static jstring java_from_utf8(JNIEnv *env, const char *utf8) {
    const unsigned char *s = (const unsigned char *)utf8;
    size_t n = strlen(utf8);
    // Most calls carry ASCII (method names and URL parameters): JNI's NewStringUTF is exact for
    // it, with no UTF-16 buffer to build.
    bool ascii = true;
    for (size_t i = 0; i < n; i++) {
        if (s[i] >= 0x80) { ascii = false; break; }
    }
    if (ascii) return (*env)->NewStringUTF(env, utf8);
    jchar *buffer = malloc((n + 1) * sizeof(jchar));
    size_t count = 0;
    for (size_t i = 0; i < n;) {
        uint32_t c = s[i];
        if (c < 0x80) { buffer[count++] = (jchar)c; i++; continue; }
        size_t extra = (c >> 5) == 0x6 ? 1 : (c >> 4) == 0xE ? 2 : (c >> 3) == 0x1E ? 3 : 0;
        bool valid = extra > 0;
        if (valid) {
            c &= extra == 1 ? 0x1F : extra == 2 ? 0x0F : 0x07;
            for (size_t k = 1; k <= extra; k++) {
                if (i + k >= n || (s[i + k] & 0xC0) != 0x80) { valid = false; break; }
                c = (c << 6) | (s[i + k] & 0x3F);
            }
        }
        if (!valid || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) { buffer[count++] = 0xFFFD; i++; continue; }
        i += extra + 1;
        if (c >= 0x10000) {
            c -= 0x10000;
            buffer[count++] = (jchar)(0xD800 + (c >> 10));
            buffer[count++] = (jchar)(0xDC00 + (c & 0x3FF));
        } else {
            buffer[count++] = (jchar)c;
        }
    }
    jstring result = (*env)->NewString(env, buffer, (jsize)count);
    free(buffer);
    return result;
}

/// Takes a pending Java exception and returns it as a JSON error.
static char *exception_json(JNIEnv *env, const char *where) {
    jthrowable thrown = (*env)->ExceptionOccurred(env);
    (*env)->ExceptionClear(env);
    char *json = NULL;
    if (thrown) {
        jclass throwable = (*env)->FindClass(env, "java/lang/Throwable");
        jmethodID to_string = (*env)->GetMethodID(env, throwable, "toString", "()Ljava/lang/String;");
        jstring text = (jstring)(*env)->CallObjectMethod(env, thrown, to_string);
        if (!(*env)->ExceptionCheck(env) && text) {
            char *utf = utf8_from_java(env, text);
            if (utf) json = error_json(where, utf);
            free(utf);
        }
        (*env)->ExceptionClear(env);
    }
    return json ? json : error_json(where, "Java exception");
}

static char *take_string(JNIEnv *env, jstring s) {
    if (!s) return error_json("NullResult", "The extension host returned nothing");
    char *copy = utf8_from_java(env, s);
    (*env)->DeleteLocalRef(env, s);
    return copy ? copy : error_json("OutOfMemory", "Couldn't read the extension host's answer");
}

char *yomu_jvm_start(const char *class_path, const char *data_dir, const char *tmp_dir, int max_heap_mb) {
    pthread_mutex_lock(&start_lock);
    char *result = NULL;
    if (vm) {
        result = strdup("{\"ok\":true}");
        goto done;
    }
    CreateJavaVM create = create_java_vm();
    if (!create) {
        result = error_json("NotBundled", "This build doesn't include the Java runtime");
        goto done;
    }

    size_t cp_size = strlen(class_path) + 32;
    char *cp = malloc(cp_size);
    snprintf(cp, cp_size, "-Djava.class.path=%s", class_path);
    char tmp[2048], heap[64], errors[2048];
    snprintf(tmp, sizeof(tmp), "-Djava.io.tmpdir=%s", tmp_dir);
    snprintf(heap, sizeof(heap), "-Xmx%dm", max_heap_mb);
    snprintf(errors, sizeof(errors), "-XX:ErrorFile=%s/hs_err.log", data_dir);

    JavaVMOption options[] = {
        { .optionString = cp },
        { .optionString = tmp },
        { .optionString = heap },
        { .optionString = errors },
        // Threads the JVM starts (network, video lookups). The interpreter uses more stack per call
        // than a desktop JVM; 2 MB overflowed on some extensions' deep parsing.
        { .optionString = "-Xss4m" },
        // The VM is interpreter-only on iOS (Zero, no generated code). Serial GC is its collector;
        // an initial heap keeps the first listings from growing the heap in repeated steps.
        { .optionString = "-Xms128m" },
        { .optionString = "-XX:+UseSerialGC" },
        // No perfdata mmap/file: there is no jstat or JMX consumer in the app.
        { .optionString = "-XX:-UsePerfData" },
        // Extension JARs come from signed repositories and dex2jar/FrameFixer output; verifying
        // every class in the slow Zero verifier costs startup and first-open time. Host JARs are
        // compiled by kotlinc, and the JDK's own modules are trusted as well. Unlocking diagnostic
        // options is required for these product flags.
        { .optionString = "-XX:+UnlockDiagnosticVMOptions" },
        { .optionString = "-XX:-BytecodeVerificationRemote" },
        { .optionString = "-XX:-BytecodeVerificationLocal" },
        { .optionString = "-Dfile.encoding=UTF-8" },
        { .optionString = "-Dsun.stdout.encoding=UTF-8" },
    };
    JavaVMInitArgs args = {
        .version = JNI_VERSION_21,
        .nOptions = sizeof(options) / sizeof(options[0]),
        .options = options,
        .ignoreUnrecognized = JNI_TRUE,
    };
    JNIEnv *env = NULL;
    jint rc = create(&vm, (void **)&env, &args);
    free(cp);
    if (rc != JNI_OK) {
        vm = NULL;
        char detail[64];
        snprintf(detail, sizeof(detail), "JNI_CreateJavaVM returned %d", rc);
        result = error_json("VMCreationFailed", detail);
        goto done;
    }

    yomu_register_host_services(env);
    jclass local = (*env)->FindClass(env, "yomu/host/NativeBridge");
    if (!local) { result = exception_json(env, "FindClass"); goto done; }
    bridge = (jclass)(*env)->NewGlobalRef(env, local);
    (*env)->DeleteLocalRef(env, local);
    jmethodID start = (*env)->GetStaticMethodID(env, bridge, "start", "(Ljava/lang/String;)Ljava/lang/String;");
    call_method = (*env)->GetStaticMethodID(env, bridge, "call", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;");
    if (!start || !call_method) { result = exception_json(env, "GetStaticMethodID"); goto done; }

    jstring dir = java_from_utf8(env, data_dir);
    jstring started = (jstring)(*env)->CallStaticObjectMethod(env, bridge, start, dir);
    (*env)->DeleteLocalRef(env, dir);
    result = (*env)->ExceptionCheck(env) ? exception_json(env, "start") : take_string(env, started);

done:
    pthread_mutex_unlock(&start_lock);
    return result;
}

char *yomu_jvm_call(const char *method, const char *params_json) {
    if (!vm || !bridge) return error_json("NotStarted", "The extension runtime hasn't started");
    JNIEnv *env = attached_env();
    if (!env) return error_json("AttachFailed", "Couldn't attach this thread to the Java VM");

    (*env)->PushLocalFrame(env, 16);
    jstring m = java_from_utf8(env, method);
    jstring p = java_from_utf8(env, params_json);
    jstring r = (jstring)(*env)->CallStaticObjectMethod(env, bridge, call_method, m, p);
    char *result = (*env)->ExceptionCheck(env) ? exception_json(env, method) : take_string(env, r);
    (*env)->PopLocalFrame(env, NULL);
    return result;
}

void yomu_jvm_free(char *string) {
    free(string);
}
