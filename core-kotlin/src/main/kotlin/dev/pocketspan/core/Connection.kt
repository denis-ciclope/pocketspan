package dev.pocketspan.core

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

/** The computer refused: `bad_secret`, `not_paired` or `version`. */
class Refused(val code: String) : IOException(code)

/** One secure connection to the computer. */
class Connection private constructor(private val socket: SSLSocket) : Closeable {
    private val input = DataInputStream(socket.inputStream.buffered())
    private val out = socket.outputStream
    private var authorized = false
    var peerName = "Mac"
        private set
    /** Modules turned on at the other side when the connection was made. */
    var peerModules: Map<String, Int> = emptyMap()
        private set

    @Synchronized
    fun send(m: Message) = Wire.write(out, m)

    fun read(): Message = Wire.read(input, authorized)

    override fun close() {
        try { socket.close() } catch (_: IOException) {}
    }

    private fun authorize(first: Message) {
        send(first)
        val r = read()
        when (r.t) {
            "link.welcome", "link.paired" -> {
                peerName = r.str("name") ?: "Mac"
                peerModules = r.ints("modules") ?: emptyMap()
            }
            "link.error" -> throw Refused(r.str("code") ?: "")
            else -> throw IOException("unexpected reply")
        }
        authorized = true
        socket.soTimeout = 75_000
    }

    companion object {
        /** Connects, checks the pinned fingerprint and introduces itself. With [secret] it pairs. */
        fun open(
            host: String, port: Int, macFingerprint: ByteArray, keys: X509KeyManager, phoneName: String,
            modules: Map<String, Int>,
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
                c.authorize(Message.of(if (secret == null) "link.hello" else "link.pair",
                    "v" to Wire.VERSION, "name" to phoneName, "modules" to modules, "secret" to secret))
                return c
            } catch (e: Throwable) {
                raw.close()
                throw e
            }
        }
    }
}

/** Trusts exactly one certificate: the one whose fingerprint came from the QR code. */
private class Pinned(private val fingerprint: ByteArray) : X509TrustManager {
    override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
        if (chain.isEmpty() || !MessageDigest.isEqual(sha256(chain[0].encoded), fingerprint))
            throw CertificateException("fingerprint mismatch")
    }
    override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) = throw CertificateException()
    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
}

/** Always presents the same key. */
class SingleKey(private val key: java.security.PrivateKey, private val cert: X509Certificate) : X509KeyManager {
    override fun chooseClientAlias(t: Array<String>?, i: Array<java.security.Principal>?, s: java.net.Socket?) = "pocketspan"
    override fun getClientAliases(t: String?, i: Array<java.security.Principal>?) = arrayOf("pocketspan")
    override fun getCertificateChain(alias: String?) = arrayOf(cert)
    override fun getPrivateKey(alias: String?) = key
    override fun chooseServerAlias(t: String?, i: Array<java.security.Principal>?, s: java.net.Socket?) = null
    override fun getServerAliases(t: String?, i: Array<java.security.Principal>?) = null
}
