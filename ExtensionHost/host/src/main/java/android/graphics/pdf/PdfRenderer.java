package android.graphics.pdf;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.Rect;
import android.os.ParcelFileDescriptor;
import java.io.IOException;
import java.nio.file.Files;
import yomu.host.NativeServices;

/**
 * Android's PdfRenderer, drawn by iOS's PDF renderer through the app's natives. Extensions that
 * serve chapters as PDF files turn each page into a picture with it. A desktop JVM has no PDF
 * renderer here, so there it says so.
 */
public final class PdfRenderer implements AutoCloseable {
    public static final int RENDER_MODE_FOR_DISPLAY = 1;
    public static final int RENDER_MODE_FOR_PRINT = 2;

    private long handle;
    private final int pageCount;
    private Page current;

    public PdfRenderer(ParcelFileDescriptor input) throws IOException {
        if (input == null) throw new NullPointerException("input cannot be null");
        if (!NativeServices.getHasImages()) throw new IOException("Reading PDF chapters needs the app's PDF renderer");
        byte[] data = Files.readAllBytes(input.getFile().toPath());
        handle = NativeServices.pdfOpen(data);
        if (handle == 0) throw new IOException("Not a PDF file, or a locked one");
        pageCount = NativeServices.pdfPageCount(handle);
    }

    public int getPageCount() {
        throwIfClosed();
        return pageCount;
    }

    public boolean shouldScaleForPrinting() {
        return true;
    }

    public Page openPage(int index) {
        throwIfClosed();
        if (current != null) throw new IllegalStateException("Current page not closed");
        if (index < 0 || index >= pageCount) throw new IllegalArgumentException("Invalid page index");
        current = new Page(index);
        return current;
    }

    @Override
    public void close() {
        throwIfClosed();
        if (current != null) current.close();
        NativeServices.pdfClose(handle);
        handle = 0;
    }

    private void throwIfClosed() {
        if (handle == 0) throw new IllegalStateException("Already closed");
    }

    public final class Page implements AutoCloseable {
        private final int index;
        private final int width;
        private final int height;
        private boolean closed;

        private Page(int index) {
            this.index = index;
            int[] size = NativeServices.pdfPageSize(handle, index);
            width = size == null ? 0 : size[0];
            height = size == null ? 0 : size[1];
        }

        public int getIndex() {
            return index;
        }

        /** In points, 1/72 of an inch. */
        public int getWidth() {
            return width;
        }

        public int getHeight() {
            return height;
        }

        public void render(Bitmap destination, Rect destClip, Matrix transform, int renderMode) {
            if (closed) throw new IllegalStateException("Already closed");
            if (destination.getConfig() != Bitmap.Config.ARGB_8888) throw new IllegalArgumentException("Unsupported pixel format");
            if (renderMode != RENDER_MODE_FOR_DISPLAY && renderMode != RENDER_MODE_FOR_PRINT) {
                throw new IllegalArgumentException("Unsupported render mode");
            }
            int targetWidth = destination.getWidth();
            int targetHeight = destination.getHeight();
            Matrix pageToPixels = new Matrix();
            if (transform != null) {
                pageToPixels.set(transform);
            } else if (width > 0 && height > 0) {
                // Android fills the clip (or the whole bitmap) with the page.
                Rect area = destClip != null ? destClip : new Rect(0, 0, targetWidth, targetHeight);
                pageToPixels.setScale(area.width() / (float) width, area.height() / (float) height);
                pageToPixels.postTranslate(area.left, area.top);
            }
            float[] values = new float[9];
            pageToPixels.getValues(values);
            int[] pixels = NativeServices.pdfRender(handle, index, targetWidth, targetHeight,
                    new float[] {values[0], values[1], values[2], values[3], values[4], values[5]});
            if (pixels == null) throw new IllegalStateException("Couldn't draw the PDF page");
            Bitmap page = Bitmap.createBitmap(pixels, targetWidth, targetHeight, Bitmap.Config.ARGB_8888);
            Canvas canvas = new Canvas(destination);
            if (destClip != null) canvas.clipRect(destClip);
            canvas.drawBitmap(page, 0f, 0f, null);
        }

        @Override
        public void close() {
            if (closed) return;
            closed = true;
            current = null;
        }
    }
}
