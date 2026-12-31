package dev.pocketspan.core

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
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit.MILLISECONDS
import java.util.concurrent.TimeUnit.SECONDS
import kotlin.concurrent.thread
import kotlin.random.Random

/** The real phone code against the real Mac code. POCKETSPAN_TESTSERVER is the path to the server. */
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
            val l = lines.poll(8, SECONDS) ?: throw AssertionError("no answer: $prefix")
            if (l.startsWith(prefix)) return l.removePrefix(prefix).trim()
        }
    }

    private fun offer(ttl: Double = 120.0): Offer { tell("pair $ttl"); return Offer.parse(await("URI"))!! }

    private fun connect(o: Offer, k: SingleKey, secret: String? = null, fp: ByteArray = o.fingerprint) =
        Connection.open("127.0.0.1", o.port, fp, k, "Pixel", mapOf("clipboard" to 2), secret).also { open += it }

    private fun rejected(what: String, f: () -> Unit) {
        try { f() } catch (_: IOException) { return }
        fail("must be rejected: $what")
    }

    @Test fun pairThenTextBothWays() {
        val o = offer(); val k = phone("a")
        val c = connect(o, k, o.secret)
        assertEquals("Тест", c.peerName)
        await("CONNECTED")
        val text = "Привет, Mac! 👋\nстрока \"2\" \\ " + "я".repeat(200_000)
        c.send(Message.of("clipboard.set", "id" to "1", "text" to text))
        assertEquals(text, String(Base64.getDecoder().decode(await("TEXT"))))
        assertEquals("1", c.read().str("id"))
        tell("send Привет, телефон")
        val m = c.read()
        assertEquals("Привет, телефон", m.str("text"))
        c.send(Message.of("clipboard.ack", "id" to m.str("id")))
        assertEquals("sent", await("SENT"))
        c.send(Message.of("link.ping"))
        assertEquals("link.pong", c.read().t)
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
        rejected("stranger") { connect(o, b) }
        rejected("used secret") { connect(o, b, o.secret) }
        offer()
        rejected("stranger without a secret while pairing is open") { connect(o, b) }
    }

    @Test fun expiredSecretIsRejected() {
        val o = offer(0.3)
        await("PAIRING_ENDED")
        rejected("expired secret") { connect(o, phone("a"), o.secret) }
    }

    @Test fun fiveWrongSecretsCloseThePairing() {
        val o = offer(); val k = phone("a")
        repeat(5) { rejected("wrong secret") { connect(o, k, ByteArray(32).b64()) } }
        rejected("right secret after five mistakes") { connect(o, k, o.secret) }
    }

    @Test fun wrongMacIsRejectedByPhone() {
        val o = offer(); val k = phone("a")
        rejected("another Mac") { connect(o, k, o.secret, ByteArray(32)) }
        connect(o, k, o.secret) // the secret did not reach the other Mac and still works
    }

    @Test fun forgottenPhoneIsRejected() {
        val o = offer(); val k = phone("a")
        connect(o, k, o.secret)
        await("CONNECTED"); tell("forget"); await("DISCONNECTED")
        rejected("forgotten phone") { connect(o, k) }
    }

    @Test fun clientWithoutCertificateIsRejected() {
        val o = offer()
        val none = object : javax.net.ssl.X509KeyManager by phone("a") {
            override fun chooseClientAlias(t: Array<String>?, i: Array<java.security.Principal>?, s: java.net.Socket?): String? = null
        }
        rejected("client without a certificate") {
            open += Connection.open("127.0.0.1", o.port, o.fingerprint, none, "x", emptyMap(), o.secret)
        }
    }

    /** The module code of both sides together, including switching it off. */
    @Test fun clipboardModuleWorksAndCanBeTurnedOff() {
        val o = offer(); val c = connect(o, phone("a"), o.secret)
        val worker = Executors.newSingleThreadScheduledExecutor()
        val got = LinkedBlockingQueue<String>(); val results = LinkedBlockingQueue<SendResult>()
        val clip = ClipboardModule({ ms, f -> worker.schedule(f, ms, MILLISECONDS) }, { c, _ -> got.put(when (c) { is Clip.Text -> c.text; is Clip.Image -> "${c.mime} ${c.data.size} ${sha256(c.data).hex()}" }) })
        val off = mutableSetOf<String>()
        val host = ModuleHost(listOf(clip), object : ModuleSettings {
            override fun isEnabled(module: String) = module !in off
            override fun setEnabled(module: String, on: Boolean) { if (on) off -= module else off += module }
        })
        val seen = LinkedBlockingQueue<String>()
        worker.submit { host.connect(c.peerModules) { c.send(it) } }.get()
        thread(isDaemon = true) {
            try { while (true) { val m = c.read(); worker.submit { host.receive(m); seen.put(m.t) } } } catch (_: Exception) {}
        }
        fun send(c: Clip): SendResult? { worker.submit { clip.send(c, true) { results.put(it) } }; return results.poll(8, SECONDS) }
        fun send(s: String) = send(Clip.Text(s))
        try {
            assertEquals(SendResult.SENT, send("пароль"))
            assertEquals("пароль", String(Base64.getDecoder().decode(await("SECRET"))))
            tell("send hello"); assertEquals("hello", got.poll(8, SECONDS)); assertEquals("sent", await("SENT"))
            assertEquals(SendResult.TOO_LONG, send("x".repeat(ClipboardModule.MAX_TEXT + 1)))

            val picture = Random.nextBytes(5_000_000)
            assertEquals(SendResult.SENT, send(Clip.Image("image/jpeg", picture)))
            assertEquals("image/jpeg 5000000 ${sha256(picture).hex()}", await("IMAGE"))
            tell("image 3000001")
            val expected = ByteArray(3000001) { (it * 31).toByte() }
            assertEquals("image/png 3000001 ${sha256(expected).hex()}", got.poll(8, SECONDS)); assertEquals("sent", await("SENT"))
            assertEquals(SendResult.TOO_LONG, send(Clip.Image("image/png", ByteArray(ClipboardModule.MAX_IMAGE + 1))))

            tell("module off")
            while (seen.poll(8, SECONDS)!! != "link.modules") Unit
            assertEquals(SendResult.UNAVAILABLE, send("nobody listens"))
            tell("module on")
            while (seen.poll(8, SECONDS)!! != "link.modules") Unit
            assertEquals(SendResult.SENT, send("again"))

            await("MODULES"); await("MODULES")
            worker.submit { host.setEnabled("clipboard", false) }.get()
            await("MODULES"); tell("send hello")
            assertEquals("unavailable", await("SENT"))
        } finally { worker.shutdownNow() }
    }

    @Test fun refusalHasAReason() {
        val o = offer()
        val e = assertThrows(Refused::class.java) { connect(o, phone("a"), "AAAA") }
        assertEquals("bad_secret", e.code)
    }
}
