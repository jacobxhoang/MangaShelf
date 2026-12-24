package android.os;

import java.io.Closeable;
import java.io.File;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;

/**
 * Android's ParcelFileDescriptor for files, which extensions open to hand a downloaded PDF to
 * {@link android.graphics.pdf.PdfRenderer}. The Android library on the host's classpath only has a
 * stub that throws.
 */
public class ParcelFileDescriptor implements Closeable {
    public static final int MODE_WORLD_READABLE = 0x00000001;
    public static final int MODE_WORLD_WRITEABLE = 0x00000002;
    public static final int MODE_READ_ONLY = 0x10000000;
    public static final int MODE_WRITE_ONLY = 0x20000000;
    public static final int MODE_READ_WRITE = 0x30000000;
    public static final int MODE_CREATE = 0x08000000;
    public static final int MODE_TRUNCATE = 0x04000000;
    public static final int MODE_APPEND = 0x02000000;

    private final File file;
    private final RandomAccessFile handle;
    private boolean closed;

    private ParcelFileDescriptor(File file, RandomAccessFile handle) {
        this.file = file;
        this.handle = handle;
    }

    public static ParcelFileDescriptor open(File file, int mode) throws FileNotFoundException {
        if ((mode & MODE_READ_WRITE) == 0) throw new IllegalArgumentException("Must specify MODE_READ_ONLY, MODE_WRITE_ONLY, or MODE_READ_WRITE");
        boolean writes = (mode & MODE_WRITE_ONLY) != 0;
        if (!writes && !file.exists()) throw new FileNotFoundException(file.getPath());
        try {
            if (writes && (mode & MODE_TRUNCATE) != 0 && file.exists()) new FileOutputStream(file).close();
        } catch (IOException e) {
            throw new FileNotFoundException(e.getMessage());
        }
        RandomAccessFile handle = new RandomAccessFile(file, writes ? "rw" : "r");
        return new ParcelFileDescriptor(file, handle);
    }

    public static int parseMode(String mode) {
        switch (mode) {
            case "r": return MODE_READ_ONLY;
            case "w":
            case "wt": return MODE_WRITE_ONLY | MODE_CREATE | MODE_TRUNCATE;
            case "wa": return MODE_WRITE_ONLY | MODE_CREATE | MODE_APPEND;
            case "rw": return MODE_READ_WRITE | MODE_CREATE;
            case "rwt": return MODE_READ_WRITE | MODE_CREATE | MODE_TRUNCATE;
            default: throw new IllegalArgumentException("Bad mode: " + mode);
        }
    }

    /** The file this was opened on; the host's PdfRenderer reads it. */
    public File getFile() {
        return file;
    }

    public FileDescriptor getFileDescriptor() {
        try {
            return handle.getFD();
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
    }

    public long getStatSize() {
        return file.length();
    }

    public int getFd() {
        if (closed) throw new IllegalStateException("Already closed");
        return -1;
    }

    @Override
    public void close() throws IOException {
        if (closed) return;
        closed = true;
        handle.close();
    }

    @Override
    public String toString() {
        return "{ParcelFileDescriptor: " + file + "}";
    }

    public static class AutoCloseInputStream extends FileInputStream {
        private final ParcelFileDescriptor pfd;

        public AutoCloseInputStream(ParcelFileDescriptor pfd) throws FileNotFoundException {
            super(pfd.file);
            this.pfd = pfd;
        }

        @Override
        public void close() throws IOException {
            try {
                super.close();
            } finally {
                pfd.close();
            }
        }
    }

    public static class AutoCloseOutputStream extends FileOutputStream {
        private final ParcelFileDescriptor pfd;

        public AutoCloseOutputStream(ParcelFileDescriptor pfd) throws FileNotFoundException {
            super(pfd.file);
            this.pfd = pfd;
        }

        @Override
        public void close() throws IOException {
            try {
                super.close();
            } finally {
                pfd.close();
            }
        }
    }
}
