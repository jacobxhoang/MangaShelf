package android.graphics;

import android.annotation.Nullable;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;

/**
 * Android's BitmapFactory, decoding through {@link ImageCodec} (iOS's ImageIO in the app,
 * javax.imageio on a desktop) instead of AndroidCompat's java.awt.
 */
public class BitmapFactory {
    public static class Options {
        public Options() {
            inScaled = true;
            inPremultiplied = true;
        }

        public Bitmap inBitmap;
        public boolean inMutable;
        public boolean inJustDecodeBounds;
        public int inSampleSize;
        public Bitmap.Config inPreferredConfig = Bitmap.Config.ARGB_8888;
        public ColorSpace inPreferredColorSpace = null;
        public boolean inPremultiplied;
        @Deprecated
        public boolean inDither;
        public int inDensity;
        public int inTargetDensity;
        public int inScreenDensity;
        public boolean inScaled;
        @Deprecated
        public boolean inPurgeable;
        @Deprecated
        public boolean inInputShareable;
        @Deprecated
        public boolean inPreferQualityOverSpeed;
        public int outWidth;
        public int outHeight;
        public String outMimeType;
        public Bitmap.Config outConfig;
        public ColorSpace outColorSpace;
        public byte[] inTempStorage;
        @Deprecated
        public boolean mCancel;

        @Deprecated
        public void requestCancelDecode() {
            mCancel = true;
        }
    }

    public static Bitmap decodeByteArray(byte[] data, int offset, int length, @Nullable Options opts) {
        if ((offset | length) < 0 || data.length < offset + length) throw new ArrayIndexOutOfBoundsException();
        if (opts == null) return ImageCodec.decodeBitmap(data, offset, length, 1, Bitmap.Config.ARGB_8888);
        opts.outMimeType = ImageCodec.mimeType(data, offset, length);
        ImageCodec.Decoded decoded = ImageCodec.decode(data, offset, length, opts.inSampleSize, opts.inJustDecodeBounds);
        if (decoded == null) {
            opts.outWidth = -1;
            opts.outHeight = -1;
            return null;
        }
        opts.outWidth = decoded.width;
        opts.outHeight = decoded.height;
        opts.outConfig = Bitmap.Config.ARGB_8888;
        if (opts.inJustDecodeBounds) return null;
        Bitmap bitmap = new Bitmap(decoded.width, decoded.height, decoded.pixels,
                opts.inPreferredConfig == null ? Bitmap.Config.ARGB_8888 : opts.inPreferredConfig);
        bitmap.opaque = decoded.opaque;
        return bitmap;
    }

    public static Bitmap decodeByteArray(byte[] data, int offset, int length) {
        return decodeByteArray(data, offset, length, null);
    }

    @Nullable
    public static Bitmap decodeStream(@Nullable InputStream is, @Nullable Rect outPadding, @Nullable Options opts) {
        if (is == null) return null;
        byte[] data;
        try {
            ByteArrayOutputStream buffer = new ByteArrayOutputStream();
            byte[] chunk = new byte[16384];
            int read;
            while ((read = is.read(chunk)) != -1) buffer.write(chunk, 0, read);
            data = buffer.toByteArray();
        } catch (IOException e) {
            return null;
        }
        if (outPadding != null) outPadding.set(-1, -1, -1, -1);
        return decodeByteArray(data, 0, data.length, opts);
    }

    @Nullable
    public static Bitmap decodeStream(@Nullable InputStream is) {
        return decodeStream(is, null, null);
    }

    public static Bitmap decodeFile(String pathName, @Nullable Options opts) {
        try (InputStream stream = new FileInputStream(pathName)) {
            return decodeStream(stream, null, opts);
        } catch (IOException e) {
            return null;
        }
    }

    public static Bitmap decodeFile(String pathName) {
        return decodeFile(pathName, null);
    }
}
