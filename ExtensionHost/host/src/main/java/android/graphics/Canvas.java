package android.graphics;

import android.annotation.ColorInt;
import android.annotation.ColorLong;
import android.annotation.NonNull;
import android.annotation.Nullable;
import java.util.ArrayList;
import java.util.List;

/**
 * Android's Canvas over a {@link Bitmap}'s pixels, in place of AndroidCompat's, which draws with
 * java.awt (missing on iOS). It covers what page descramblers use: drawing bitmaps through moves,
 * scales and turns, filling colors and rectangles, clipping to rectangles. Text isn't drawn.
 */
public class Canvas {
    private Bitmap bitmap;
    private Matrix matrix = new Matrix();
    /** In pixels of the bitmap. */
    private Rect clip = new Rect();
    private final List<Matrix> savedMatrices = new ArrayList<>();
    private final List<Rect> savedClips = new ArrayList<>();
    private int density = 160;

    public Canvas() {}

    public Canvas(@NonNull Bitmap bitmap) {
        setBitmap(bitmap);
    }

    public void setBitmap(@Nullable Bitmap bitmap) {
        this.bitmap = bitmap;
        matrix.reset();
        savedMatrices.clear();
        savedClips.clear();
        if (bitmap != null) clip.set(0, 0, bitmap.width, bitmap.height);
        else clip.setEmpty();
    }

    public boolean isHardwareAccelerated() {
        return false;
    }

    public boolean isOpaque() {
        return bitmap != null && bitmap.opaque;
    }

    public int getWidth() {
        return bitmap == null ? 0 : bitmap.width;
    }

    public int getHeight() {
        return bitmap == null ? 0 : bitmap.height;
    }

    public int getDensity() {
        return density;
    }

    public void setDensity(int density) {
        this.density = density;
    }

    public int getMaximumBitmapWidth() {
        return 32766;
    }

    public int getMaximumBitmapHeight() {
        return 32766;
    }

    // ---- state ----

    public int save() {
        savedMatrices.add(new Matrix(matrix));
        savedClips.add(new Rect(clip));
        return savedMatrices.size();
    }

    public int saveLayer(@Nullable RectF bounds, @Nullable Paint paint) {
        return save();
    }

    public int saveLayer(float left, float top, float right, float bottom, @Nullable Paint paint) {
        return save();
    }

    public int saveLayerAlpha(@Nullable RectF bounds, int alpha) {
        return save();
    }

    public int saveLayerAlpha(float left, float top, float right, float bottom, int alpha) {
        return save();
    }

    public void restore() {
        if (savedMatrices.isEmpty()) throw new IllegalStateException("Underflow in restore - more restores than saves");
        matrix = savedMatrices.remove(savedMatrices.size() - 1);
        clip = savedClips.remove(savedClips.size() - 1);
    }

    public int getSaveCount() {
        return savedMatrices.size() + 1;
    }

    public void restoreToCount(int saveCount) {
        if (saveCount < 1) throw new IllegalArgumentException("Underflow in restoreToCount - more restores than saves");
        while (getSaveCount() > saveCount) restore();
    }

    // ---- transforms ----

    public void translate(float dx, float dy) {
        if (dx != 0 || dy != 0) matrix.preTranslate(dx, dy);
    }

    public void scale(float sx, float sy) {
        if (sx != 1 || sy != 1) matrix.preScale(sx, sy);
    }

    public final void scale(float sx, float sy, float px, float py) {
        if (sx == 1 && sy == 1) return;
        translate(px, py);
        scale(sx, sy);
        translate(-px, -py);
    }

    public void rotate(float degrees) {
        if (degrees != 0) matrix.preRotate(degrees);
    }

    public final void rotate(float degrees, float px, float py) {
        if (degrees == 0) return;
        translate(px, py);
        rotate(degrees);
        translate(-px, -py);
    }

    public void skew(float sx, float sy) {
        if (sx != 0 || sy != 0) matrix.preSkew(sx, sy);
    }

