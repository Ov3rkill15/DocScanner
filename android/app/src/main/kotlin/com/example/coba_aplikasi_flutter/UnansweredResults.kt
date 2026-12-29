package com.example.coba_aplikasi_flutter

import java.io.File

/**
 * What the "save as" dialog is open for. It is kept in the state of the activity, so that the file
 * is still saved when Android closes the app behind the dialog.
 */
data class PendingSave(val sourcePath: String, val length: Long, val modified: Long) {
    /** False when the file is gone, or was written again after the person chose to save it. */
    fun isUnchanged(): Boolean {
        val file = File(sourcePath)
        return file.isFile && file.length() == length && file.lastModified() == modified
    }

    fun toStrings(): Array<String> = arrayOf(sourcePath, length.toString(), modified.toString())

    companion object {
        fun of(sourcePath: String): PendingSave =
            File(sourcePath).let { PendingSave(sourcePath, it.length(), it.lastModified()) }

        fun fromStrings(saved: Array<String>?): PendingSave? {
            if (saved?.size != 3) return null
            val length = saved[1].toLongOrNull() ?: return null
            val modified = saved[2].toLongOrNull() ?: return null
            return PendingSave(saved[0], length, modified)
        }
    }
}

/** Pages of a scan whose caller is gone, because Android closed the app behind the scanner. */
object RecoveredScan {
    /**
     * Moves [copies] to where `ScanSession` in Dart looks for photos that are not saved yet, and
     * returns their new paths in the same order. The names are like those of the in-app camera: the
     * time in nanoseconds, so that sorting them gives the order of the pages.
     *
     * The copies must be complete and on the same storage. A photo then appears in one step, and
     * a half-written one is never offered.
     */
    fun moveToSession(copies: List<File>, filesDir: File, nowMillis: Long): List<String> {
        val session = File(filesDir, "scan_session").apply { mkdirs() }
        var stamp = nowMillis * 1_000_000
        return copies.mapNotNull { copy ->
            var target = File(session, "scan_page_$stamp.jpg")
            while (target.exists()) target = File(session, "scan_page_${++stamp}.jpg")
            stamp++
            target.absolutePath.takeIf { copy.renameTo(target) }
        }
    }
}
