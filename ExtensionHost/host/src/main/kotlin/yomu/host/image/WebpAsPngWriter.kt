package yomu.host.image

import java.util.Locale
import javax.imageio.IIOImage
import javax.imageio.ImageIO
import javax.imageio.ImageTypeSpecifier
import javax.imageio.ImageWriteParam
import javax.imageio.ImageWriter
import javax.imageio.metadata.IIOMetadata
import javax.imageio.spi.ImageWriterSpi
import javax.imageio.stream.ImageOutputStream

/**
 * Answers ImageIO's requests for a WebP writer, which the iOS runtime doesn't have, with PNG.
 * Extensions that reassemble scrambled pages save them with Android's `Bitmap.compress(WEBP)`;
 * PNG keeps every pixel, and the app recognises the format from the bytes. Registered in
 * META-INF/services, so it's only used when no real WebP writer is present first.
 */
class WebpAsPngWriterSpi : ImageWriterSpi(
    "Yomu",
    "1.0",
    arrayOf("webp", "WEBP"),
    arrayOf("webp"),
    arrayOf("image/webp"),
    WebpAsPngWriter::class.java.name,
    arrayOf(ImageOutputStream::class.java),
    null,
    false, null, null, null, null,
    false, null, null, null, null,
) {
    override fun canEncodeImage(type: ImageTypeSpecifier): Boolean = true

    override fun createWriterInstance(extension: Any?): ImageWriter = WebpAsPngWriter(this)

    override fun getDescription(locale: Locale?): String = "PNG in place of WebP"
}

class WebpAsPngWriter(spi: ImageWriterSpi) : ImageWriter(spi) {
    override fun getDefaultStreamMetadata(param: ImageWriteParam?): IIOMetadata? = null

    override fun getDefaultImageMetadata(type: ImageTypeSpecifier?, param: ImageWriteParam?): IIOMetadata? = null

    override fun convertStreamMetadata(data: IIOMetadata?, param: ImageWriteParam?): IIOMetadata? = null

    override fun convertImageMetadata(data: IIOMetadata?, type: ImageTypeSpecifier?, param: ImageWriteParam?): IIOMetadata? = null

    override fun write(streamMetadata: IIOMetadata?, image: IIOImage, param: ImageWriteParam?) {
        val png = ImageIO.getImageWritersByFormatName("png").next()
        try {
            png.output = output
            png.write(null, IIOImage(image.renderedImage, null, null), null)
        } finally {
            png.dispose()
        }
    }
}
