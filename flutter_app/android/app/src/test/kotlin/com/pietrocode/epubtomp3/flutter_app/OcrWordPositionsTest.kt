package com.pietrocode.epubtomp3.flutter_app

import org.junit.Assert.assertEquals
import org.junit.Test

class OcrWordPositionsTest {
    @Test
    fun placesEachWordByUtf16OffsetWithBoxFromTheBottomLeft() {
        val text = "Olá mundo\nfim"
        val json = OcrWordPositions.json(
            text,
            listOf(
                OcrElement("Olá", 100, 200, 300, 300),
                OcrElement("mundo", 400, 200, 800, 300),
                OcrElement("fim", 100, 500, 300, 600),
            ),
            1000,
            1000,
        )
        assertEquals(
            "[{\"start\":0,\"length\":3,\"x\":0.1,\"y\":0.7,\"width\":0.2,\"height\":0.1}," +
                "{\"start\":4,\"length\":5,\"x\":0.4,\"y\":0.7,\"width\":0.4,\"height\":0.1}," +
                "{\"start\":10,\"length\":3,\"x\":0.1,\"y\":0.4,\"width\":0.2,\"height\":0.1}]",
            json,
        )
    }

    @Test
    fun skipsAnElementMissingFromTheText() {
        assertEquals("[]", OcrWordPositions.json("abc", listOf(OcrElement("zzz", 0, 0, 10, 10)), 100, 100))
    }
}
