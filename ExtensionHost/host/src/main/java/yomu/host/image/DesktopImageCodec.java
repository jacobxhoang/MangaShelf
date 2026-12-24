package yomu.host.image;

import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.util.Iterator;
import javax.imageio.IIOImage;
import javax.imageio.ImageIO;
import javax.imageio.ImageReadParam;
import javax.imageio.ImageReader;
import javax.imageio.ImageWriteParam;
import javax.imageio.ImageWriter;
import javax.imageio.stream.ImageInputStream;
import javax.imageio.stream.ImageOutputStream;

/**
 * Image decoding and encoding with javax.imageio, for the host on a desktop JVM. On iOS the app's
 * ImageIO does this instead (see android.graphics.ImageCodec); this class is never loaded there.
 */
public final class DesktopImageCodec {
    private DesktopImageCodec() {}

    /** [width, height, opaque, pixels…] as in NativeServices.imageDecode, or null. */
    public static int[] decode(byte[] data, int sampleSize, boolean boundsOnly) {
        try (ImageInputStream input = ImageIO.createImageInputStream(new ByteArrayInputStream(data))) {
            if (input == null) return null;
            Iterator<ImageReader> readers = ImageIO.getImageReaders(input);
            if (!readers.hasNext()) return null;
            ImageReader reader = readers.next();
            try {
                reader.setInput(input, true, true);
                int width = reader.getWidth(0);
                int height = reader.getHeight(0);
                if (boundsOnly) {
                    return new int[] {(width + sampleSize - 1) / sampleSize, (height + sampleSize - 1) / sampleSize, 0};
                }
                ImageReadParam param = reader.getDefaultReadParam();
                if (sampleSize > 1) param.setSourceSubsampling(sampleSize, sampleSize, 0, 0);
                BufferedImage image = reader.read(0, param);
                int w = image.getWidth();
                int h = image.getHeight();
                int[] result = new int[3 + w * h];
                result[0] = w;
                result[1] = h;
                image.getRGB(0, 0, w, h, result, 3, w);
                boolean opaque = true;
                for (int i = 3; i < result.length; i++) {
                    if ((result[i] >>> 24) != 255) {
                        opaque = false;
                        break;
                    }
                }
                result[2] = opaque ? 1 : 0;
                return result;
            } finally {
                reader.dispose();
            }
        } catch (IOException | RuntimeException e) {
            return null;
        }
    }

    /** JPEG (0) or PNG (1) bytes, or null. */
    public static byte[] encode(int[] pixels, int width, int height, int format, int quality) {
        boolean jpeg = format == 0;
        BufferedImage image = new BufferedImage(width, height, jpeg ? BufferedImage.TYPE_INT_RGB : BufferedImage.TYPE_INT_ARGB);
        image.setRGB(0, 0, width, height, pixels, 0, width);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try {
            if (jpeg) {
                ImageWriter writer = ImageIO.getImageWritersByFormatName("jpeg").next();
                try (ImageOutputStream output = ImageIO.createImageOutputStream(out)) {
                    writer.setOutput(output);
                    ImageWriteParam param = writer.getDefaultWriteParam();
                    param.setCompressionMode(ImageWriteParam.MODE_EXPLICIT);
                    param.setCompressionQuality(Math.max(0, Math.min(100, quality)) / 100f);
                    writer.write(null, new IIOImage(image, null, null), param);
                } finally {
                    writer.dispose();
                }
            } else if (!ImageIO.write(image, "png", out)) {
                return null;
            }
            return out.toByteArray();
        } catch (IOException | RuntimeException e) {
            return null;
        }
    }
}
