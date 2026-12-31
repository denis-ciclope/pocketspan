package dev.pocketspan.core

import java.util.UUID

enum class SendResult { SENT, UNAVAILABLE, TOO_LONG, NO_ANSWER }

/** Sends text to the other device's clipboard. */
class ClipboardModule(
    /** Runs the block later on the [ModuleHost] thread. */
    private val later: (delayMs: Long, block: () -> Unit) -> Unit,
    /** Puts received text on this device's clipboard. */
    private val apply: (text: String, sensitive: Boolean) -> Unit,
) : Module {
    override val name = "clipboard"
    override val version = 1
    override val messages = setOf("clipboard.set", "clipboard.ack")

    class Incoming(val id: String, val text: String, val sensitive: Boolean)

    private var send: ((Message) -> Unit)? = null
    private val waiting = mutableMapOf<String, (SendResult) -> Unit>()

    override fun connected(peerVersion: Int, send: (Message) -> Unit) { this.send = send }

    override fun disconnected() {
        send = null
        val lost = waiting.values.toList()
        waiting.clear()
        lost.forEach { it(SendResult.NO_ANSWER) }
    }

    /** [done] gets [SendResult.SENT] once the other device has the text on its clipboard. */
    fun send(text: String, sensitive: Boolean, done: (SendResult) -> Unit) {
        val out = send ?: return done(SendResult.UNAVAILABLE)
        if (tooLong(text)) return done(SendResult.TOO_LONG)
        val id = UUID.randomUUID().toString()
        waiting[id] = done
        out(Message.of("clipboard.set", "id" to id, "text" to text, "sensitive" to sensitive))
        later(5000) { waiting.remove(id)?.invoke(SendResult.NO_ANSWER) }
    }

    override fun receive(m: Message) {
        if (m.t == "clipboard.ack") {
            waiting.remove(m.str("id") ?: return)?.invoke(SendResult.SENT)
            return
        }
        val c = parse(m) ?: return
        apply(c.text, c.sensitive)
        send?.invoke(Message.of("clipboard.ack", "id" to c.id))
    }

    companion object {
        const val MAX_BYTES = 1024 * 1024
        fun tooLong(text: String) = text.toByteArray().size > MAX_BYTES

        fun parse(m: Message): Incoming? {
            val sensitive = if ("sensitive" in m.fields) m.bool("sensitive") ?: return null else false
            val text = m.str("text") ?: return null
            return if (tooLong(text)) null else Incoming(m.str("id") ?: return null, text, sensitive)
        }
    }
}
