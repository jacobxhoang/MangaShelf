package android.graphics;

import yomu.host.NativeServices;
import yomu.host.image.DesktopImageCodec;

/**
 * Decodes and encodes images for {@link Bitmap} and {@link BitmapFactory}: with iOS's ImageIO
 * through the app's natives, or with javax.imageio on a desktop JVM (which iOS lacks).
 */
final class ImageCodec {
    private ImageCodec() {}

    /** A decoded image: its size, and its pixels unless only the size was asked for. */
    static final class Decoded {
        final int width;
        final int height;
        final int[] pixels;
        final boolean opaque;

        Decoded(int width, int height, int[] pixels, boolean opaque) {
            this.width = width;
            this.height = height;
            this.pixels = pixels;
            this.opaque = opaque;
        }
    }

    /** The image's size and pixels, at 1/[sampleSize] of its size; null when it can't be read. */
    static Decoded decode(byte[] data, int offset, int length, int sampleSize, boolean boundsOnly) {
        if (data == null || length <= 0) return null;
        byte[] bytes = data;
        if (offset != 0 || length != data.length) {
            bytes = new byte[length];
            System.arraycopy(data, offset, bytes, 0, length);
        }
        int sample = Math.max(1, sampleSize);
        int[] result = NativeServices.getHasImages()
                ? NativeServices.imageDecode(bytes, sample, boundsOnly)
                : DesktopImageCodec.decode(bytes, sample, boundsOnly);
        if (result == null || result.length < 3) return null;
        int width = result[0];
        int height = result[1];
        if (width <= 0 || height <= 0) return null;
        if (boundsOnly) return new Decoded(width, height, null, false);
        int[] pixels = new int[width * height];
        System.arraycopy(result, 3, pixels, 0, Math.min(pixels.length, result.length - 3));
        return new Decoded(width, height, pixels, result[2] != 0);
    }

    static Bitmap decodeBitmap(byte[] data, int offset, int length, int sampleSize, Bitmap.Config config) {
        Decoded decoded = decode(data, offset, length, sampleSize, false);
        if (decoded == null) return null;
        Bitmap bitmap = new Bitmap(decoded.width, decoded.height, decoded.pixels, config);
        bitmap.opaque = decoded.opaque;
        return bitmap;
    }

    /** The pixels as JPEG (0), PNG (1) or WebP; WebP comes out as PNG or JPEG, which iOS can make. */
    static byte[] encode(int[] pixels, int width, int height, Bitmap.CompressFormat format, int quality) {
        int kind;
        switch (format) {
            case JPEG:
            case WEBP_LOSSY:
                kind = 0;
                break;
            case WEBP:
                kind = quality >= 100 ? 1 : 0;
                break;
            default:
                kind = 1;
        }
        return NativeServices.getHasImages()
                ? NativeServices.imageEncode(pixels, width, height, kind, quality)
                : DesktopImageCodec.encode(pixels, width, height, kind, quality);
    }

    /** The image type from its first bytes, as BitmapFactory reports it. */
    static String mimeType(byte[] data, int offset, int length) {
        if (length >= 3 && (data[offset] & 0xFF) == 0xFF && (data[offset + 1] & 0xFF) == 0xD8) return "image/jpeg";
        if (length >= 8 && (data[offset] & 0xFF) == 0x89 && data[offset + 1] == 'P' && data[offset + 2] == 'N' && data[offset + 3] == 'G') return "image/png";
        if (length >= 6 && data[offset] == 'G' && data[offset + 1] == 'I' && data[offset + 2] == 'F') return "image/gif";
        if (length >= 12 && data[offset] == 'R' && data[offset + 1] == 'I' && data[offset + 2] == 'F' && data[offset + 3] == 'F'
                && data[offset + 8] == 'W' && data[offset + 9] == 'E' && data[offset + 10] == 'B' && data[offset + 11] == 'P') return "image/webp";
        if (length >= 2 && data[offset] == 'B' && data[offset + 1] == 'M') return "image/bmp";
        if (length >= 12 && data[offset + 4] == 'f' && data[offset + 5] == 't' && data[offset + 6] == 'y' && data[offset + 7] == 'p') {
            String brand = new String(data, offset + 8, 4, java.nio.charset.StandardCharsets.US_ASCII);
            if (brand.startsWith("avi")) return "image/avif";
            if (brand.startsWith("hei") || brand.startsWith("mif")) return "image/heif";
        }
        return null;
    }
}
