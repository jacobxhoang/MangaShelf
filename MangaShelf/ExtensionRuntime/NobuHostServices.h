// What the app offers the extension host (nobuyomi.host.NativeServices): JavaScriptCore, and web
// views and TLS connections through handlers the app sets. Registered as JNI natives when the VM starts.
#ifndef NOBU_HOST_SERVICES_H
#define NOBU_HOST_SERVICES_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Handles a web view command (a method and JSON parameters). Called on Java threads; must not block.
typedef void (*nobu_web_handler)(const char *command, const char *params_json);

/// Sets the web view handler. Call before the VM starts; without it extensions have no WebView.
void nobu_set_web_handler(nobu_web_handler handler);

/// Opens a TLS connection to `address`:`port` (an IP address) for `server_name`, offering the `alpn`
/// protocols (comma separated), within `timeout_ms`. Returns a string the caller frees:
/// "handle	version	cipher suite	agreed protocol	certificates" (base64 DER, comma separated),
/// or "!" and why it failed. Called on Java threads; blocks until the handshake ends.
typedef char *(*nobu_tls_open)(const char *address, int port, const char *server_name, const char *alpn, int timeout_ms);
/// Reads up to `length` bytes, waiting at most `timeout_ms` (0: no limit). Returns the count, -1 at
/// the end of the stream, -2 when the time ran out, -3 when the connection failed or was closed.
typedef int (*nobu_tls_read)(int64_t handle, void *buffer, int length, int timeout_ms);
/// Writes all `length` bytes. Returns 0, or -1 when the connection failed or was closed.
typedef int (*nobu_tls_write)(int64_t handle, const void *buffer, int length);
/// Closes the connection; a read waiting on it returns.
typedef void (*nobu_tls_close)(int64_t handle);

/// Sets the TLS handlers. Call before the VM starts; without them the host uses Java's TLS.
void nobu_set_tls_handlers(nobu_tls_open open, nobu_tls_read read, nobu_tls_write write, nobu_tls_close close);

/// Images and PDF pages for the host's android.graphics (Bitmap, BitmapFactory, PdfRenderer).
/// Pixels are unpremultiplied ARGB in 32-bit words, row by row. Called on Java threads.
typedef struct {
    /// Reads an image at 1/`sample` of its size into `width`, `height` and `opaque` (1 when no pixel
    /// is see-through). Unless `pixels` is NULL, sets it to the pixels, which the caller frees.
    /// Returns 0, or -1 when the data isn't an image.
    int (*image_decode)(const void *data, int length, int sample, int *width, int *height, int *opaque, uint32_t **pixels);
    /// Encodes as JPEG (`format` 0) or PNG (1). Returns bytes the caller frees and sets `length`, or NULL.
    void *(*image_encode)(const uint32_t *pixels, int width, int height, int format, int quality, int *length);
    /// Opens a PDF document, or returns NULL when it isn't one or is locked.
    void *(*pdf_open)(const void *data, int length);
    int (*pdf_page_count)(void *document);
    /// The page's size in points, turned as the page says. Returns 0, or -1 for a bad index.
    int (*pdf_page_size)(void *document, int index, int *width, int *height);
    /// Draws a page onto a transparent `width`×`height` picture; `transform` maps page points (from
    /// the top left) to pixels as x' = t0·x + t1·y + t2, y' = t3·x + t4·y + t5. Returns pixels the
    /// caller frees, or NULL.
    uint32_t *(*pdf_render)(void *document, int index, int width, int height, const float *transform);
    void (*pdf_close)(void *document);
} nobu_image_services;

/// Sets the image services. Call before the VM starts; without them the host uses javax.imageio.
void nobu_set_image_services(const nobu_image_services *services);

/// iOS's ImageIO and PDF renderer as image services (NobuImageServices.c).
void nobu_install_image_services(void);

#ifdef __cplusplus
}
#endif

#endif
