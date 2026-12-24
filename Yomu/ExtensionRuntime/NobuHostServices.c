#include "NobuHostServices.h"
#include "NobuHostServicesJNI.h"

#include <JavaScriptCore/JavaScriptCore.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static JavaVM *services_vm;
static jclass services_class;
static jmethodID js_call_method;
static nobu_web_handler web_handler;
static nobu_tls_open tls_open_handler;
static nobu_tls_read tls_read_handler;
static nobu_tls_write tls_write_handler;
static nobu_tls_close tls_close_handler;
static nobu_image_services image_services;
static int has_image_services;

void nobu_set_web_handler(nobu_web_handler handler) {
    web_handler = handler;
}

void nobu_set_tls_handlers(nobu_tls_open open, nobu_tls_read read, nobu_tls_write write, nobu_tls_close close) {
    tls_open_handler = open;
    tls_read_handler = read;
    tls_write_handler = write;
    tls_close_handler = close;
}

// ---- strings ----

static JSStringRef js_from_java(JNIEnv *env, jstring s) {
    if (!s) return JSStringCreateWithUTF8CString("");
    jsize length = (*env)->GetStringLength(env, s);
    const jchar *chars = (*env)->GetStringChars(env, s, NULL);
    JSStringRef result = JSStringCreateWithCharacters((const JSChar *)chars, (size_t)length);
    (*env)->ReleaseStringChars(env, s, chars);
    return result;
}

/// A Java string of `tag` followed by `s`.
static jstring java_tagged(JNIEnv *env, char tag, JSStringRef s) {
    size_t length = s ? JSStringGetLength(s) : 0;
    jchar *buffer = malloc((length + 1) * sizeof(jchar));
    buffer[0] = (jchar)tag;
    if (length) memcpy(buffer + 1, JSStringGetCharactersPtr(s), length * sizeof(jchar));
    jstring result = (*env)->NewString(env, buffer, (jsize)(length + 1));
    free(buffer);
    return result;
}

static jstring java_tagged_value(JNIEnv *env, JSContextRef context, char tag, JSValueRef value) {
    JSValueRef ignored = NULL;
    JSStringRef s = JSValueToStringCopy(context, value, &ignored);
    jstring result = java_tagged(env, tag, s);
    if (s) JSStringRelease(s);
    return result;
}

// ---- JavaScriptCore ----

/// `__nobuCall(binding, method, argumentsJSON)`: calls a Java object bound with QuickJs.set.
static JSValueRef call_java(JSContextRef context, JSObjectRef function, JSObjectRef self, size_t count,
                            const JSValueRef arguments[], JSValueRef *exception) {
    JNIEnv *env = NULL;
    if (count < 3 || (*services_vm)->GetEnv(services_vm, (void **)&env, JNI_VERSION_21) != JNI_OK) {
        return JSValueMakeUndefined(context);
    }
    (*env)->PushLocalFrame(env, 8);
    jint binding = (jint)JSValueToNumber(context, arguments[0], NULL);
    JSStringRef name = JSValueToStringCopy(context, arguments[1], NULL);
    JSStringRef args = JSValueToStringCopy(context, arguments[2], NULL);
    jstring java_name = (*env)->NewString(env, (const jchar *)JSStringGetCharactersPtr(name), (jsize)JSStringGetLength(name));
    jstring java_args = (*env)->NewString(env, (const jchar *)JSStringGetCharactersPtr(args), (jsize)JSStringGetLength(args));
    JSStringRelease(name);
    JSStringRelease(args);

    JSValueRef result = JSValueMakeUndefined(context);
    jstring answer = (jstring)(*env)->CallStaticObjectMethod(env, services_class, js_call_method, binding, java_name, java_args);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
    } else if (answer) {
        JSStringRef text = js_from_java(env, answer);
        result = JSValueMakeString(context, text);
        JSStringRelease(text);
    }
    (*env)->PopLocalFrame(env, NULL);
    return result;
}

static jlong JNICALL js_create(JNIEnv *env, jclass cls) {
    JSGlobalContextRef context = JSGlobalContextCreate(NULL);
    JSStringRef name = JSStringCreateWithUTF8CString("__nobuCall");
    JSObjectRef function = JSObjectMakeFunctionWithCallback(context, name, call_java);
    JSObjectSetProperty(context, JSContextGetGlobalObject(context), name, function, kJSPropertyAttributeDontEnum, NULL);
    JSStringRelease(name);
    return (jlong)(intptr_t)context;
}

