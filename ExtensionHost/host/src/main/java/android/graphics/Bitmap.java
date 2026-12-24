package android.graphics;

import android.annotation.ColorInt;
import android.annotation.NonNull;
import android.annotation.Nullable;
import java.io.IOException;
import java.io.OutputStream;
import java.util.Arrays;

/**
 * Android's Bitmap on an array of ARGB pixels, in place of AndroidCompat's, which draws with
 * java.awt. iOS's Java runtime has no java.awt, so extensions that cut and reassemble scrambled
 * pages failed there. Decoding and encoding go through {@link ImageCodec}: iOS's ImageIO in the
 * app, javax.imageio on a desktop.
 */
public final class Bitmap {
    final int width;
    final int height;
    /** Non-premultiplied ARGB, row by row. */
    final int[] pixels;
    /** Whether every pixel is known to be opaque, which lets Canvas copy rows instead of blending. */
    boolean opaque;
    private Config config;
    boolean recycled;
    private boolean mutable = true;
    private int density = 160;

    Bitmap(int width, int height, int[] pixels, Config config) {
        this.width = width;
        this.height = height;
        this.pixels = pixels;
        this.config = config == null ? Config.ARGB_8888 : config;
    }

    public enum CompressFormat {
        JPEG(0),
        PNG(1),
        WEBP(2),
        WEBP_LOSSY(3),
        WEBP_LOSSLESS(4);

        CompressFormat(int nativeInt) {
            this.nativeInt = nativeInt;
        }

        final int nativeInt;
    }

    public enum Config {
        ALPHA_8(1),
        RGB_565(3),
        ARGB_4444(4),
        ARGB_8888(5),
        RGBA_F16(6),
        HARDWARE(7),
        RGBA_1010102(8);

        final int nativeInt;

        Config(int nativeInt) {
            this.nativeInt = nativeInt;
        }
    }

    public int getWidth() {
        return width;
    }

    public int getHeight() {
        return height;
    }

    public int getScaledWidth(int targetDensity) {
        return width;
    }

    public int getScaledHeight(int targetDensity) {
        return height;
    }

    public int getDensity() {
        return density;
    }

    public void setDensity(int density) {
        this.density = density;
    }

    public int getRowBytes() {
        return width * 4;
    }

    public int getByteCount() {
        return width * height * 4;
    }

    public int getAllocationByteCount() {
        return getByteCount();
    }

    public boolean hasAlpha() {
        return config != Config.RGB_565;
    }

    public void setHasAlpha(boolean hasAlpha) {
        if (hasAlpha) opaque = false;
    }

    public boolean isMutable() {
        return mutable;
    }

    public boolean isRecycled() {
        return recycled;
    }

    public void recycle() {
        recycled = true;
    }

    public boolean isPremultiplied() {
        return false;
    }

    public void setPremultiplied(boolean premultiplied) {}

    public int getGenerationId() {
        return System.identityHashCode(this);
    }

    @Nullable
    public final Config getConfig() {
        return config;
    }

    public void setConfig(@NonNull Config config) {
        this.config = config;
    }

    private static void checkXYSign(int x, int y) {
        if (x < 0) throw new IllegalArgumentException("x must be >= 0");
        if (y < 0) throw new IllegalArgumentException("y must be >= 0");
    }

    private static void checkWidthHeight(int width, int height) {
        if (width <= 0) throw new IllegalArgumentException("width must be > 0");
        if (height <= 0) throw new IllegalArgumentException("height must be > 0");
    }

    // ---- creating ----

    public static Bitmap createBitmap(int width, int height, @NonNull Config config) {
        checkWidthHeight(width, height);
        return new Bitmap(width, height, new int[width * height], config);
    }

    public static Bitmap createBitmap(int width, int height, @NonNull Config config, boolean hasAlpha) {
        return createBitmap(width, height, config);
    }

    public static Bitmap createBitmap(@NonNull Bitmap source) {
        return createBitmap(source, 0, 0, source.width, source.height);
    }

