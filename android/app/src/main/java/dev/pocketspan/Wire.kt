package dev.pocketspan

import org.json.JSONObject
import java.io.DataInputStream
import java.io.IOException
import java.io.OutputStream
import java.net.URI
import java.net.URLDecoder
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.util.Base64

/** Формат сообщений, см. PROTOCOL.md. */
object Wire {
    const val VERSION = 1
    const val MAX_FRAME = 4 * 1024 * 1024
    const val MAX_TEXT = 1024 * 1024
    private const val JSON_FRAME = 1

    fun write(out: OutputStream, m: JSONObject) {
        val body = m.toString().toByteArray()
        out.write(ByteBuffer.allocate(5 + body.size).putInt(body.size + 1).put(JSON_FRAME.toByte()).put(body).array())
        out.flush()
    }

    fun read(input: DataInputStream): JSONObject {
        val n = input.readInt()
        if (n < 2 || n > MAX_FRAME) throw IOException("bad frame length")
        if (input.readUnsignedByte() != JSON_FRAME) throw IOException("bad frame type")
        val body = ByteArray(n - 1)
        input.readFully(body)
        return try {
            JSONObject(String(body))
        } catch (_: org.json.JSONException) {
            throw IOException("bad json") // без текста исходной ошибки: в нём может быть содержимое
        }
    }
}

fun sha256(b: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(b)
fun ByteArray.b64(): String = Base64.getUrlEncoder().withoutPadding().encodeToString(this)
fun ByteArray.hex(): String = joinToString("") { "%02x".format(it) }

/** Данные из QR-кода на экране Mac. */
class Offer(val hosts: List<String>, val port: Int, val fingerprint: ByteArray, val secret: String, val name: String) {
    companion object {
        /** Возвращает null, если это не код PocketSpan. */
        fun parse(s: String): Offer? = try {
            val u = URI(s)
            val q = u.rawQuery.split("&").associate {
                it.substringBefore("=") to URLDecoder.decode(it.substringAfter("=").replace("+", "%2B"), "UTF-8")
            }
            val fp = Base64.getUrlDecoder().decode(q.getValue("f"))
            val hosts = q.getValue("h").split(",").filter { Regex("""\d{1,3}(\.\d{1,3}){3}""").matches(it) }
            val port = q.getValue("p").toInt()
            if (u.scheme == "pocketspan" && u.host == "pair" && q["v"] == "1" && fp.size == 32 && port in 1..65535)
                Offer(hosts, port, fp, q.getValue("s"), q["n"] ?: "Mac")
            else null
        } catch (_: Exception) {
            null
        }
    }
}
