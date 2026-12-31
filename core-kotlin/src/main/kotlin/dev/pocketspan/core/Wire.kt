package dev.pocketspan.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull
import java.io.DataInputStream
import java.io.IOException
import java.io.OutputStream
import java.net.URI
import java.net.URLDecoder
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.util.Base64

/** One protocol message, with binary data attached if [data] is not null. A field of the wrong type reads as null. */
class Message(val t: String, val fields: JsonObject, val data: ByteArray? = null) {
    fun with(data: ByteArray) = Message(t, fields, data)

    fun str(name: String): String? = (fields[name] as? JsonPrimitive)?.takeIf { it.isString }?.content
    fun int(name: String): Int? = (fields[name] as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull
    fun bool(name: String): Boolean? = (fields[name] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull

    /** Reads an object of numbers, such as `modules`. */
    fun ints(name: String): Map<String, Int>? = (fields[name] as? JsonObject)?.let { o ->
        o.keys.mapNotNull { k -> Message("", o).int(k)?.let { k to it } }.toMap()
    }

    companion object {
        /** Null values are left out. */
        fun of(t: String, vararg values: Pair<String, Any?>) = Message(t, JsonObject(
            mapOf("t" to JsonPrimitive(t)) + values.filter { it.second != null }.associate { (k, v) -> k to json(v!!) }))

        private fun json(v: Any): JsonElement = when (v) {
            is String -> JsonPrimitive(v)
            is Number -> JsonPrimitive(v)
            is Boolean -> JsonPrimitive(v)
            is Map<*, *> -> JsonObject(v.entries.associate { it.key as String to json(it.value!!) })
            else -> throw IllegalArgumentException()
        }
    }
}

/** Message framing, see docs/PROTOCOL.md. */
object Wire {
    const val VERSION = 2
    /** The oldest protocol this program still talks to. */
    const val MIN_VERSION = 2
    const val MAX_FRAME = 4 * 1024 * 1024
    const val MAX_FRAME_BEFORE_AUTH = 4096
    private const val JSON_FRAME = 1
    private const val DATA_FRAME = 2

    fun write(out: OutputStream, m: Message) {
        val body = m.fields.toString().toByteArray()
        val data = m.data
        val frame = if (data == null) ByteBuffer.allocate(5 + body.size).putInt(body.size + 1).put(JSON_FRAME.toByte()).put(body)
        else ByteBuffer.allocate(9 + body.size + data.size).putInt(5 + body.size + data.size).put(DATA_FRAME.toByte())
            .putInt(body.size).put(body).put(data)
        out.write(frame.array())
        out.flush()
    }

    fun read(input: DataInputStream, authorized: Boolean = true): Message {
        val n = input.readInt()
        if (n < 2 || n > (if (authorized) MAX_FRAME else MAX_FRAME_BEFORE_AUTH)) throw IOException("bad frame length")
        val kind = input.readUnsignedByte()
        if (kind != JSON_FRAME && kind != DATA_FRAME) throw IOException("bad frame kind")
        val content = ByteArray(n - 1)
        input.readFully(content)
        if (kind == JSON_FRAME) return parse(content, null)
        val size = if (content.size < 4) -1 else ByteBuffer.wrap(content).int
        if (size < 0 || size > content.size - 4) throw IOException("bad json size")
        return parse(content.copyOfRange(4, 4 + size), content.copyOfRange(4 + size, content.size))
    }

    private fun parse(body: ByteArray, data: ByteArray?): Message {
        val o = try {
            Json.parseToJsonElement(body.decodeToString(throwOnInvalidSequence = true)) as? JsonObject
        } catch (_: java.nio.charset.CharacterCodingException) {
            null
        } catch (_: IllegalArgumentException) {
            null // the original error may quote the content, so it is dropped
        } ?: throw IOException("bad json")
        return Message(Message("", o).str("t") ?: throw IOException("no type"), o, data)
    }
}

fun sha256(b: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(b)
fun ByteArray.b64(): String = Base64.getUrlEncoder().withoutPadding().encodeToString(this)
fun ByteArray.hex(): String = joinToString("") { "%02x".format(it) }

/** Contents of the QR code shown by the computer. */
class Offer(val hosts: List<String>, val port: Int, val fingerprint: ByteArray, val secret: String, val name: String) {
    companion object {
        /** Returns null if this is not a PocketSpan code. */
        fun parse(s: String): Offer? = try {
            val u = URI(s)
            val q = u.rawQuery.split("&").associate {
                it.substringBefore("=") to URLDecoder.decode(it.substringAfter("=").replace("+", "%2B"), "UTF-8")
            }
            val fp = Base64.getUrlDecoder().decode(q.getValue("f"))
            val hosts = q.getValue("h").split(",").filter { Regex("""\d{1,3}(\.\d{1,3}){3}""").matches(it) }
            val port = q.getValue("p").toInt()
            if (u.scheme == "pocketspan" && u.host == "pair" && (q["v"]?.toInt() ?: 0) >= Wire.MIN_VERSION && fp.size == 32 && port in 1..65535)
                Offer(hosts, port, fp, q.getValue("s"), q["n"] ?: "Mac")
            else null
        } catch (_: Exception) {
            null
        }
    }
}
