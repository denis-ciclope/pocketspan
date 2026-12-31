package dev.pocketspan.core

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.File
import java.io.IOException
import java.util.Base64

/** The same examples are checked by the Swift tests. */
class VectorTest {
    private fun vectors(name: String) = Json.parseToJsonElement(File("../test-vectors/$name").readText()).jsonArray.map { it.jsonObject }
    private fun JsonObject.s(k: String) = getValue(k).jsonPrimitive.content
    private fun bytes(hex: String) = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun read(b: ByteArray, authorized: Boolean) =
        try { Wire.read(DataInputStream(b.inputStream()), authorized) } catch (_: IOException) { null }

    @Test fun frames() {
        val all = vectors("frames.json")
        assertTrue(all.size > 10)
        for (v in all) {
            val m = read(bytes(v.s("hex")), !v.getValue("before_auth").jsonPrimitive.boolean)
            if (v["message"] is JsonNull) { assertNull(v.s("name"), m); continue }
            assertEquals(v.s("name"), v["message"], m?.fields)
            val out = ByteArrayOutputStream().also { Wire.write(it, m!!) }
            assertEquals(v.s("name"), v["message"], read(out.toByteArray(), true)?.fields)
        }
    }

    @Test fun clipboard() {
        for (v in vectors("clipboard.json")) {
            val got = ClipboardModule.parse(Message("clipboard.set", v.getValue("message").jsonObject))
            val want = v["accepted"] as? JsonObject
            assertEquals(v.s("name"), want?.let { Triple(it.s("id"), it.s("text"), it.getValue("sensitive").jsonPrimitive.boolean) },
                got?.let { Triple(it.id, it.text, it.sensitive) })
        }
    }

    @Test fun offers() {
        for (v in vectors("offers.json")) {
            val got = Offer.parse(v.s("uri"))
            val want = v["offer"] as? JsonObject
            if (want == null) { assertNull(v.s("name"), got); continue }
            assertNotNull(v.s("name"), got)
            assertEquals(want.getValue("hosts").jsonArray.map { it.jsonPrimitive.content }, got!!.hosts)
            assertEquals(want.getValue("port").jsonPrimitive.int, got.port)
            assertEquals(want.s("fingerprint"), got.fingerprint.hex())
            assertEquals(want.s("secret"), Base64.getUrlDecoder().decode(got.secret).hex())
            assertEquals(want.s("name"), got.name)
        }
    }

    private class Probe(override val name: String) : Module {
        override val version = 1
        override val messages = setOf("$name.go")
        val log = mutableListOf<String>()
        var broken = false
        lateinit var out: (Message) -> Unit
        override fun connected(peerVersion: Int, send: (Message) -> Unit) { log += "on$peerVersion"; out = send }
        override fun disconnected() { log += "off" }
        override fun receive(m: Message) { check(!broken); log += m.t }
    }

    @Test fun moduleHostKeepsModulesApart() {
        val a = Probe("a"); val b = Probe("b")
        val off = mutableSetOf<String>(); val errors = mutableListOf<String>(); val sent = mutableListOf<String>()
        val host = ModuleHost(listOf(a, b), object : ModuleSettings {
            override fun isEnabled(module: String) = module !in off
            override fun setEnabled(module: String, on: Boolean) { if (on) off -= module else off += module }
        }) { m, e -> errors += "$m $e" }
        host.connect(mapOf("a" to 3, "c" to 1)) { sent += it.t }
        assertEquals(listOf("on3"), a.log); assertEquals(emptyList<String>(), b.log)
        host.receive(Message.of("b.go")); host.receive(Message.of("zzz.new"))
        assertEquals(emptyList<String>(), b.log)
        host.receive(Message.of("link.modules", "modules" to mapOf("a" to 3, "b" to 1)))
        a.broken = true
        host.receive(Message.of("a.go")); host.receive(Message.of("b.go"))
        assertEquals(listOf("a IllegalStateException"), errors); assertEquals(listOf("on1", "b.go"), b.log)
        host.setEnabled("b", false)
        assertEquals("off", b.log.last()); assertEquals(listOf("link.modules"), sent); assertEquals(mapOf("a" to 1), host.advertised)
        host.disconnect()
        a.out(Message.of("a.late"))
        assertEquals("off", a.log.last()); assertEquals(listOf("link.modules"), sent)
    }
}
