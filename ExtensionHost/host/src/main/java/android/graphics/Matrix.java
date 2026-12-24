package android.graphics;

import java.util.Arrays;

/**
 * Android's Matrix for the affine transforms extensions use (scales, turns, moves, skews). The
 * Android library on the host's classpath only has a stub that throws. Perspective values are
 * kept but not applied.
 */
public class Matrix {
    public static final int MSCALE_X = 0;
    public static final int MSKEW_X = 1;
    public static final int MTRANS_X = 2;
    public static final int MSKEW_Y = 3;
    public static final int MSCALE_Y = 4;
    public static final int MTRANS_Y = 5;
    public static final int MPERSP_0 = 6;
    public static final int MPERSP_1 = 7;
    public static final int MPERSP_2 = 8;

    public static final Matrix IDENTITY_MATRIX = new Matrix();

    public enum ScaleToFit {
        FILL,
        START,
        CENTER,
        END
    }

    /** Row by row, as in {@link #getValues}. */
    final float[] v = new float[9];

    public Matrix() {
        reset();
    }

    public Matrix(Matrix src) {
        set(src);
    }

    public boolean isIdentity() {
        return v[0] == 1 && v[1] == 0 && v[2] == 0 && v[3] == 0 && v[4] == 1 && v[5] == 0
                && v[6] == 0 && v[7] == 0 && v[8] == 1;
    }

    public boolean isAffine() {
        return v[6] == 0 && v[7] == 0 && v[8] == 1;
    }

    public boolean rectStaysRect() {
        return (v[1] == 0 && v[3] == 0) || (v[0] == 0 && v[4] == 0);
    }

    public void set(Matrix src) {
        if (src == null) reset();
        else System.arraycopy(src.v, 0, v, 0, 9);
    }

    public void reset() {
        Arrays.fill(v, 0);
        v[0] = v[4] = v[8] = 1;
    }

    public void getValues(float[] values) {
        System.arraycopy(v, 0, values, 0, 9);
    }

    public void setValues(float[] values) {
        System.arraycopy(values, 0, v, 0, 9);
    }

    // ---- set ----

    private void setAffine(float sx, float kx, float tx, float ky, float sy, float ty) {
        v[0] = sx; v[1] = kx; v[2] = tx;
        v[3] = ky; v[4] = sy; v[5] = ty;
        v[6] = 0; v[7] = 0; v[8] = 1;
    }

    public void setTranslate(float dx, float dy) {
        setAffine(1, 0, dx, 0, 1, dy);
    }

    public void setScale(float sx, float sy) {
        setAffine(sx, 0, 0, 0, sy, 0);
    }

    public void setScale(float sx, float sy, float px, float py) {
        setAffine(sx, 0, px - sx * px, 0, sy, py - sy * py);
    }

    public void setRotate(float degrees) {
        setRotate(degrees, 0, 0);
    }

    public void setRotate(float degrees, float px, float py) {
        double radians = Math.toRadians(degrees);
        setSinCos((float) Math.sin(radians), (float) Math.cos(radians), px, py);
    }

    public void setSinCos(float sinValue, float cosValue) {
        setSinCos(sinValue, cosValue, 0, 0);
    }

    public void setSinCos(float sinValue, float cosValue, float px, float py) {
        // Snaps the tiny errors of 90° turns, so turned pictures land on whole pixels.
        if (Math.abs(sinValue) < 1e-6f) sinValue = 0;
        if (Math.abs(cosValue) < 1e-6f) cosValue = 0;
        float oneMinusCos = 1 - cosValue;
        setAffine(cosValue, -sinValue, sinValue * py + oneMinusCos * px,
                sinValue, cosValue, -sinValue * px + oneMinusCos * py);
    }

    public void setSkew(float kx, float ky) {
        setAffine(1, kx, 0, ky, 1, 0);
    }

    public void setSkew(float kx, float ky, float px, float py) {
        setAffine(1, kx, -kx * py, ky, 1, -ky * px);
    }