    public static Bitmap createBitmap(@NonNull Bitmap source, int x, int y, int width, int height) {
        checkXYSign(x, y);
        checkWidthHeight(width, height);
        if (x + width > source.width) throw new IllegalArgumentException("x + width must be <= bitmap.width()");
        if (y + height > source.height) throw new IllegalArgumentException("y + height must be <= bitmap.height()");
        int[] copied = new int[width * height];
        for (int row = 0; row < height; row++) {
            System.arraycopy(source.pixels, (y + row) * source.width + x, copied, row * width, width);
        }
        Bitmap part = new Bitmap(width, height, copied, source.config);
        part.opaque = source.opaque;
        return part;
    }

    /** Cuts out a part and transforms it; scales and 90° turns are what extensions use. */
    public static Bitmap createBitmap(@NonNull Bitmap source, int x, int y, int width, int height,
            @Nullable Matrix m, boolean filter) {
        Bitmap part = createBitmap(source, x, y, width, height);
        if (m == null || m.isIdentity()) return part;
        RectF bounds = new RectF(0, 0, width, height);
        m.mapRect(bounds);
        int outWidth = Math.max(1, Math.round(bounds.width()));
        int outHeight = Math.max(1, Math.round(bounds.height()));
        Bitmap result = createBitmap(outWidth, outHeight, source.config);
        Canvas canvas = new Canvas(result);
        canvas.translate(-bounds.left, -bounds.top);
        canvas.concat(m);
        canvas.drawBitmap(part, 0f, 0f, null);
        return result;
    }

    public static Bitmap createBitmap(@NonNull int[] colors, int width, int height, Config config) {
        return createBitmap(colors, 0, width, width, height, config);
    }

    public static Bitmap createBitmap(@NonNull int[] colors, int offset, int stride, int width, int height, Config config) {
        checkWidthHeight(width, height);
        Bitmap bitmap = createBitmap(width, height, config);
        bitmap.setPixels(colors, offset, stride, 0, 0, width, height);
        return bitmap;
    }

    public static Bitmap createScaledBitmap(@NonNull Bitmap source, int dstWidth, int dstHeight, boolean filter) {
        if (dstWidth == source.width && dstHeight == source.height) return source;
        Bitmap result = createBitmap(dstWidth, dstHeight, source.config);
        new Canvas(result).drawBitmap(source, null, new Rect(0, 0, dstWidth, dstHeight), null);
        result.opaque = source.opaque;
        return result;
    }

    public Bitmap copy(Config config, boolean isMutable) {
        Bitmap copy = new Bitmap(width, height, Arrays.copyOf(pixels, pixels.length), config);
        copy.mutable = isMutable;
        copy.opaque = opaque;
        return copy;
    }

    public Bitmap extractAlpha() {
        int[] alpha = new int[pixels.length];
        for (int i = 0; i < pixels.length; i++) alpha[i] = pixels[i] & 0xFF000000;
        return new Bitmap(width, height, alpha, Config.ALPHA_8);
    }

    // ---- pixels ----

    private void checkPixelsAccess(int x, int y, int width, int height, int offset, int stride, int[] pixels) {
        checkXYSign(x, y);
        if (width < 0) throw new IllegalArgumentException("width must be >= 0");
        if (height < 0) throw new IllegalArgumentException("height must be >= 0");
        if (x + width > this.width) throw new IllegalArgumentException("x + width must be <= bitmap.width()");
        if (y + height > this.height) throw new IllegalArgumentException("y + height must be <= bitmap.height()");
        if (Math.abs(stride) < width) throw new IllegalArgumentException("abs(stride) must be >= width");
        int lastScanline = offset + (height - 1) * stride;
        if (offset < 0 || offset + width > pixels.length || lastScanline < 0 || lastScanline + width > pixels.length) {
            throw new ArrayIndexOutOfBoundsException();
        }
    }

    private void checkPixelAccess(int x, int y) {
        checkXYSign(x, y);
        if (x >= width) throw new IllegalArgumentException("x must be < bitmap.width()");
        if (y >= height) throw new IllegalArgumentException("y must be < bitmap.height()");
    }

    public void getPixels(@ColorInt int[] out, int offset, int stride, int x, int y, int width, int height) {
        checkPixelsAccess(x, y, width, height, offset, stride, out);
        for (int row = 0; row < height; row++) {
            System.arraycopy(pixels, (y + row) * this.width + x, out, offset + row * stride, width);
        }
    }

    @ColorInt
    public int getPixel(int x, int y) {
        checkPixelAccess(x, y);
        return pixels[y * width + x];
    }

