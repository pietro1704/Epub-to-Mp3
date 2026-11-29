package com.pietrocode.epubtomp3.flutter_app

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import java.io.File

/** Renders one PDF page and reads it with the on-device ML Kit recognizer (blocking). */
internal object PdfPageOcr {
    private const val TARGET_WIDTH = 1600

    fun recognize(path: String, page: Int): String = recognizeWithWords(path, page).first

    /** The page text (trimmed) and its word positions as the JSON the Rust sidecar stores. */
    fun recognizeWithWords(path: String, page: Int): Pair<String, String> {
        ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
            PdfRenderer(fd).use { renderer ->
                require(page in 1..renderer.pageCount) { "page $page is outside 1..${renderer.pageCount}" }
                renderer.openPage(page - 1).use { pdfPage ->
                    val scale = TARGET_WIDTH.toFloat() / pdfPage.width
                    val bitmap = Bitmap.createBitmap(
                        TARGET_WIDTH,
                        (pdfPage.height * scale).toInt().coerceAtLeast(1),
                        Bitmap.Config.ARGB_8888,
                    )
                    bitmap.eraseColor(Color.WHITE)
                    pdfPage.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
                    try {
                        val result = Tasks.await(recognizer.process(InputImage.fromBitmap(bitmap, 0)))
                        val text = result.text
                        val lead = text.length - text.trimStart().length
                        val elements = result.textBlocks.flatMap { it.lines }.flatMap { it.elements }
                            .mapNotNull { e -> e.boundingBox?.let { OcrElement(e.text, it.left, it.top, it.right, it.bottom) } }
                        return text.trim() to OcrWordPositions.json(text.trim(), elements, bitmap.width, bitmap.height)
                    } finally {
                        recognizer.close()
                        bitmap.recycle()
                    }
                }
            }
        }
    }
}