    public boolean setConcat(Matrix a, Matrix b) {
        float[] r = multiply(a.v, b.v);
        System.arraycopy(r, 0, v, 0, 9);
        return true;
    }

    // ---- pre: applied before this matrix ----

    private boolean pre(Matrix other) {
        System.arraycopy(multiply(v, other.v), 0, v, 0, 9);
        return true;
    }

    private boolean post(Matrix other) {
        System.arraycopy(multiply(other.v, v), 0, v, 0, 9);
        return true;
    }

    private static Matrix of(float sx, float kx, float tx, float ky, float sy, float ty) {
        Matrix m = new Matrix();
        m.setAffine(sx, kx, tx, ky, sy, ty);
        return m;
    }

    private static Matrix rotation(float degrees, float px, float py) {
        Matrix m = new Matrix();
        m.setRotate(degrees, px, py);
        return m;
    }

    private static Matrix skew(float kx, float ky, float px, float py) {
        Matrix m = new Matrix();
        m.setSkew(kx, ky, px, py);
        return m;
    }

    private static Matrix scaling(float sx, float sy, float px, float py) {
        Matrix m = new Matrix();
        m.setScale(sx, sy, px, py);
        return m;
    }

    public boolean preTranslate(float dx, float dy) { return pre(of(1, 0, dx, 0, 1, dy)); }
    public boolean preScale(float sx, float sy) { return pre(of(sx, 0, 0, 0, sy, 0)); }
    public boolean preScale(float sx, float sy, float px, float py) { return pre(scaling(sx, sy, px, py)); }
    public boolean preRotate(float degrees) { return pre(rotation(degrees, 0, 0)); }
    public boolean preRotate(float degrees, float px, float py) { return pre(rotation(degrees, px, py)); }
    public boolean preSkew(float kx, float ky) { return pre(of(1, kx, 0, ky, 1, 0)); }
    public boolean preSkew(float kx, float ky, float px, float py) { return pre(skew(kx, ky, px, py)); }
    public boolean preConcat(Matrix other) { return pre(other); }

    public boolean postTranslate(float dx, float dy) { return post(of(1, 0, dx, 0, 1, dy)); }
    public boolean postScale(float sx, float sy) { return post(of(sx, 0, 0, 0, sy, 0)); }
    public boolean postScale(float sx, float sy, float px, float py) { return post(scaling(sx, sy, px, py)); }
    public boolean postRotate(float degrees) { return post(rotation(degrees, 0, 0)); }
    public boolean postRotate(float degrees, float px, float py) { return post(rotation(degrees, px, py)); }
    public boolean postSkew(float kx, float ky) { return post(of(1, kx, 0, ky, 1, 0)); }
    public boolean postSkew(float kx, float ky, float px, float py) { return post(skew(kx, ky, px, py)); }
    public boolean postConcat(Matrix other) { return post(other); }

    private static float[] multiply(float[] a, float[] b) {
        float[] r = new float[9];
        for (int row = 0; row < 3; row++) {
            for (int col = 0; col < 3; col++) {
                r[row * 3 + col] = a[row * 3] * b[col] + a[row * 3 + 1] * b[3 + col] + a[row * 3 + 2] * b[6 + col];
            }
        }
        return r;
    }

    // ---- inverse and mapping ----

    public boolean invert(Matrix inverse) {
        float det = v[0] * v[4] - v[1] * v[3];
        if (det == 0 || Float.isNaN(det)) return false;
        float sx = v[4] / det;
        float kx = -v[1] / det;
        float ky = -v[3] / det;
        float sy = v[0] / det;
        float tx = -(sx * v[2] + kx * v[5]);
        float ty = -(ky * v[2] + sy * v[5]);
        if (inverse != null) inverse.setAffine(sx, kx, tx, ky, sy, ty);
        return true;
    }

    float mapX(float x, float y) {
        return v[0] * x + v[1] * y + v[2];
    }

    float mapY(float x, float y) {
        return v[3] * x + v[4] * y + v[5];
    }

