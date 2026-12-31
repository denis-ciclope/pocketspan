package dev.pocketspan

import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Assume.assumeNotNull
import org.junit.Before
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.security.KeyStore
import java.security.PrivateKey
import java.security.cert.X509Certificate
import java.util.Base64
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit.SECONDS
import kotlin.concurrent.thread

/** Настоящий код телефона против настоящего кода Mac. Путь к серверу: POCKETSPAN_TESTSERVER. */
class LinkTest {
    private val dir = Files.createTempDirectory("pocketspan").toFile()
    private val lines = LinkedBlockingQueue<String>()
    private lateinit var server: Process
    private val open = mutableListOf<Connection>()

    private fun run(vararg cmd: String) {
        val p = ProcessBuilder(*cmd).redirectErrorStream(true).start()
        val out = p.inputStream.bufferedReader().readText()
        check(p.waitFor() == 0) { out }
    }

    private fun p12(name: String): File {
        val f = File(dir, "$name.p12")
        run("/usr/bin/openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "$dir/$name.k")
        run("/usr/bin/openssl", "req", "-x509", "-new", "-key", "$dir/$name.k", "-subj", "/CN=$name", "-days", "30", "-out", "$dir/$name.c")
        run("/usr/bin/openssl", "pkcs12", "-export", "-inkey", "$dir/$name.k", "-in", "$dir/$name.c", "-out", f.path, "-passout", "pass:test")
        return f
    }

    private fun phone(name: String): SingleKey {
        val ks = KeyStore.getInstance("PKCS12").apply { p12(name).inputStream().use { load(it, "test".toCharArray()) } }
        val a = ks.aliases().nextElement()
        return SingleKey(ks.getKey(a, "test".toCharArray()) as PrivateKey, ks.getCertificate(a) as X509Certificate)
    }

    @Before fun start() {
        val exe = System.getenv("POCKETSPAN_TESTSERVER")
        assumeNotNull(exe)
        server = ProcessBuilder(exe, p12("mac").path, "test").redirectError(ProcessBuilder.Redirect.INHERIT).start()
        thread(isDaemon = true) { server.inputStream.bufferedReader().forEachLine { lines.put(it) } }
        await("LISTENING")
    }

    @After fun stop() {
        open.forEach { it.close() }
        if (::server.isInitialized) server.destroy()
        dir.deleteRecursively()
    }

    private fun tell(s: String) = server.outputStream.run { write("$s\n".toByteArray()); flush() }

    private fun await(prefix: String): String {
        while (true) {
            val l = lines.poll(8, SECONDS) ?: throw AssertionError("нет ответа $prefix")
            if (l.startsWith(prefix)) return l.removePrefix(prefix).trim()
        }
    }

    private fun offer(ttl: Double = 120.0): Offer { tell("pair $ttl"); return Offer.parse(await("URI"))!! }

    private fun connect(o: Offer, k: SingleKey, secret: String? = null, fp: ByteArray = o.fingerprint) =
        Connection.open("127.0.0.1", o.port, fp, k, "Pixel", secret).also { open += it }

    private fun rejected(what: String, f: () -> Unit) {
        try { f() } catch (_: IOException) { return }
        fail("Должно быть отклонено: $what")
    }

    @Test fun pairThenTextBothWays() {
        val o = offer(); val k = phone("a")
        val c = connect(o, k, o.secret)
        assertEquals("Тест", c.macName)
        await("CONNECTED")
        val text = "Привет, Mac! 👋\nстрока \"2\" \\ " + "я".repeat(200_000)
        c.send(JSONObject().put("t", "text").put("id", "1").put("text", text))
        assertEquals(text, String(Base64.getDecoder().decode(await("TEXT"))))
        assertEquals("1", c.read().getString("id"))
        tell("send Привет, телефон")
        val m = c.read()
        assertEquals("Привет, телефон", m.getString("text"))
        c.send(JSONObject().put("t", "ack").put("id", m.getString("id")))
        assertEquals("true", await("SENT"))
        c.send(JSONObject().put("t", "ping"))
        assertEquals("pong", c.read().getString("t"))
    }

    @Test fun reconnectWithoutSecret() {
        val o = offer(); val k = phone("a")
        connect(o, k, o.secret).close()
        await("DISCONNECTED")
        connect(o, k)
        await("CONNECTED")
    }

    @Test fun strangerIsRejected() {
        val o = offer()
        connect(o, phone("a"), o.secret)
        val b = phone("b")
        rejected("чужой телефон") { connect(o, b) }
        rejected("повторный секрет") { connect(o, b, o.secret) }
        offer()
        rejected("чужой телефон без секрета при открытом сопряжении") { connect(o, b) }
    }

    @Test fun expiredSecretIsRejected() {
        val o = offer(0.3)
        await("PAIRING_ENDED")
        rejected("просроченный секрет") { connect(o, phone("a"), o.secret) }
    }

    @Test fun fiveWrongSecretsCloseThePairing() {
        val o = offer(); val k = phone("a")
        repeat(5) { rejected("неверный секрет") { connect(o, k, ByteArray(32).b64()) } }
        rejected("верный секрет после пяти ошибок") { connect(o, k, o.secret) }
    }

    @Test fun wrongMacIsRejectedByPhone() {
        val o = offer(); val k = phone("a")
        rejected("чужой Mac") { connect(o, k, o.secret, ByteArray(32)) }
        connect(o, k, o.secret) // секрет не ушёл чужому Mac и ещё действует
    }

    @Test fun forgottenPhoneIsRejected() {
        val o = offer(); val k = phone("a")
        connect(o, k, o.secret)
        await("CONNECTED"); tell("forget"); await("DISCONNECTED")
        rejected("забытый телефон") { connect(o, k) }
    }

    @Test fun clientWithoutCertificateIsRejected() {
        val o = offer()
        val none = object : javax.net.ssl.X509KeyManager by phone("a") {
            override fun chooseClientAlias(t: Array<String>?, i: Array<java.security.Principal>?, s: java.net.Socket?): String? = null
        }
        rejected("клиент без сертификата") {
            open += Connection.open("127.0.0.1", o.port, o.fingerprint, none, "x", o.secret)
        }
    }

    @Test fun badCodesAreIgnored() {
        listOf("https://example.com", "pocketspan://pair?v=1", "", "pocketspan://pair?v=2&h=1.2.3.4&p=1&f=AA&s=x").forEach {
            assertNull(Offer.parse(it))
        }
    }
}
