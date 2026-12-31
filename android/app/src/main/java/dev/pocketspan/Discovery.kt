package dev.pocketspan

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import java.net.Inet4Address
import java.util.concurrent.Executors

/** Looks for the Mac on the local network. An address is only a hint: TLS proves who it is. */
class Discovery(context: Context, private val onFound: (id: String, host: String, port: Int) -> Unit) {
    private val nsd = context.getSystemService(NsdManager::class.java)
    private val executor = Executors.newSingleThreadExecutor()
    private var listener: NsdManager.DiscoveryListener? = null
    private val watching = mutableListOf<NsdManager.ServiceInfoCallback>()

    @Synchronized
    fun start() {
        if (listener != null) return
        val l = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(info: NsdServiceInfo) = watch(this, info)
            override fun onServiceLost(info: NsdServiceInfo) {}
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) = failed(this)
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
        }
        listener = l
        nsd.discoverServices("_pocketspan._tcp", NsdManager.PROTOCOL_DNS_SD, l)
    }

    @Synchronized
    private fun failed(l: NsdManager.DiscoveryListener) { if (listener === l) listener = null }

    @Synchronized
    private fun watch(l: NsdManager.DiscoveryListener, info: NsdServiceInfo) {
        if (listener !== l) return
        val cb = object : NsdManager.ServiceInfoCallback {
            override fun onServiceUpdated(s: NsdServiceInfo) {
                val id = s.attributes["id"]?.let { String(it) } ?: return
                s.hostAddresses.filterIsInstance<Inet4Address>().forEach { onFound(id, it.hostAddress!!, s.port) }
            }
            override fun onServiceLost() {}
            override fun onServiceInfoCallbackRegistrationFailed(code: Int) {
                synchronized(this@Discovery) { watching.remove(this) }
            }
            override fun onServiceInfoCallbackUnregistered() {}
        }
        watching += cb
        nsd.registerServiceInfoCallback(info, executor, cb)
    }

    @Synchronized
    fun stop() {
        listener?.let { runCatching { nsd.stopServiceDiscovery(it) } }
        listener = null
        watching.forEach { runCatching { nsd.unregisterServiceInfoCallback(it) } }
        watching.clear()
    }
}
