package dev.pocketspan

import android.content.ContentProvider
import android.content.ContentValues
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.system.Os
import android.system.OsConstants
import dev.pocketspan.core.Clip
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.util.concurrent.atomic.AtomicLong

/** Keeps the last received image in memory and gives it to the app the user pastes into. Nothing reaches the disk. */
class ClipImageProvider : ContentProvider() {
    private fun find(uri: Uri): Clip.Image? = current?.takeIf { it.first == uri }?.second

    override fun onCreate() = true
    override fun getType(uri: Uri) = find(uri)?.mime

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val image = find(uri) ?: throw FileNotFoundException()
        if (mode != "r") throw SecurityException()
        // A file that exists only in memory. Every reader gets its own, so they do not share a position.
        val fd = Os.memfd_create("clip", 0)
        try {
            FileOutputStream(fd).write(image.data)
            Os.lseek(fd, 0, OsConstants.SEEK_SET)
            return ParcelFileDescriptor.dup(fd)
        } finally {
            Os.close(fd)
        }
    }

    override fun query(uri: Uri, projection: Array<String>?, s: String?, a: Array<String>?, o: String?): MatrixCursor {
        val columns = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val image = find(uri) ?: return MatrixCursor(columns)
        return MatrixCursor(columns).apply {
            addRow(columns.map {
                when (it) {
                    OpenableColumns.DISPLAY_NAME -> uri.lastPathSegment
                    OpenableColumns.SIZE -> image.data.size
                    else -> null
                }
            })
        }
    }

    override fun insert(uri: Uri, v: ContentValues?) = null
    override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<String>?) = 0
    override fun delete(uri: Uri, s: String?, a: Array<String>?) = 0

    companion object {
        @Volatile private var current: Pair<Uri, Clip.Image>? = null
        private val number = AtomicLong(System.currentTimeMillis())

        fun put(image: Clip.Image): Uri {
            val uri = Uri.parse("content://dev.pocketspan.clip/${number.incrementAndGet()}.${image.mime.substringAfter('/')}")
            current = uri to image
            return uri
        }
    }
}
