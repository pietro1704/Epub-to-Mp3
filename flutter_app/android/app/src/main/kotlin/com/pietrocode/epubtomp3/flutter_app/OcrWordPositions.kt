package com.pietrocode.epubtomp3.flutter_app

import java.util.Locale

/** One recognised word and its pixel box (top-left origin). */
internal data class OcrElement(val text: String, val left: Int, val top: Int, val right: Int, val bottom: Int)

/** Places recognised words in the stored page text, with boxes as fractions of the page. */
internal object OcrWordPositions {
    fun json(text: String, elements: List<OcrElement>, width: Int, height: Int): String {
        if (width <= 0 || height <= 0) return "[]"
        val out = StringBuilder("[")
        var cursor = 0
        for (element in elements) {
            if (element.text.isEmpty()) continue
            val start = text.indexOf(element.text, cursor)
            if (start < 0) continue
            cursor = start + element.text.length
            if (out.length > 1) out.append(',')
            out.append("{\"start\":").append(start)
                .append(",\"length\":").append(element.text.length)
                .append(",\"x\":").append(num(element.left.toFloat() / width))
                .append(",\"y\":").append(num(1f - element.bottom.toFloat() / height))
                .append(",\"width\":").append(num((element.right - element.left).toFloat() / width))
                .append(",\"height\":").append(num((element.bottom - element.top).toFloat() / height))
                .append('}')
        }
        return out.append(']').toString()
    }

    private fun num(value: Float): String {
        val s = String.format(Locale.ROOT, "%.4f", value).trimEnd('0').trimEnd('.')
        return if (s.isEmpty() || s == "-0") "0" else s
    }
}