static jstring JNICALL js_evaluate(JNIEnv *env, jclass cls, jlong handle, jstring script, jstring file) {
    JSGlobalContextRef context = (JSGlobalContextRef)(intptr_t)handle;
    if (!context) return java_tagged(env, 'u', NULL);
    JSStringRef source = js_from_java(env, script);
    JSStringRef name = js_from_java(env, file);
    JSValueRef exception = NULL;
    JSValueRef value = JSEvaluateScript(context, source, NULL, name, 1, &exception);
    JSStringRelease(source);
    JSStringRelease(name);

    if (exception || !value) {
        if (!exception) return java_tagged(env, 'e', NULL);
        return java_tagged_value(env, context, 'e', exception);
    }
    switch (JSValueGetType(context, value)) {
        case kJSTypeUndefined:
        case kJSTypeNull:
            return java_tagged(env, 'u', NULL);
        case kJSTypeBoolean: {
            JSStringRef text = JSStringCreateWithUTF8CString(JSValueToBoolean(context, value) ? "1" : "0");
            jstring result = java_tagged(env, 'b', text);
            JSStringRelease(text);
            return result;
        }
        case kJSTypeNumber: {
            double number = JSValueToNumber(context, value, NULL);
            char buffer[40];
            if (isnan(number)) snprintf(buffer, sizeof(buffer), "NaN");
            else if (isinf(number)) snprintf(buffer, sizeof(buffer), number > 0 ? "Infinity" : "-Infinity");
            else snprintf(buffer, sizeof(buffer), "%.17g", number);
            JSStringRef text = JSStringCreateWithUTF8CString(buffer);
            jstring result = java_tagged(env, 'n', text);
            JSStringRelease(text);
            return result;
        }
        case kJSTypeString:
            return java_tagged_value(env, context, 's', value);
        default: {
            JSValueRef error = NULL;
            JSStringRef json = JSValueCreateJSONString(context, value, 0, &error);
            if (!json) return java_tagged(env, 'u', NULL);
            jstring result = java_tagged(env, 'j', json);
            JSStringRelease(json);
            return result;
        }
    }
}

static void JNICALL js_destroy(JNIEnv *env, jclass cls, jlong handle) {
    if (handle) JSGlobalContextRelease((JSGlobalContextRef)(intptr_t)handle);
}

// ---- web views ----

static void JNICALL web_view(JNIEnv *env, jclass cls, jstring command, jstring params) {
    if (!web_handler) return;
    const char *c = (*env)->GetStringUTFChars(env, command, NULL);
    const char *p = (*env)->GetStringUTFChars(env, params, NULL);
    web_handler(c, p);
    (*env)->ReleaseStringUTFChars(env, command, c);
    (*env)->ReleaseStringUTFChars(env, params, p);
}

// ---- TLS ----

/// The most a read hands over at once: Java asks for 8 KiB or so.
#define TLS_READ_CHUNK (64 * 1024)

static jstring JNICALL tls_open(JNIEnv *env, jclass cls, jstring address, jint port, jstring server_name, jstring alpn, jint timeout) {
    const char *a = (*env)->GetStringUTFChars(env, address, NULL);
    const char *n = (*env)->GetStringUTFChars(env, server_name, NULL);
    const char *p = (*env)->GetStringUTFChars(env, alpn, NULL);
    char *answer = tls_open_handler(a, (int)port, n, p, (int)timeout);
    (*env)->ReleaseStringUTFChars(env, address, a);
    (*env)->ReleaseStringUTFChars(env, server_name, n);
    (*env)->ReleaseStringUTFChars(env, alpn, p);
    jstring result = (*env)->NewStringUTF(env, answer ? answer : "!no answer");
    free(answer);
    return result;
}

/// Reads up to [length] bytes into a buffer, waiting at most [timeout] ms.
static jint JNICALL tls_read(JNIEnv *env, jclass cls, jlong handle, jbyteArray buffer, jint offset, jint length, jint timeout) {
    if (length <= 0) return 0;
    if (length > TLS_READ_CHUNK) length = TLS_READ_CHUNK;
    // Read into our own memory: the call can wait a long time, and Java's array may move meanwhile.
    // Most reads are OkHttp's 8 KiB chunks: a stack buffer avoids a malloc/free for every read.
    jbyte stack[TLS_READ_CHUNK / 8];
    jbyte *chunk = length <= (jint)sizeof(stack) ? stack : malloc((size_t)length);
    if (!chunk) return -3;
    int count = tls_read_handler((int64_t)handle, chunk, (int)length, (int)timeout);
    if (count > 0) (*env)->SetByteArrayRegion(env, buffer, offset, count, chunk);
    if (chunk != stack) free(chunk);
    return (jint)count;
}

