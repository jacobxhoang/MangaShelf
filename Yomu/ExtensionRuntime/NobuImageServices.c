// Images and PDF pages for the extension host, on iOS's ImageIO and CoreGraphics. Kept apart from
// NobuHostServices.c so that file builds without these frameworks (the CI smoke launcher).
#include "NobuHostServices.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>

/// Pixels in memory as 32-bit words 0xAARRGGBB: what Java's int pixels are.
static const CGBitmapInfo premultiplied_argb = kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little;

/// Made once in nobu_install_image_services, before any Java thread asks.
static CGColorSpaceRef srgb_space;

static CGColorSpaceRef srgb(void) {
    return srgb_space;
}

static CGContextRef make_context(int width, int height, uint32_t **pixels) {
    *pixels = calloc((size_t)width * (size_t)height, 4);
    if (!*pixels) return NULL;
    CGContextRef context = CGBitmapContextCreate(*pixels, (size_t)width, (size_t)height, 8, (size_t)width * 4, srgb(), premultiplied_argb);
    if (!context) { free(*pixels); *pixels = NULL; }
    return context;
}

/// Premultiplied to unpremultiplied, in place. Returns 1 when every pixel is opaque.
static int unpremultiply(uint32_t *pixels, size_t count) {
    int opaque = 1;
    for (size_t i = 0; i < count; i++) {
        uint32_t p = pixels[i];
        uint32_t a = p >> 24;
        if (a == 255) continue;
        opaque = 0;
        if (a == 0) { pixels[i] = 0; continue; }
        uint32_t r = (((p >> 16) & 0xFF) * 255 + a / 2) / a;
        uint32_t g = (((p >> 8) & 0xFF) * 255 + a / 2) / a;
        uint32_t b = ((p & 0xFF) * 255 + a / 2) / a;
        if (r > 255) r = 255;
        if (g > 255) g = 255;
        if (b > 255) b = 255;
        pixels[i] = (a << 24) | (r << 16) | (g << 8) | b;
    }
    return opaque;
}

static int number(CFDictionaryRef dictionary, CFStringRef key) {
    int value = 0;
    CFNumberRef n = dictionary ? CFDictionaryGetValue(dictionary, key) : NULL;
    if (n) CFNumberGetValue(n, kCFNumberIntType, &value);
    return value;
}

// ---- images ----