    public void concat(@Nullable Matrix m) {
        if (m != null) matrix.preConcat(m);
    }

    public void setMatrix(@Nullable Matrix m) {
        matrix.set(m);
    }

    public void getMatrix(@NonNull Matrix ctm) {
        ctm.set(matrix);
    }

    public final @NonNull Matrix getMatrix() {
        return new Matrix(matrix);
    }

    // ---- clipping (rectangles only; others clip to their bounds) ----

    private Rect deviceBounds(float left, float top, float right, float bottom) {
        RectF mapped = new RectF(left, top, right, bottom);
        matrix.mapRect(mapped);
        Rect out = new Rect();
        mapped.round(out);
        return out;
    }

    public boolean clipRect(float left, float top, float right, float bottom) {
        if (!clip.intersect(deviceBounds(left, top, right, bottom))) clip.setEmpty();
        return !clip.isEmpty();
    }

    public boolean clipRect(@NonNull RectF rect) {
        return clipRect(rect.left, rect.top, rect.right, rect.bottom);
    }

    public boolean clipRect(@NonNull Rect rect) {
        return clipRect(rect.left, rect.top, rect.right, rect.bottom);
    }

    public boolean clipRect(int left, int top, int right, int bottom) {
        return clipRect((float) left, (float) top, (float) right, (float) bottom);
    }

    public boolean clipOutRect(float left, float top, float right, float bottom) {
        return !clip.isEmpty();
    }

    public boolean getClipBounds(@Nullable Rect bounds) {
        Matrix inverse = new Matrix();
        RectF local = new RectF(clip);
        if (matrix.invert(inverse)) inverse.mapRect(local);
        if (bounds != null) local.roundOut(bounds);
        return !clip.isEmpty();
    }

    public final @NonNull Rect getClipBounds() {
        Rect bounds = new Rect();
        getClipBounds(bounds);
        return bounds;
    }

    public boolean quickReject(float left, float top, float right, float bottom) {
        return !Rect.intersects(deviceBounds(left, top, right, bottom), clip);
    }

    public boolean quickReject(@NonNull RectF rect) {
        return quickReject(rect.left, rect.top, rect.right, rect.bottom);
    }

    // ---- bitmaps ----

    public void drawBitmap(@NonNull Bitmap source, float left, float top, @Nullable Paint paint) {
        Matrix m = new Matrix(matrix);
        m.preTranslate(left, top);
        draw(source, m, new Rect(0, 0, source.width, source.height), paint);
    }

    public void drawBitmap(@NonNull Bitmap source, @Nullable Rect src, @NonNull RectF dst, @Nullable Paint paint) {
        drawScaled(source, src, dst.left, dst.top, dst.right, dst.bottom, paint);
    }

    public void drawBitmap(@NonNull Bitmap source, @Nullable Rect src, @NonNull Rect dst, @Nullable Paint paint) {
        drawScaled(source, src, dst.left, dst.top, dst.right, dst.bottom, paint);
    }

    public void drawBitmap(@NonNull Bitmap source, @NonNull Matrix m, @Nullable Paint paint) {
        Matrix combined = new Matrix(matrix);
        combined.preConcat(m);
        draw(source, combined, new Rect(0, 0, source.width, source.height), paint);
    }

    public void drawBitmap(@NonNull int[] colors, int offset, int stride, float x, float y, int width, int height,
            boolean hasAlpha, @Nullable Paint paint) {
        if (width <= 0 || height <= 0) return;
        drawBitmap(Bitmap.createBitmap(colors, offset, stride, width, height, Bitmap.Config.ARGB_8888), x, y, paint);
    }

    public void drawBitmap(@NonNull int[] colors, int offset, int stride, int x, int y, int width, int height,
            boolean hasAlpha, @Nullable Paint paint) {
        drawBitmap(colors, offset, stride, (float) x, (float) y, width, height, hasAlpha, paint);
    }