static jint JNICALL tls_write(JNIEnv *env, jclass cls, jlong handle, jbyteArray buffer, jint offset, jint length) {
    if (length <= 0) return 0;
    jbyte stack[TLS_READ_CHUNK / 8];
    jbyte *chunk = length <= (jint)sizeof(stack) ? stack : malloc((size_t)length);
    if (!chunk) return -1;
    (*env)->GetByteArrayRegion(env, buffer, offset, length, chunk);
    int result = tls_write_handler((int64_t)handle, chunk, (int)length);
    if (chunk != stack) free(chunk);
    return (jint)result;
}

static void JNICALL tls_close(JNIEnv *env, jclass cls, jlong handle) {
    tls_close_handler((int64_t)handle);
}

/// Registers the TLS natives when the app set handlers, and tells the host it has them.
static void register_tls(JNIEnv *env) {
    if (!tls_open_handler || !tls_read_handler || !tls_write_handler || !tls_close_handler) return;
    jmethodID registered = (*env)->GetStaticMethodID(env, services_class, "registeredTls", "()V");
    if (!registered) { (*env)->ExceptionClear(env); return; }
    JNINativeMethod natives[] = {
        { "tlsOpen", "(Ljava/lang/String;ILjava/lang/String;Ljava/lang/String;I)Ljava/lang/String;", (void *)tls_open },
        { "tlsRead", "(J[BIII)I", (void *)tls_read },
        { "tlsWrite", "(J[BII)I", (void *)tls_write },
        { "tlsClose", "(J)V", (void *)tls_close },
    };
    if ((*env)->RegisterNatives(env, services_class, natives, sizeof(natives) / sizeof(natives[0])) != JNI_OK) {
        (*env)->ExceptionClear(env);
        return;
    }
    (*env)->CallStaticVoidMethod(env, services_class, registered);
    (*env)->ExceptionClear(env);
}

// ---- images and PDF pages ----

void nobu_set_image_services(const nobu_image_services *services) {
    if (!services) { has_image_services = 0; return; }
    image_services = *services;
    has_image_services = image_services.image_decode && image_services.image_encode && image_services.pdf_open
        && image_services.pdf_page_count && image_services.pdf_page_size && image_services.pdf_render
        && image_services.pdf_close;
}

/// Copies a Java byte array to the C heap; the caller frees it.
static void *bytes_from_java(JNIEnv *env, jbyteArray array, int *length) {
    *length = array ? (int)(*env)->GetArrayLength(env, array) : 0;
    void *bytes = malloc(*length > 0 ? (size_t)*length : 1);
    if (bytes && *length > 0) (*env)->GetByteArrayRegion(env, array, 0, *length, (jbyte *)bytes);
    return bytes;
}

/// [width, height, opaque, pixels…] as NativeServices.imageDecode answers.
static jintArray int_result(JNIEnv *env, int width, int height, int opaque, const uint32_t *pixels) {
    jsize count = 3 + (pixels ? (jsize)width * (jsize)height : 0);
    jintArray result = (*env)->NewIntArray(env, count);
    if (!result) return NULL;
    jint head[3] = { width, height, opaque };
    (*env)->SetIntArrayRegion(env, result, 0, 3, head);
    if (pixels) (*env)->SetIntArrayRegion(env, result, 3, count - 3, (const jint *)pixels);
    return result;
}

static jintArray JNICALL image_decode(JNIEnv *env, jclass cls, jbyteArray data, jint sample, jboolean bounds_only) {
    int length = 0;
    void *bytes = bytes_from_java(env, data, &length);
    if (!bytes) return NULL;
    int width = 0, height = 0, opaque = 0;
    uint32_t *pixels = NULL;
    int status = image_services.image_decode(bytes, length, sample, &width, &height, &opaque, bounds_only ? NULL : &pixels);
    free(bytes);
    if (status != 0) { free(pixels); return NULL; }
    jintArray result = int_result(env, width, height, opaque, pixels);
    free(pixels);
    return result;
}

static jbyteArray JNICALL image_encode(JNIEnv *env, jclass cls, jintArray pixels, jint width, jint height, jint format, jint quality) {
    if (!pixels || width <= 0 || height <= 0) return NULL;
    jsize count = (jsize)width * (jsize)height;
    if ((*env)->GetArrayLength(env, pixels) < count) return NULL;
    uint32_t *buffer = malloc((size_t)count * 4);
    if (!buffer) return NULL;
    (*env)->GetIntArrayRegion(env, pixels, 0, count, (jint *)buffer);
    int length = 0;
    void *encoded = image_services.image_encode(buffer, width, height, format, quality, &length);
    free(buffer);
    if (!encoded) return NULL;
    jbyteArray result = (*env)->NewByteArray(env, length);
    if (result) (*env)->SetByteArrayRegion(env, result, 0, length, (const jbyte *)encoded);
    free(encoded);
    return result;
}

