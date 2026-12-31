package dev.pocketspan

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import dev.pocketspan.core.Connection
import dev.pocketspan.core.Message
import dev.pocketspan.core.Offer
import dev.pocketspan.core.Refused
import dev.pocketspan.core.hex
import java.io.IOException
import java.text.DateFormat
import java.util.Date
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import javax.net.SocketFactory
import kotlin.concurrent.thread

data class LinkState(
    val macName: String? = null, val connected: Boolean = false, val pairing: Boolean = false, val note: String = "",
)

/** Держит связь с Mac, пока приложение свёрнуто. */
class LinkService : Service() {
    private lateinit var store: Store
    private lateinit var discovery: Discovery
    private val main = Handler(Looper.getMainLooper())
    private val sender = Executors.newSingleThreadExecutor()
    private val pinger = Executors.newSingleThreadScheduledExecutor()
    private val wake = LinkedBlockingQueue<Unit>(1)

    @Volatile private var running = true
    @Volatile private var wifi: Network? = null
    @Volatile private var link: Connection? = null
    @Volatile private var offer: Offer? = null
    @Volatile private var found: Pair<String, Int>? = null
    @Volatile private var pendingAck: String? = null

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) { wifi = network; nudge() }
        override fun onLost(network: Network) {
            if (wifi == network) { wifi = null; link?.close() }
        }
    }

    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        store = Store(this)
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, "Связь с Mac", NotificationManager.IMPORTANCE_LOW))
        startForeground(1, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        state.update { it.copy(macName = store.mac?.name) }
        discovery = Discovery(this) { id, host, port ->
            if (store.mac?.fingerprint?.copyOf(8)?.hex() == id && found != host to port) {
                found = host to port
                nudge()
            }
        }
        getSystemService(ConnectivityManager::class.java).registerNetworkCallback(
            NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build(), networkCallback)
        pinger.scheduleWithFixedDelay({ trySend(Message.of("ping")) }, 30, 30, TimeUnit.SECONDS)
        thread(name = "pocketspan-link") { loop() }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int { nudge(); return START_STICKY }

    override fun onDestroy() {
        running = false
        instance = null
        getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(networkCallback)
        discovery.stop()
        link?.close()
        nudge()
        sender.shutdown()
        pinger.shutdownNow()
        state.update { it.copy(connected = false) }
        super.onDestroy()
    }

    private fun nudge() { wake.offer(Unit) }

    // --- Связь: один поток подключается, читает и переподключается ---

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
                // Новая сеть или найденный Mac прерывают ожидание сразу.
                pause = if (wake.poll(pause, TimeUnit.SECONDS) != null) 1 else (pause * 2).coerceAtMost(60)
            }
        }
    }

    private fun sockets(): SocketFactory = wifi?.socketFactory ?: SocketFactory.getDefault()

    private fun pair(o: Offer): Connection? {
        state.update { it.copy(pairing = true, note = "Подключаюсь…") }
        var error = "Mac не отвечает. Проверьте, что телефон и Mac в одной сети Wi-Fi"
        try {
            for (host in o.hosts) try {
                val c = Connection.open(host, o.port, o.fingerprint, Identity.keys(), Build.MODEL, o.secret, sockets())
                store.mac = Mac(o.fingerprint, c.macName, listOf(host) + (o.hosts - host), o.port)
                state.update { it.copy(macName = c.macName, note = "Сопряжено") }
                return c
            } catch (e: Refused) {
                error = if (e.code == "version") "Обновите PocketSpan на обоих устройствах" else "Код устарел. Покажите новый на Mac"
                break
            } catch (_: javax.net.ssl.SSLException) {
                error = "Mac не прошёл проверку или код устарел. Покажите новый код"
            } catch (_: IOException) {
            }
            state.update { it.copy(note = error) }
            return null
        } finally {
            offer = null
            state.update { it.copy(pairing = false) }
        }
    }

    private fun reconnect(m: Mac): Connection? {
        val places = (listOfNotNull(found) + m.hosts.map { it to m.port }).distinct()
        for ((host, port) in places) {
            if (!running || offer != null) return null
            try {
                val c = Connection.open(host, port, m.fingerprint, Identity.keys(), Build.MODEL, sockets = sockets())
                store.mac = Mac(m.fingerprint, c.macName, (listOf(host) + m.hosts).distinct().take(5), port)
                return c
            } catch (e: Refused) {
                if (e.code == "not_paired") state.update { it.copy(note = "Mac забыл этот телефон. Отсканируйте код заново") }
            } catch (_: IOException) {
            }
        }
        return null
    }

    private fun serve(c: Connection) {
        link = c
        setConnected(true, c.macName)
        try {
            while (running) {
                val m = c.read()
                when (m.t) {
                    "text" -> receive(c, m)
                    "ack" -> if (m.str("id") == pendingAck) {
                        pendingAck = null
                        state.update { it.copy(note = "Отправлено в ${time()}") }
                    }
                }
            }
        } catch (_: IOException) {
        } finally {
            link = null
            c.close()
            setConnected(false, c.macName)
        }
    }

    private fun receive(c: Connection, m: Message) {
        val text = m.str("text") ?: return
        main.post {
            getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("PocketSpan", text))
            state.update { it.copy(note = "Получен текст в ${time()}, он в буфере") }
            sender.execute { trySend(Message.of("ack", "id" to m.str("id")), c) }
        }
    }

    private fun trySend(m: Message, c: Connection? = link): Boolean = try {
        c?.send(m)
        c != null
    } catch (_: IOException) {
        c?.close()
        false
    }

    private fun sendText(text: String) {
        val id = UUID.randomUUID().toString()
        state.update { it.copy(note = "Отправляю…") }
        sender.execute {
            pendingAck = id
            val m = Message.of("text", "id" to id, "text" to text, "sensitive" to false)
            if (!trySend(m)) state.update { it.copy(note = "Нет связи с Mac") }
            else pinger.schedule({
                if (pendingAck == id) { pendingAck = null; state.update { it.copy(note = "Mac не подтвердил получение") } }
            }, 5, TimeUnit.SECONDS)
        }
    }

    private fun setConnected(on: Boolean, name: String) {
        state.update { it.copy(connected = on, macName = if (store.mac == null) null else name) }
        getSystemService(NotificationManager::class.java).notify(1, notification())
    }

    private fun notification(): Notification = Notification.Builder(this, CHANNEL)
        .setSmallIcon(R.drawable.ic_stat)
        .setContentTitle(if (state.value.connected) "Подключено к Mac" else "Жду Mac")
        .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
        .setOngoing(true).build()

    private fun time() = DateFormat.getTimeInstance(DateFormat.MEDIUM).format(Date())

    companion object {
        private const val CHANNEL = "link"
        @Volatile private var instance: LinkService? = null
        val state = MutableStateFlow(LinkState())

        fun start(context: Context) { context.startForegroundService(Intent(context, LinkService::class.java)) }

        fun pair(o: Offer) = instance?.run { offer = o; link?.close(); nudge() }

        fun send(text: String) { instance?.sendText(text) }

        fun forget() = instance?.run {
            store.mac = null
            found = null
            state.update { LinkState(note = "Mac забыт") }
            discovery.stop()
            link?.close()
        }
    }
}