    public void setPixel(int x, int y, @ColorInt int color) {
        checkPixelAccess(x, y);
        pixels[y * width + x] = color;
        if ((color >>> 24) != 255) opaque = false;
    }

    public void setPixels(@NonNull @ColorInt int[] in, int offset, int stride, int x, int y, int width, int height) {
        if (width == 0 || height == 0) return;
        checkPixelsAccess(x, y, width, height, offset, stride, in);
        for (int row = 0; row < height; row++) {
            System.arraycopy(in, offset + row * stride, pixels, (y + row) * this.width + x, width);
        }
        if (opaque) {
            for (int row = 0; row < height && opaque; row++) {
                int start = offset + row * stride;
                for (int i = start; i < start + width; i++) {
                    if ((in[i] >>> 24) != 255) {
                        opaque = false;
                        break;
                    }
                }
            }
        }
    }

    public void eraseColor(@ColorInt int color) {
        Arrays.fill(pixels, color);
        opaque = (color >>> 24) == 255;
    }

    public boolean sameAs(Bitmap other) {
        return other != null && other.width == width && other.height == height && Arrays.equals(other.pixels, pixels);
    }

    /** Android's in-memory layout for ARGB_8888: R, G, B, A bytes per pixel, premultiplied. */
    public void copyPixelsToBuffer(@NonNull java.nio.Buffer dst) {
        if (dst instanceof java.nio.IntBuffer) {
            java.nio.IntBuffer ints = (java.nio.IntBuffer) dst;
            for (int color : pixels) ints.put(Integer.reverseBytes(toRgbaPremultiplied(color)));
        } else if (dst instanceof java.nio.ByteBuffer) {
            java.nio.ByteBuffer bytes = (java.nio.ByteBuffer) dst;
            for (int color : pixels) {
                int rgba = toRgbaPremultiplied(color);
                bytes.put((byte) (rgba >>> 24)).put((byte) (rgba >>> 16)).put((byte) (rgba >>> 8)).put((byte) rgba);
            }
        } else {
            throw new RuntimeException("unsupported Buffer subclass");
        }
    }

    public void copyPixelsFromBuffer(@NonNull java.nio.Buffer src) {
        if (src instanceof java.nio.IntBuffer) {
            java.nio.IntBuffer ints = (java.nio.IntBuffer) src;
            for (int i = 0; i < pixels.length; i++) pixels[i] = fromRgbaPremultiplied(Integer.reverseBytes(ints.get()));
        } else if (src instanceof java.nio.ByteBuffer) {
            java.nio.ByteBuffer bytes = (java.nio.ByteBuffer) src;
            for (int i = 0; i < pixels.length; i++) pixels[i] = fromRgbaPremultiplied(bytes.getInt());
        } else {
            throw new RuntimeException("unsupported Buffer subclass");
        }
        opaque = false;
    }

    private static int toRgbaPremultiplied(int argb) {
        int a = argb >>> 24;
        int r = ((argb >> 16) & 0xFF) * a / 255;
        int g = ((argb >> 8) & 0xFF) * a / 255;
        int b = (argb & 0xFF) * a / 255;
        return (r << 24) | (g << 16) | (b << 8) | a;
    }

    private static int fromRgbaPremultiplied(int rgba) {
        int a = rgba & 0xFF;
        if (a == 0) return 0;
        int r = Math.min(255, ((rgba >>> 24) & 0xFF) * 255 / a);
        int g = Math.min(255, ((rgba >>> 16) & 0xFF) * 255 / a);
        int b = Math.min(255, ((rgba >>> 8) & 0xFF) * 255 / a);
        return (a << 24) | (r << 16) | (g << 8) | b;
    }

    public void prepareToDraw() {}

    public Bitmap asShared() {
        return this;
    }

    // ---- encoding ----

    public boolean compress(CompressFormat format, int quality, OutputStream stream) {
        if (stream == null) throw new NullPointerException();
        if (quality < 0 || quality > 100) throw new IllegalArgumentException("quality must be 0..100");
        byte[] encoded = ImageCodec.encode(pixels, width, height, format, quality);
        if (encoded == null) return false;
        try {
            stream.write(encoded);
            return true;
        } catch (IOException e) {
            throw new RuntimeException(e);
        }
    }
}