static jlong JNICALL pdf_open(JNIEnv *env, jclass cls, jbyteArray data) {
    int length = 0;
    void *bytes = bytes_from_java(env, data, &length);
    if (!bytes) return 0;
    void *document = image_services.pdf_open(bytes, length);
    free(bytes);
    return (jlong)(intptr_t)document;
}

static jint JNICALL pdf_page_count(JNIEnv *env, jclass cls, jlong handle) {
    return handle ? image_services.pdf_page_count((void *)(intptr_t)handle) : 0;
}

static jintArray JNICALL pdf_page_size(JNIEnv *env, jclass cls, jlong handle, jint index) {
    int width = 0, height = 0;
    if (!handle || image_services.pdf_page_size((void *)(intptr_t)handle, index, &width, &height) != 0) return NULL;
    jintArray result = (*env)->NewIntArray(env, 2);
    jint size[2] = { width, height };
    if (result) (*env)->SetIntArrayRegion(env, result, 0, 2, size);
    return result;
}

static jintArray JNICALL pdf_render(JNIEnv *env, jclass cls, jlong handle, jint index, jint width, jint height, jfloatArray transform) {
    if (!handle || width <= 0 || height <= 0 || !transform || (*env)->GetArrayLength(env, transform) < 6) return NULL;
    float values[6];
    (*env)->GetFloatArrayRegion(env, transform, 0, 6, values);
    uint32_t *pixels = image_services.pdf_render((void *)(intptr_t)handle, index, width, height, values);
    if (!pixels) return NULL;
    jsize count = (jsize)width * (jsize)height;
    jintArray result = (*env)->NewIntArray(env, count);
    if (result) (*env)->SetIntArrayRegion(env, result, 0, count, (const jint *)pixels);
    free(pixels);
    return result;
}

static void JNICALL pdf_close(JNIEnv *env, jclass cls, jlong handle) {
    if (handle) image_services.pdf_close((void *)(intptr_t)handle);
}

/// Registers the image natives when the app set the services, and tells the host it has them.
static void register_images(JNIEnv *env) {
    if (!has_image_services) return;
    jmethodID registered = (*env)->GetStaticMethodID(env, services_class, "registeredImages", "()V");
    if (!registered) { (*env)->ExceptionClear(env); return; }
    JNINativeMethod natives[] = {
        { "imageDecode", "([BIZ)[I", (void *)image_decode },
        { "imageEncode", "([IIIII)[B", (void *)image_encode },
        { "pdfOpen", "([B)J", (void *)pdf_open },
        { "pdfPageCount", "(J)I", (void *)pdf_page_count },
        { "pdfPageSize", "(JI)[I", (void *)pdf_page_size },
        { "pdfRender", "(JIII[F)[I", (void *)pdf_render },
        { "pdfClose", "(J)V", (void *)pdf_close },
    };
    if ((*env)->RegisterNatives(env, services_class, natives, sizeof(natives) / sizeof(natives[0])) != JNI_OK) {
        (*env)->ExceptionClear(env);
        return;
    }
    (*env)->CallStaticVoidMethod(env, services_class, registered);
    (*env)->ExceptionClear(env);
}

// ---- registration ----

void nobu_register_host_services(JNIEnv *env) {
    (*env)->GetJavaVM(env, &services_vm);
    jclass local = (*env)->FindClass(env, "nobuyomi/host/NativeServices");
    if (!local) { (*env)->ExceptionClear(env); return; }
    services_class = (jclass)(*env)->NewGlobalRef(env, local);
    (*env)->DeleteLocalRef(env, local);
    js_call_method = (*env)->GetStaticMethodID(env, services_class, "jsCall", "(ILjava/lang/String;Ljava/lang/String;)Ljava/lang/String;");
    jmethodID registered = (*env)->GetStaticMethodID(env, services_class, "registered", "(Z)V");
    if (!js_call_method || !registered) { (*env)->ExceptionClear(env); return; }

    JNINativeMethod natives[] = {
        { "jsCreate", "()J", (void *)js_create },
        { "jsEvaluate", "(JLjava/lang/String;Ljava/lang/String;)Ljava/lang/String;", (void *)js_evaluate },
        { "jsDestroy", "(J)V", (void *)js_destroy },
        { "webView", "(Ljava/lang/String;Ljava/lang/String;)V", (void *)web_view },
    };
    if ((*env)->RegisterNatives(env, services_class, natives, sizeof(natives) / sizeof(natives[0])) != JNI_OK) {
        (*env)->ExceptionClear(env);
        return;
    }
    (*env)->CallStaticVoidMethod(env, services_class, registered, (jboolean)(web_handler != NULL));
    (*env)->ExceptionClear(env);
    register_tls(env);
    register_images(env);
}
