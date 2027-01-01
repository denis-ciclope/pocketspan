package dev.pocketspan

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Bundle
import android.util.Log
import android.widget.Toast
import dev.pocketspan.core.Clip
import dev.pocketspan.core.ClipboardModule
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import kotlin.concurrent.thread

/** "Share → PocketSpan" in any app: puts the picture on the Mac's clipboard. Has no window of its own. */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uri = intent.takeIf { it.action == Intent.ACTION_SEND }?.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        // Only what the other app itself can hand out, never this app's own files.
        if (uri == null || uri.scheme != ContentResolver.SCHEME_CONTENT || uri.authority == "$packageName.clip") return fail()
        // The right to read the picture ends with this activity, so it stays until everything is read.
        thread(name = "pocketspan-share") {
            val image = try { read(uri) } catch (e: Exception) {
                Log.w("PocketSpan", "shared picture: ${e.javaClass.simpleName}"); null
            } catch (_: OutOfMemoryError) { null }
            runOnUiThread {
                if (image == null) fail()
                else { LinkService.share(applicationContext, image); finish() }
            }
        }
    }

    private fun fail() {
        Toast.makeText(applicationContext, R.string.share_unreadable, Toast.LENGTH_LONG).show()
        finish()
    }

    /** Formats that the protocol does not have (HEIC, AVIF…) become JPEG. */
    private fun read(uri: Uri): Clip.Image? {
        val data = contentResolver.openInputStream(uri)?.use { it.readNBytes(MAX_SOURCE + 1) } ?: return null
        if (data.size > MAX_SOURCE) return Clip.Image("image/jpeg", data) // refused later as too large
        // The type is taken from the picture itself: apps often name it wrong or say image/*.
        val about = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, about)
        val mime = about.outMimeType ?: return null
        if (mime in ClipboardModule.IMAGE_TYPES) return Clip.Image(mime, data)
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(data))) { d, _, _ ->
            d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out)
        bitmap.recycle()
        return Clip.Image("image/jpeg", out.toByteArray())
    }

    private companion object { const val MAX_SOURCE = 64 * 1024 * 1024 }
}