    private void drawScaled(Bitmap source, Rect src, float left, float top, float right, float bottom, Paint paint) {
        Rect from = src == null ? new Rect(0, 0, source.width, source.height) : new Rect(src);
        if (!from.intersect(0, 0, source.width, source.height) || right <= left || bottom <= top) return;
        // Android maps the whole src rect onto dst, even the part outside the bitmap.
        float srcWidth = src == null ? source.width : src.width();
        float srcHeight = src == null ? source.height : src.height();
        float srcLeft = src == null ? 0 : src.left;
        float srcTop = src == null ? 0 : src.top;
        Matrix m = new Matrix(matrix);
        m.preTranslate(left, top);
        m.preScale((right - left) / srcWidth, (bottom - top) / srcHeight);
        m.preTranslate(-srcLeft, -srcTop);
        draw(source, m, from, paint);
    }

    private static int paintAlpha(Paint paint) {
        return paint == null ? 255 : paint.getAlpha();
    }

    /** Draws the [from] part of [source], mapped to the bitmap's pixels by [m]. */
    private void draw(Bitmap source, Matrix m, Rect from, Paint paint) {
        if (bitmap == null || source.recycled || from.isEmpty()) return;
        int alpha = paintAlpha(paint);
        if (alpha == 0) return;
        RectF mapped = new RectF(from);
        m.mapRect(mapped);
        Rect area = new Rect();
        mapped.round(area);
        if (!area.intersect(clip)) return;
        float[] v = m.v;
        boolean translateOnly = v[0] == 1 && v[1] == 0 && v[3] == 0 && v[4] == 1
                && v[2] == Math.rint(v[2]) && v[5] == Math.rint(v[5]);
        int[] dst = bitmap.pixels;
        int[] srcPixels = source.pixels;
        int dstWidth = bitmap.width;
        int srcWidth = source.width;
        if (translateOnly) {
            int dx = (int) v[2];
            int dy = (int) v[5];
            int width = area.width();
            if (source.opaque && alpha == 255) {
                for (int y = area.top; y < area.bottom; y++) {
                    System.arraycopy(srcPixels, (y - dy) * srcWidth + area.left - dx, dst, y * dstWidth + area.left, width);
                }
            } else {
                for (int y = area.top; y < area.bottom; y++) {
                    int s = (y - dy) * srcWidth + area.left - dx;
                    int d = y * dstWidth + area.left;
                    for (int i = 0; i < width; i++) dst[d + i] = blend(dst[d + i], srcPixels[s + i], alpha);
                }
            }
            return;
        }
        Matrix inverse = new Matrix();
        if (!m.invert(inverse)) return;
        float[] iv = inverse.v;
        // Whole turns and flips sample exactly; scales blend the four nearest pixels.
        boolean exact = isUnit(v[0]) && isUnit(v[1]) && isUnit(v[3]) && isUnit(v[4]);
        boolean smooth = !exact;
        for (int y = area.top; y < area.bottom; y++) {
            float cy = y + 0.5f;
            int row = y * dstWidth;
            for (int x = area.left; x < area.right; x++) {
                float cx = x + 0.5f;
                float sx = iv[0] * cx + iv[1] * cy + iv[2];
                float sy = iv[3] * cx + iv[4] * cy + iv[5];
                int color;
                if (smooth) {
                    color = sampleBilinear(source, from, sx - 0.5f, sy - 0.5f);
                    if (color == 0 && !inside(from, sx, sy)) continue;
                } else {
                    int ix = (int) Math.floor(sx);
                    int iy = (int) Math.floor(sy);
                    if (ix < from.left || iy < from.top || ix >= from.right || iy >= from.bottom) continue;
                    color = srcPixels[iy * srcWidth + ix];
                }
                dst[row + x] = blend(dst[row + x], color, alpha);
            }
        }
    }

    private static boolean isUnit(float value) {
        return value == 0 || value == 1 || value == -1;
    }

    private static boolean inside(Rect r, float x, float y) {
        return x >= r.left && y >= r.top && x < r.right && y < r.bottom;
    }

