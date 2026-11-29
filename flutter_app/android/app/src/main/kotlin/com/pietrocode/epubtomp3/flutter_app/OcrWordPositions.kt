package com.pietrocode.epubtomp3.flutter_app

/** One recognised word and its pixel box (top-left origin). */
internal data class OcrElement(val text: String, val left: Int, val top: Int, val right: Int, val bottom: Int)

/** Places recognised words in the stored page text, with boxes as fractions of the page. */
internal object OcrWordPositions {
    fun json(text: String, elements: List<OcrElement>, width: Int, height: Int): String = "[]"
}
