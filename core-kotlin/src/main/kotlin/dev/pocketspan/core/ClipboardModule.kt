package dev.pocketspan.core

import java.util.UUID

enum class SendResult { SENT, UNAVAILABLE, TOO_LONG, NO_ANSWER }

/** Something that was copied. */
sealed interface Clip {
    class Text(val text: String) : Clip
    class Image(val mime: String, val data: ByteArray) : Clip
}

/** Puts text and images on the other device's clipboard. */
class ClipboardModule(
    /** Runs the block later on the [ModuleHost] thread. */
    private val later: (delayMs: Long, block: () -> Unit) -> Unit,
    /** Puts what was received on this device's clipboard. */
    private val apply: (clip: Clip, sensitive: Boolean) -> Unit,
) : Module {
    override val name = "clipboard"
    /** 2 added images. */
    override val version = 2
    override val messages = setOf("clipboard.set", "clipboard.image", "clipboard.chunk", "clipboard.ack")

    class IncomingText(val id: String, val text: String, val sensitive: Boolean)
    class IncomingImage(val id: String, val mime: String, val size: Int, val sensitive: Boolean)
    private class Partial(val info: IncomingImage) { val data = ByteArray(info.size); var have = 0 }

    private var send: ((Message) -> Unit)? = null
    private var peerVersion = 0
    private val waiting = mutableMapOf<String, (SendResult) -> Unit>()
    private var partial: Partial? = null

    override fun connected(peerVersion: Int, send: (Message) -> Unit) { this.send = send; this.peerVersion = peerVersion }

    override fun disconnected() {
        send = null
        partial = null
        val lost = waiting.values.toList()
        waiting.clear()
        lost.forEach { it(SendResult.NO_ANSWER) }
    }

    /** [done] gets [SendResult.SENT] once the other device has it on its clipboard. */
    fun send(clip: Clip, sensitive: Boolean, done: (SendResult) -> Unit) {
        val out = send ?: return done(SendResult.UNAVAILABLE)
        val id = UUID.randomUUID().toString()
        when (clip) {
            is Clip.Text -> {
                if (tooLong(clip.text)) return done(SendResult.TOO_LONG)
                waiting[id] = done
                out(Message.of("clipboard.set", "id" to id, "text" to clip.text, "sensitive" to sensitive))
                later(5_000) { waiting.remove(id)?.invoke(SendResult.NO_ANSWER) }
            }
            is Clip.Image -> {
                if (peerVersion < 2 || clip.mime !in IMAGE_TYPES || clip.data.isEmpty()) return done(SendResult.UNAVAILABLE)
                if (clip.data.size > MAX_IMAGE) return done(SendResult.TOO_LONG)
                waiting[id] = done
                out(Message.of("clipboard.image", "id" to id, "mime" to clip.mime, "size" to clip.data.size, "sensitive" to sensitive))
                for (from in clip.data.indices step CHUNK)
                    out(Message.of("clipboard.chunk", "id" to id)
                        .with(clip.data.copyOfRange(from, minOf(from + CHUNK, clip.data.size))))
                later(30_000) { waiting.remove(id)?.invoke(SendResult.NO_ANSWER) }
            }
        }
    }

    override fun receive(m: Message) {
        when (m.t) {
            "clipboard.ack" -> waiting.remove(m.str("id") ?: return)?.invoke(SendResult.SENT)
            "clipboard.set" -> {
                val c = parseText(m) ?: return
                partial = null // something newer was copied
                accept(c.id, Clip.Text(c.text), c.sensitive)
            }
            "clipboard.image" -> partial = parseImage(m)?.let(::Partial)
            "clipboard.chunk" -> {
                val p = partial ?: return
                val d = m.data ?: return
                if (m.str("id") != p.info.id) return
                if (d.size > p.data.size - p.have) { partial = null; return }
                d.copyInto(p.data, p.have)
                p.have += d.size
                if (p.have < p.data.size) return
                partial = null
                accept(p.info.id, Clip.Image(p.info.mime, p.data), p.info.sensitive)
            }
        }
    }

    private fun accept(id: String, clip: Clip, sensitive: Boolean) {
        apply(clip, sensitive)
        send?.invoke(Message.of("clipboard.ack", "id" to id))
    }

    companion object {
        const val MAX_TEXT = 1024 * 1024
        const val MAX_IMAGE = 20 * 1024 * 1024
        private const val CHUNK = 256 * 1024
        val IMAGE_TYPES = setOf("image/png", "image/jpeg", "image/webp", "image/gif")

        fun tooLong(text: String) = text.toByteArray().size > MAX_TEXT

        fun parseText(m: Message): IncomingText? {
            val text = m.str("text") ?: return null
            return if (tooLong(text)) null else IncomingText(m.str("id") ?: return null, text, sensitive(m) ?: return null)
        }

        fun parseImage(m: Message): IncomingImage? {
            val mime = m.str("mime")?.takeIf { it in IMAGE_TYPES } ?: return null
            val size = m.int("size")?.takeIf { it in 1..MAX_IMAGE } ?: return null
            return IncomingImage(m.str("id") ?: return null, mime, size, sensitive(m) ?: return null)
        }

        private fun sensitive(m: Message) = if ("sensitive" in m.fields) m.bool("sensitive") else false
    }
}