static int image_decode(const void *data, int length, int sample, int *width, int *height, int *opaque, uint32_t **pixels) {
    CFDataRef bytes = CFDataCreate(NULL, data, length);
    if (!bytes) return -1;
    CGImageSourceRef source = CGImageSourceCreateWithData(bytes, NULL);
    CFRelease(bytes);
    if (!source) return -1;
    if (CGImageSourceGetCount(source) < 1) { CFRelease(source); return -1; }
    CFDictionaryRef properties = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    int fullWidth = number(properties, kCGImagePropertyPixelWidth);
    int fullHeight = number(properties, kCGImagePropertyPixelHeight);
    if (properties) CFRelease(properties);
    if (sample < 1) sample = 1;
    if (!pixels) {
        CFRelease(source);
        if (fullWidth <= 0 || fullHeight <= 0) return -1;
        *width = (fullWidth + sample - 1) / sample;
        *height = (fullHeight + sample - 1) / sample;
        *opaque = 0;
        return 0;
    }
    CGImageRef image;
    if (sample > 1 && fullWidth > 0 && fullHeight > 0) {
        int longest = ((fullWidth > fullHeight ? fullWidth : fullHeight) + sample - 1) / sample;
        CFNumberRef size = CFNumberCreate(NULL, kCFNumberIntType, &longest);
        const void *keys[] = { kCGImageSourceCreateThumbnailFromImageAlways, kCGImageSourceThumbnailMaxPixelSize, kCGImageSourceCreateThumbnailWithTransform };
        const void *values[] = { kCFBooleanTrue, size, kCFBooleanFalse };
        CFDictionaryRef options = CFDictionaryCreate(NULL, keys, values, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        image = CGImageSourceCreateThumbnailAtIndex(source, 0, options);
        CFRelease(options);
        CFRelease(size);
    } else {
        image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    }
    CFRelease(source);
    if (!image) return -1;
    int w = (int)CGImageGetWidth(image);
    int h = (int)CGImageGetHeight(image);
    if (w <= 0 || h <= 0) { CGImageRelease(image); return -1; }
    uint32_t *buffer = NULL;
    CGContextRef context = make_context(w, h, &buffer);
    if (!context) { CGImageRelease(image); return -1; }
    CGContextSetBlendMode(context, kCGBlendModeCopy);
    CGContextDrawImage(context, CGRectMake(0, 0, w, h), image);
    CGContextRelease(context);
    CGImageRelease(image);
    *width = w;
    *height = h;
    *opaque = unpremultiply(buffer, (size_t)w * (size_t)h);
    *pixels = buffer;
    return 0;
}

static void free_pixels(void *info, const void *data, size_t size) {
    free((void *)data);
}

static void *image_encode(const uint32_t *pixels, int width, int height, int format, int quality, int *length) {
    size_t count = (size_t)width * (size_t)height;
    uint32_t *buffer = malloc(count * 4);
    if (!buffer) return NULL;
    for (size_t i = 0; i < count; i++) {
        uint32_t p = pixels[i];
        uint32_t a = p >> 24;
        if (a == 255) { buffer[i] = p; continue; }
        uint32_t r = (((p >> 16) & 0xFF) * a + 127) / 255;
        uint32_t g = (((p >> 8) & 0xFF) * a + 127) / 255;
        uint32_t b = ((p & 0xFF) * a + 127) / 255;
        buffer[i] = (a << 24) | (r << 16) | (g << 8) | b;
    }
    int jpeg = format == 0;
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, buffer, count * 4, free_pixels);
    if (!provider) { free(buffer); return NULL; }
    // JPEG has no alpha: premultiplied colors without it are the picture over black, as on Android.
    CGBitmapInfo info = jpeg ? (kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little) : premultiplied_argb;
    CGImageRef image = CGImageCreate((size_t)width, (size_t)height, 8, 32, (size_t)width * 4, srgb(), info, provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    if (!image) return NULL;
    CFMutableDataRef output = CFDataCreateMutable(NULL, 0);
    CGImageDestinationRef destination = CGImageDestinationCreateWithData(output, jpeg ? CFSTR("public.jpeg") : CFSTR("public.png"), 1, NULL);
    void *result = NULL;
    if (destination) {
        float compression = (quality < 0 ? 0 : quality > 100 ? 100 : quality) / 100.0f;
        CFNumberRef value = CFNumberCreate(NULL, kCFNumberFloatType, &compression);
        const void *keys[] = { kCGImageDestinationLossyCompressionQuality };
        const void *values[] = { value };
        CFDictionaryRef options = CFDictionaryCreate(NULL, keys, values, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CGImageDestinationAddImage(destination, image, jpeg ? options : NULL);
        if (CGImageDestinationFinalize(destination)) {
            CFIndex size = CFDataGetLength(output);
            result = malloc(size > 0 ? (size_t)size : 1);
            if (result) {
                CFDataGetBytes(output, CFRangeMake(0, size), result);
                *length = (int)size;
            }
        }
        CFRelease(options);
        CFRelease(value);
        CFRelease(destination);
    }
    CFRelease(output);
    CGImageRelease(image);
    return result;
}

// ---- PDF pages ----

static void *pdf_open(const void *data, int length) {
    CFDataRef bytes = CFDataCreate(NULL, data, length);
    if (!bytes) return NULL;
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(bytes);
    CFRelease(bytes);
    if (!provider) return NULL;
    CGPDFDocumentRef document = CGPDFDocumentCreateWithProvider(provider);
    CGDataProviderRelease(provider);
    if (!document) return NULL;
    if (CGPDFDocumentIsEncrypted(document) && !CGPDFDocumentIsUnlocked(document) && !CGPDFDocumentUnlockWithPassword(document, "")) {
        CGPDFDocumentRelease(document);
        return NULL;
    }
    return (void *)document;
}

static int pdf_page_count(void *document) {
    return (int)CGPDFDocumentGetNumberOfPages((CGPDFDocumentRef)document);
}

/// The page's crop box size, turned as the page says.
static CGPDFPageRef page_at(void *document, int index, CGFloat *width, CGFloat *height) {
    if (index < 0) return NULL;
    CGPDFPageRef page = CGPDFDocumentGetPage((CGPDFDocumentRef)document, (size_t)index + 1);
    if (!page) return NULL;
    CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);
    int turned = (CGPDFPageGetRotationAngle(page) / 90) % 2 != 0;
    *width = turned ? box.size.height : box.size.width;
    *height = turned ? box.size.width : box.size.height;
    return page;
}

static int pdf_page_size(void *document, int index, int *width, int *height) {
    CGFloat w = 0, h = 0;
    if (!page_at(document, index, &w, &h)) return -1;
    *width = (int)lround(w);
    *height = (int)lround(h);
    return 0;
}

static uint32_t *pdf_render(void *document, int index, int width, int height, const float *t) {
    CGFloat pageWidth = 0, pageHeight = 0;
    CGPDFPageRef page = page_at(document, index, &pageWidth, &pageHeight);
    if (!page) return NULL;
    uint32_t *pixels = NULL;
    CGContextRef context = make_context(width, height, &pixels);
    if (!context) return NULL;
    // Pixels from the top left, then Android's page-to-pixels transform, then page points from the
    // top left to the PDF's own space (from the bottom left, turned as the page says).
    CGContextTranslateCTM(context, 0, height);
    CGContextScaleCTM(context, 1, -1);
    CGContextConcatCTM(context, CGAffineTransformMake(t[0], t[3], t[1], t[4], t[2], t[5]));
    CGContextTranslateCTM(context, 0, pageHeight);
    CGContextScaleCTM(context, 1, -1);
    CGContextConcatCTM(context, CGPDFPageGetDrawingTransform(page, kCGPDFCropBox, CGRectMake(0, 0, pageWidth, pageHeight), 0, false));
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextDrawPDFPage(context, page);
    CGContextRelease(context);
    unpremultiply(pixels, (size_t)width * (size_t)height);
    return pixels;
}

static void pdf_close(void *document) {
    CGPDFDocumentRelease((CGPDFDocumentRef)document);
}

void nobu_install_image_services(void) {
    if (!srgb_space) srgb_space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    nobu_image_services services = {
        .image_decode = image_decode,
        .image_encode = image_encode,
        .pdf_open = pdf_open,
        .pdf_page_count = pdf_page_count,
        .pdf_page_size = pdf_page_size,
        .pdf_render = pdf_render,
        .pdf_close = pdf_close,
    };
    nobu_set_image_services(&services);
}
