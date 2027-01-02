package dev.pocketspan

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.PersistableBundle
import android.util.Log
import android.widget.Toast
import dev.pocketspan.core.Clip
import dev.pocketspan.core.ClipboardModule
import dev.pocketspan.core.Connection
import dev.pocketspan.core.Message
import dev.pocketspan.core.ModuleHost
import dev.pocketspan.core.Offer
import dev.pocketspan.core.Refused
import dev.pocketspan.core.SendResult
import dev.pocketspan.core.hex
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import java.io.IOException
import java.text.DateFormat
import java.util.Date
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import javax.net.SocketFactory
import kotlin.concurrent.thread

/** What the screen shows about one module. [onMac] is null while there is no connection. */
data class ModuleRow(val name: String, val enabled: Boolean, val onMac: Boolean?, val missingPermission: Boolean)

data class LinkState(
    val macName: String? = null, val connected: Boolean = false, val pairing: Boolean = false, val note: String = "",
    val modules: List<ModuleRow> = emptyList(),
) {
    val canSendText get() = modules.any { it.name == "clipboard" && it.enabled && it.onMac == true }
}

/** Keeps the link to the Mac while the app is in the background. */
class LinkService : Service() {
    private lateinit var store: Store
    private lateinit var discovery: Discovery
    private lateinit var clipboard: ClipboardModule
    private lateinit var host: ModuleHost
    /** Owns [host]: modules are only touched here. */
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private val wake = LinkedBlockingQueue<Unit>(1)

    /** Counts what came from the Mac, so that an old timer does not clear a newer clip. */
    private var received = 0
    /** The last clip from the Mac is a secret that is not cleared yet. */
    @Volatile private var secret = false

