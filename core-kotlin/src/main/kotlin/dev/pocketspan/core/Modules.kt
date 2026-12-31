package dev.pocketspan.core

/**
 * One feature. See docs/ADDING_MODULE.md.
 *
 * Every call comes from the same thread, the one that owns [ModuleHost].
 */
interface Module {
    /** Also the prefix of its messages: `clipboard` owns `clipboard.set`. */
    val name: String
    val version: Int
    val messages: Set<String>
    /** System permissions the module cannot work without. */
    val permissions: List<String> get() = emptyList()

    /** Both sides have the module turned on. */
    fun connected(peerVersion: Int, send: (Message) -> Unit)
    fun disconnected()
    fun receive(m: Message)
}

interface ModuleSettings {
    fun isEnabled(module: String): Boolean
    fun setEnabled(module: String, on: Boolean)
}

/** Turns modules on and off and hands each one its own messages. Not thread safe: use one thread. */
class ModuleHost(
    val modules: List<Module>,
    private val settings: ModuleSettings,
    /** Gets a module name and an exception type, never message content. */
    private val onError: (module: String, error: String) -> Unit = { _, _ -> },
) {
    private var send: ((Message) -> Unit)? = null
    private var peer: Map<String, Int> = emptyMap()
    private val active = mutableSetOf<String>()

    /** What this device tells the other one it can do. */
    val advertised: Map<String, Int>
        get() = modules.filter { settings.isEnabled(it.name) }.associate { it.name to it.version }

    fun isEnabled(module: String) = settings.isEnabled(module)

    /** Null while there is no connection. */
    fun peerHas(module: String): Boolean? = if (send == null) null else module in peer

    fun connect(peerModules: Map<String, Int>, send: (Message) -> Unit) {
        disconnect()
        this.send = send
        peer = peerModules
        refresh()
    }

    fun disconnect() {
        send = null
        peer = emptyMap()
        refresh()
    }

    fun setEnabled(module: String, on: Boolean) {
        settings.setEnabled(module, on)
        refresh()
        send?.invoke(Message.of("link.modules", "modules" to advertised))
    }

    /** Unknown messages and messages of modules that are off are skipped. */
    fun receive(m: Message) {
        if (m.t == "link.modules") {
            peer = m.ints("modules") ?: return
            return refresh()
        }
        val target = modules.find { it.name in active && m.t in it.messages } ?: return
        guarded(target) { target.receive(m) }
    }

    private fun refresh() {
        for (m in modules) {
            val on = send != null && m.name in peer && settings.isEnabled(m.name)
            if (on == m.name in active) continue
            if (on) {
                active += m.name
                val out = send!!
                guarded(m) { m.connected(peer.getValue(m.name)) { if (send === out) out(it) } }
            } else {
                active -= m.name
                guarded(m) { m.disconnected() }
            }
        }
    }

    /** A broken module must not take down the connection or the other modules. */
    private fun guarded(m: Module, block: () -> Unit) = try {
        block()
    } catch (e: Exception) {
        onError(m.name, e.javaClass.simpleName)
    }
}