    private static int sampleBilinear(Bitmap source, Rect from, float x, float y) {
        if (x < from.left - 0.5f || y < from.top - 0.5f || x > from.right - 0.5f || y > from.bottom - 0.5f) return 0;
        int x0 = (int) Math.floor(x);
        int y0 = (int) Math.floor(y);
        float fx = x - x0;
        float fy = y - y0;
        int x1 = Math.min(x0 + 1, from.right - 1);
        int y1 = Math.min(y0 + 1, from.bottom - 1);
        x0 = Math.max(x0, from.left);
        y0 = Math.max(y0, from.top);
        int[] p = source.pixels;
        int w = source.width;
        int c00 = p[y0 * w + x0];
        int c10 = p[y0 * w + x1];
        int c01 = p[y1 * w + x0];
        int c11 = p[y1 * w + x1];
        float w00 = (1 - fx) * (1 - fy);
        float w10 = fx * (1 - fy);
        float w01 = (1 - fx) * fy;
        float w11 = fx * fy;
        float a00 = (c00 >>> 24) * w00;
        float a10 = (c10 >>> 24) * w10;
        float a01 = (c01 >>> 24) * w01;
        float a11 = (c11 >>> 24) * w11;
        float a = a00 + a10 + a01 + a11;
        if (a <= 0) return 0;
        int r = Math.round((((c00 >> 16) & 0xFF) * a00 + ((c10 >> 16) & 0xFF) * a10 + ((c01 >> 16) & 0xFF) * a01 + ((c11 >> 16) & 0xFF) * a11) / a);
        int g = Math.round((((c00 >> 8) & 0xFF) * a00 + ((c10 >> 8) & 0xFF) * a10 + ((c01 >> 8) & 0xFF) * a01 + ((c11 >> 8) & 0xFF) * a11) / a);
        int b = Math.round(((c00 & 0xFF) * a00 + (c10 & 0xFF) * a10 + (c01 & 0xFF) * a01 + (c11 & 0xFF) * a11) / a);
        int alpha = Math.min(255, Math.round(a));
        return (alpha << 24) | (Math.min(r, 255) << 16) | (Math.min(g, 255) << 8) | Math.min(b, 255);
    }

    /** Source over destination, both unpremultiplied ARGB; [alpha] scales the source. */
    static int blend(int dst, int src, int alpha) {
        int sa = src >>> 24;
        if (alpha != 255) sa = sa * alpha / 255;
        if (sa == 255) return src;
        if (sa == 0) return dst;
        int da = dst >>> 24;
        int keep = da * (255 - sa) / 255;
        int outA = sa + keep;
        if (outA == 0) return 0;
        int r = (((src >> 16) & 0xFF) * sa + ((dst >> 16) & 0xFF) * keep) / outA;
        int g = (((src >> 8) & 0xFF) * sa + ((dst >> 8) & 0xFF) * keep) / outA;
        int b = ((src & 0xFF) * sa + (dst & 0xFF) * keep) / outA;
        return (outA << 24) | (r << 16) | (g << 8) | b;
    }

    // ---- colors and shapes ----

    public void drawColor(@ColorInt int color) {
        if (bitmap == null || clip.isEmpty()) return;
        fill(clip, color, false);
    }

    public void drawColor(@ColorLong long color) {
        drawColor(Color.toArgb(color));
    }

    public void drawARGB(int a, int r, int g, int b) {
        drawColor((a << 24) | (r << 16) | (g << 8) | b);
    }

    public void drawRGB(int r, int g, int b) {
        drawColor(0xFF000000 | (r << 16) | (g << 8) | b);
    }

    public void drawPaint(@NonNull Paint paint) {
        drawColor(paint.getColor());
    }

    private void fill(Rect area, int color, boolean replace) {
        int[] dst = bitmap.pixels;
        int width = bitmap.width;
        boolean solid = replace || (color >>> 24) == 255;
        for (int y = area.top; y < area.bottom; y++) {
            int row = y * width;
            if (solid) {
                java.util.Arrays.fill(dst, row + area.left, row + area.right, color);
            } else {
                for (int x = area.left; x < area.right; x++) dst[row + x] = blend(dst[row + x], color, 255);
            }
        }
        if (solid && area.left == 0 && area.top == 0 && area.right == bitmap.width && area.bottom == bitmap.height) {
            bitmap.opaque = (color >>> 24) == 255;
        }
    }

