package dev.pocketspan

import org.json.JSONObject
import java.io.Closeable
import java.io.DataInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.SocketFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509KeyManager
import javax.net.ssl.X509TrustManager

/** Mac ответил отказом: `bad_secret`, `not_paired` или `version`. */
class Refused(val code: String) : IOException(code)

/** Одно защищённое соединение с Mac. Не зависит от Android, поэтому проверяется обычными тестами. */
class Connection private constructor(private val socket: SSLSocket) : Closeable {
    private val input = DataInputStream(socket.inputStream.buffered())
    private val out = socket.outputStream
    var macName = "Mac"
        private set

    @Synchronized
    fun send(m: JSONObject) = Wire.write(out, m)

    fun read(): JSONObject = Wire.read(input)

    override fun close() {
        try { socket.close() } catch (_: IOException) {}
    }

    private fun authorize(first: JSONObject) {
        send(first)
        val r = read()
        when (r.optString("t")) {
            "welcome", "paired" -> macName = r.optString("name", "Mac")
            "error" -> throw Refused(r.optString("code"))
            else -> throw IOException("unexpected reply")
        }
        socket.soTimeout = 75_000
    }

    companion object {
        /** Подключается, сверяет отпечаток Mac и представляется. С [secret] выполняет сопряжение. */
        fun open(
            host: String, port: Int, macFingerprint: ByteArray, keys: X509KeyManager, phoneName: String,
            secret: String? = null, sockets: SocketFactory = SocketFactory.getDefault(), timeoutMs: Int = 4000,
        ): Connection {
            val ctx = SSLContext.getInstance("TLSv1.3")
            ctx.init(arrayOf(keys), arrayOf(Pinned(macFingerprint)), null)
            val raw = sockets.createSocket()
            try {
                raw.connect(InetSocketAddress(host, port), timeoutMs)
                raw.tcpNoDelay = true
                raw.soTimeout = 8000
                val tls = ctx.socketFactory.createSocket(raw, host, port, true) as SSLSocket
                tls.enabledProtocols = arrayOf("TLSv1.3")
                tls.startHandshake()
                val c = Connection(tls)
                val hello = JSONObject().put("t", if (secret == null) "hello" else "pair")
                    .put("v", Wire.VERSION).put("name", phoneName)
                if (secret != null) hello.put("secret", secret)
                c.authorize(hello)
                return c
            } catch (e: Throwable) {
                raw.close()
                throw e
            }
        }
    }
}

/** Доверяет ровно одному сертификату: тому, чей отпечаток пришёл из QR-кода. */
private class Pinned(private val fingerprint: ByteArray) : X509TrustManager {
    override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
        if (chain.isEmpty() || !MessageDigest.isEqual(sha256(chain[0].encoded), fingerprint))
            throw CertificateException("Отпечаток Mac не совпал")
    }
    override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) = throw CertificateException()
    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
}

/** Всегда предъявляет один и тот же ключ телефона. */
class SingleKey(private val key: java.security.PrivateKey, private val cert: X509Certificate) : X509KeyManager {
    override fun chooseClientAlias(t: Array<String>?, i: Array<java.security.Principal>?, s: java.net.Socket?) = "pocketspan"
    override fun getClientAliases(t: String?, i: Array<java.security.Principal>?) = arrayOf("pocketspan")
    override fun getCertificateChain(alias: String?) = arrayOf(cert)
    override fun getPrivateKey(alias: String?) = key
    override fun chooseServerAlias(t: String?, i: Array<java.security.Principal>?, s: java.net.Socket?) = null
    override fun getServerAliases(t: String?, i: Array<java.security.Principal>?) = null
}