    @Volatile private var running = true
    @Volatile private var wifi: Network? = null
    @Volatile private var link: Connection? = null
    @Volatile private var offer: Offer? = null
    @Volatile private var found: Pair<String, Int>? = null

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) { wifi = network; nudge() }
        override fun onLost(network: Network) {
            if (wifi == network) { wifi = null; link?.close() }
        }
    }

    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        store = Store(this)
        val system = getSystemService(ClipboardManager::class.java)
        clipboard = ClipboardModule(
            later = { ms, block -> onWorker(ms, block) },
            apply = { clip, sensitive ->
                // The Mac's clipboard helper skips clips with this label, so they are not sent back.
                val data = when (clip) {
                    is Clip.Text -> ClipData.newPlainText(CLIP_LABEL, clip.text)
                    is Clip.Image -> ClipData.newUri(contentResolver, CLIP_LABEL, ClipImageProvider.put(clip))
                }
                if (sensitive) data.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
                system.setPrimaryClip(data)
                val mine = ++received
                secret = sensitive
                if (sensitive) onWorker(SECRET_LIFE_MS) { if (received == mine) clearSecret() }
                note(getString(if (sensitive) R.string.note_received_secret else R.string.note_received, time()))
            },
        )
        host = ModuleHost(listOf(clipboard), store) { module, error -> Log.w("PocketSpan", "module $module: $error") }
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.channel_link), NotificationManager.IMPORTANCE_LOW))
        startForeground(1, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        state.update { it.copy(macName = store.mac?.name) }
        discovery = Discovery(this) { id, address, port ->
            if (store.mac?.fingerprint?.copyOf(8)?.hex() == id && found != address to port) {
                found = address to port
                nudge()
            }
        }
        getSystemService(ConnectivityManager::class.java).registerNetworkCallback(
            NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build(), networkCallback)
        worker.scheduleWithFixedDelay({ link?.let { trySend(it, Message.of("link.ping")) } }, 30, 30, TimeUnit.SECONDS)
        instance = this
        onWorker { showModules() }
        thread(name = "pocketspan-link") { loop() }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        nudge()
        onWorker { sendShared() }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        instance = null
        getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(networkCallback)
        discovery.stop()
        link?.close()
        nudge()
        worker.shutdownNow()
        clearSecret()
        state.update { it.copy(connected = false) }
        super.onDestroy()
    }

    /**
     * Android does not let an app in the background see the clipboard. So something copied on the phone
     * since then is only spared while PocketSpan is on the screen.
     */
    private fun clearSecret() {
        if (!secret) return
        secret = false
        val system = getSystemService(ClipboardManager::class.java)
        val now = system.primaryClipDescription
        if (now == null || now.label?.toString() == CLIP_LABEL) system.clearPrimaryClip()
    }

    private fun nudge() { wake.offer(Unit) }

    private fun onWorker(delayMs: Long = 0, block: () -> Unit) {
        try { worker.schedule(block, delayMs, TimeUnit.MILLISECONDS) } catch (_: RejectedExecutionException) {}
    }

    // One thread connects, reads and reconnects.

    private fun loop() {
        var pause = 1L
        while (running) {
            wake.clear()
            val o = offer
            val c = if (o != null) pair(o) else store.mac?.let(::reconnect)
            if (c != null) {
                pause = 1
                discovery.stop()
                serve(c)
                continue
            }
            if (!running) break
            if (store.mac == null) wake.take()
            else {
                discovery.start()
                // A new network or a found Mac ends the wait at once.
                pause = if (wake.poll(pause, TimeUnit.SECONDS) != null) 1 else (pause * 2).coerceAtMost(60)
            }
        }
    }

    private fun open(address: String, port: Int, fingerprint: ByteArray, secret: String? = null) =
        Connection.open(address, port, fingerprint, Identity.keys(), Build.MODEL, host.advertised, secret,
            wifi?.socketFactory ?: SocketFactory.getDefault())

    private fun pair(o: Offer): Connection? {
        state.update { it.copy(pairing = true) }
        note(getString(R.string.note_connecting))
        var error = R.string.error_no_answer
        try {
            for (address in o.hosts) try {
                val c = open(address, o.port, o.fingerprint, o.secret)
                store.mac = Mac(o.fingerprint, c.peerName, listOf(address) + (o.hosts - address), o.port)
                state.update { it.copy(macName = c.peerName) }
                note(getString(R.string.note_paired))
                return c
            } catch (e: Refused) {
                error = if (e.code == "version") R.string.error_version else R.string.error_code_expired
                break
            } catch (_: javax.net.ssl.SSLException) {
                error = R.string.error_check_failed
            } catch (_: IOException) {
            }
            note(getString(error))
            return null
        } finally {
            offer = null
            state.update { it.copy(pairing = false) }
        }
    }

    private fun reconnect(m: Mac): Connection? {
        val places = (listOfNotNull(found) + m.hosts.map { it to m.port }).distinct()
        for ((address, port) in places) {
            if (!running || offer != null) return null
            try {
                val c = open(address, port, m.fingerprint)
                store.mac = Mac(m.fingerprint, c.peerName, (listOf(address) + m.hosts).distinct().take(5), port)
                return c
            } catch (e: Refused) {
                when (e.code) {
                    "not_paired" -> note(getString(R.string.error_not_paired))
                    "version" -> note(getString(R.string.error_version))
                }
            } catch (_: IOException) {
            }
        }
        return null
    }

    private fun serve(c: Connection) {
        link = c
        onWorker { host.connect(c.peerModules) { trySend(c, it) }; showModules() }
        setConnected(true, c.peerName)
        try {
            while (running) {
                val m = c.read()
                onWorker { host.receive(m); if (m.t == "link.modules") showModules() }
            }
        } catch (_: IOException) {
        } finally {
            link = null
            c.close()
            onWorker { host.disconnect(); showModules() }
            setConnected(false, c.peerName)
        }
    }

    private fun trySend(c: Connection, m: Message) = try { c.send(m) } catch (_: IOException) { c.close() }

    // Screen and notification.

    private fun sendText(text: String) = onWorker {
        note(getString(R.string.note_sending))
        clipboard.send(Clip.Text(text), sensitive = holdsSecret(text)) { note(describe(it)) }
    }

    /** True if the text has the marked secret from the clipboard in it. Pasting loses the mark. */
    private fun holdsSecret(text: String): Boolean {
        val system = getSystemService(ClipboardManager::class.java)
        // Reading may show a message, so it is only done for a marked clip.
        if (system.primaryClipDescription?.extras?.getBoolean(ClipDescription.EXTRA_IS_SENSITIVE) != true) return false
        val copied = system.primaryClip?.getItemAt(0)?.text
        return !copied.isNullOrEmpty() && copied in text
    }

    private fun describe(r: SendResult) = when (r) {
        SendResult.SENT -> getString(R.string.note_sent, time())
        SendResult.UNAVAILABLE -> getString(R.string.note_unavailable)
        SendResult.TOO_LONG -> getString(R.string.note_too_long)
        SendResult.NO_ANSWER -> getString(R.string.note_no_answer)
    }

    /** Sends the shared picture now, or keeps it until the Mac is connected. */
    private fun sendShared() {
        val image = shared.get() ?: return
        if (host.isEnabled("clipboard") && host.peerHas("clipboard") == true) {
            if (!shared.compareAndSet(image, null)) return
            note(getString(R.string.note_sending))
            clipboard.send(image, sensitive = false) {
                tell(if (it == SendResult.SENT) getString(R.string.share_sent) else describe(it))
            }
        } else if (store.mac == null) {
            if (shared.compareAndSet(image, null)) tell(getString(R.string.status_not_paired))
        } else onWorker(SHARE_WAIT_MS) {
            if (shared.compareAndSet(image, null)) tell(getString(R.string.share_no_link))
        }
    }

    /** For actions outside the app's own screen. */
    private fun tell(s: String) {
        note(s)
        mainExecutor.execute { Toast.makeText(this, s, Toast.LENGTH_SHORT).show() }
    }

    private fun showModules() {
        val rows = host.modules.map { m ->
            ModuleRow(m.name, host.isEnabled(m.name), host.peerHas(m.name),
                m.permissions.any { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED })
        }
        state.update { it.copy(modules = rows) }
        sendShared()
    }

    private fun setConnected(on: Boolean, name: String) {
        state.update { it.copy(connected = on, macName = if (store.mac == null) null else name) }
        getSystemService(NotificationManager::class.java).notify(1, notification())
    }

    private fun notification(): Notification = Notification.Builder(this, CHANNEL)
        .setSmallIcon(R.drawable.ic_stat)
        .setContentTitle(getString(if (state.value.connected) R.string.notification_connected else R.string.notification_waiting))
        .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
        .setOngoing(true).build()

    private fun time() = DateFormat.getTimeInstance(DateFormat.MEDIUM).format(Date())

    companion object {
        private const val CHANNEL = "link"
        private const val CLIP_LABEL = "PocketSpan"
        private const val SECRET_LIFE_MS = 60_000L
        private const val SHARE_WAIT_MS = 20_000L
        /** The picture from the share menu that is not sent yet. */
        private val shared = AtomicReference<Clip.Image?>()
        @Volatile private var instance: LinkService? = null
        val state = MutableStateFlow(LinkState())

        fun note(s: String) = state.update { it.copy(note = s) }

        fun start(context: Context) { context.startForegroundService(Intent(context, LinkService::class.java)) }

        fun pair(o: Offer) = instance?.run { offer = o; link?.close(); nudge() }

        fun send(text: String) { instance?.sendText(text) }

        /** Also works when the service is not running yet. */
        fun share(context: Context, image: Clip.Image) { shared.set(image); start(context) }

        fun setModule(name: String, on: Boolean) = instance?.run { onWorker { host.setEnabled(name, on); showModules() } }

        fun forget() = instance?.run {
            store.mac = null
            found = null
            state.update { it.copy(macName = null, note = getString(R.string.note_forgotten)) }
            discovery.stop()
            link?.close()
        }
    }
}
