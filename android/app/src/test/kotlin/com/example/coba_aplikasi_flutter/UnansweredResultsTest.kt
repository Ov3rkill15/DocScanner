package com.example.coba_aplikasi_flutter

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class UnansweredResultsTest {
    @get:Rule
    val folder = TemporaryFolder()

    private fun file(name: String, text: String) =
        File(folder.root, name).apply { writeText(text) }

    @Test
    fun `a pending save survives as strings`() {
        val save = PendingSave.of(file("a.pdf", "one").path)
        val restored = PendingSave.fromStrings(save.toStrings())
        assertEquals(save, restored)
        assertTrue(restored!!.isUnchanged())
        assertNull(PendingSave.fromStrings(null))
        assertNull(PendingSave.fromStrings(arrayOf("a.pdf")))
        assertNull(PendingSave.fromStrings(arrayOf("a.pdf", "x", "1")))
    }

    @Test
    fun `a file that was replaced or removed is not saved`() {
        val pdf = file("a.pdf", "one")
        val save = PendingSave.of(pdf.path)

        pdf.writeText("longer")
        assertFalse(save.isUnchanged())

        pdf.writeText("two")
        pdf.setLastModified(save.modified + 2000)
        assertFalse(save.isUnchanged())

        pdf.delete()
        assertFalse(save.isUnchanged())
    }

    @Test
    fun `pages keep their order and never replace a photo`() {
        val session = File(folder.root, "scan_session").apply { mkdirs() }
        val existing = File(session, "scan_page_7000000.jpg").apply { writeText("camera") }

        val paths = RecoveredScan.moveToSession(
            listOf(file("z.jpg", "first"), file("lost.jpg", "").apply { delete() }, file("a.jpg", "last")),
            folder.root,
            nowMillis = 7
        )

        assertEquals("camera", existing.readText())
        assertEquals(paths.sorted(), paths)
        assertEquals(listOf("first", "last"), paths.map { File(it).readText() })
        assertTrue(paths.all { File(it).parentFile == session })
        assertTrue(paths.all { Regex("scan_page_\\d+\\.jpg").matches(File(it).name) })
    }
}