    private boolean fills(Paint paint) {
        return paint == null || paint.getStyle() != Paint.Style.STROKE;
    }

    public void drawRect(float left, float top, float right, float bottom, @NonNull Paint paint) {
        if (bitmap == null || !fills(paint)) return;
        Rect area = deviceBounds(left, top, right, bottom);
        if (!area.intersect(clip)) return;
        fill(area, paint.getColor(), false);
    }

    public void drawRect(@NonNull RectF rect, @NonNull Paint paint) {
        drawRect(rect.left, rect.top, rect.right, rect.bottom, paint);
    }

    public void drawRect(@NonNull Rect rect, @NonNull Paint paint) {
        drawRect(rect.left, rect.top, rect.right, rect.bottom, paint);
    }

    public void drawRoundRect(@NonNull RectF rect, float rx, float ry, @NonNull Paint paint) {
        drawRect(rect, paint);
    }

    public void drawRoundRect(float left, float top, float right, float bottom, float rx, float ry, @NonNull Paint paint) {
        drawRect(left, top, right, bottom, paint);
    }

    public void drawOval(float left, float top, float right, float bottom, @NonNull Paint paint) {
        if (bitmap == null || !fills(paint)) return;
        Rect area = deviceBounds(left, top, right, bottom);
        float cx = (area.left + area.right) / 2f;
        float cy = (area.top + area.bottom) / 2f;
        float rx = area.width() / 2f;
        float ry = area.height() / 2f;
        if (rx <= 0 || ry <= 0 || !area.intersect(clip)) return;
        int color = paint.getColor();
        int[] dst = bitmap.pixels;
        for (int y = area.top; y < area.bottom; y++) {
            float ny = (y + 0.5f - cy) / ry;
            for (int x = area.left; x < area.right; x++) {
                float nx = (x + 0.5f - cx) / rx;
                if (nx * nx + ny * ny <= 1) dst[y * bitmap.width + x] = blend(dst[y * bitmap.width + x], color, 255);
            }
        }
    }

    public void drawOval(@NonNull RectF oval, @NonNull Paint paint) {
        drawOval(oval.left, oval.top, oval.right, oval.bottom, paint);
    }

    public void drawCircle(float cx, float cy, float radius, @NonNull Paint paint) {
        drawOval(cx - radius, cy - radius, cx + radius, cy + radius, paint);
    }

    public void drawPoint(float x, float y, @NonNull Paint paint) {
        float half = Math.max(paint.getStrokeWidth(), 1) / 2;
        if (bitmap == null) return;
        Rect area = deviceBounds(x - half, y - half, x + half, y + half);
        if (area.isEmpty()) area.set(area.left, area.top, area.left + 1, area.top + 1);
        if (!area.intersect(clip)) return;
        fill(area, paint.getColor(), false);
    }

    public void drawLine(float startX, float startY, float stopX, float stopY, @NonNull Paint paint) {
        if (bitmap == null) return;
        float length = (float) Math.hypot(stopX - startX, stopY - startY);
        int steps = Math.max(1, (int) Math.ceil(length));
        for (int i = 0; i <= steps; i++) {
            float t = i / (float) steps;
            drawPoint(startX + (stopX - startX) * t, startY + (stopY - startY) * t, paint);
        }
    }

    // ---- text: not drawn (iOS's Java runtime has no fonts) ----

    public void drawText(@NonNull char[] text, int index, int count, float x, float y, @NonNull Paint paint) {}

    public void drawText(@NonNull String text, float x, float y, @NonNull Paint paint) {}

    public void drawText(@NonNull String text, int start, int end, float x, float y, @NonNull Paint paint) {}

    public void drawText(@NonNull CharSequence text, int start, int end, float x, float y, @NonNull Paint paint) {}
}