    public void mapPoints(float[] dst, int dstIndex, float[] src, int srcIndex, int pointCount) {
        float[] copy = Arrays.copyOfRange(src, srcIndex, srcIndex + pointCount * 2);
        for (int i = 0; i < pointCount; i++) {
            float x = copy[i * 2];
            float y = copy[i * 2 + 1];
            dst[dstIndex + i * 2] = mapX(x, y);
            dst[dstIndex + i * 2 + 1] = mapY(x, y);
        }
    }

    public void mapPoints(float[] dst, float[] src) {
        mapPoints(dst, 0, src, 0, src.length / 2);
    }

    public void mapPoints(float[] pts) {
        mapPoints(pts, 0, pts, 0, pts.length / 2);
    }

    public void mapVectors(float[] dst, int dstIndex, float[] src, int srcIndex, int vectorCount) {
        float[] copy = Arrays.copyOfRange(src, srcIndex, srcIndex + vectorCount * 2);
        for (int i = 0; i < vectorCount; i++) {
            float x = copy[i * 2];
            float y = copy[i * 2 + 1];
            dst[dstIndex + i * 2] = v[0] * x + v[1] * y;
            dst[dstIndex + i * 2 + 1] = v[3] * x + v[4] * y;
        }
    }

    public void mapVectors(float[] dst, float[] src) {
        mapVectors(dst, 0, src, 0, src.length / 2);
    }

    public void mapVectors(float[] vecs) {
        mapVectors(vecs, 0, vecs, 0, vecs.length / 2);
    }

    public boolean mapRect(RectF dst, RectF src) {
        float[] corners = {src.left, src.top, src.right, src.top, src.right, src.bottom, src.left, src.bottom};
        mapPoints(corners);
        float minX = Math.min(Math.min(corners[0], corners[2]), Math.min(corners[4], corners[6]));
        float maxX = Math.max(Math.max(corners[0], corners[2]), Math.max(corners[4], corners[6]));
        float minY = Math.min(Math.min(corners[1], corners[3]), Math.min(corners[5], corners[7]));
        float maxY = Math.max(Math.max(corners[1], corners[3]), Math.max(corners[5], corners[7]));
        dst.set(minX, minY, maxX, maxY);
        return rectStaysRect();
    }

    public boolean mapRect(RectF rect) {
        return mapRect(rect, rect);
    }

    public float mapRadius(float radius) {
        float[] vectors = {radius, 0, 0, radius};
        mapVectors(vectors);
        double d0 = Math.hypot(vectors[0], vectors[1]);
        double d1 = Math.hypot(vectors[2], vectors[3]);
        return (float) Math.sqrt(d0 * d1);
    }

    public boolean setRectToRect(RectF src, RectF dst, ScaleToFit stf) {
        if (src.isEmpty()) {
            reset();
            return false;
        }
        float sx = dst.width() / src.width();
        float sy = dst.height() / src.height();
        float tx;
        float ty;
        if (stf == ScaleToFit.FILL) {
            tx = dst.left - src.left * sx;
            ty = dst.top - src.top * sy;
        } else {
            float s = Math.min(sx, sy);
            sx = sy = s;
            float diffX = dst.width() - src.width() * s;
            float diffY = dst.height() - src.height() * s;
            if (stf == ScaleToFit.CENTER) {
                diffX /= 2;
                diffY /= 2;
            } else if (stf == ScaleToFit.START) {
                diffX = diffY = 0;
            }
            tx = dst.left - src.left * s + diffX;
            ty = dst.top - src.top * s + diffY;
        }
        setAffine(sx, 0, tx, 0, sy, ty);
        return true;
    }

    @Override
    public boolean equals(Object obj) {
        return obj instanceof Matrix && Arrays.equals(((Matrix) obj).v, v);
    }

    @Override
    public int hashCode() {
        return Arrays.hashCode(v);
    }

    @Override
    public String toString() {
        return "Matrix{" + toShortString() + "}";
    }

    public String toShortString() {
        return "[" + v[0] + ", " + v[1] + ", " + v[2] + "][" + v[3] + ", " + v[4] + ", " + v[5] + "]["
                + v[6] + ", " + v[7] + ", " + v[8] + "]";
    }
}
