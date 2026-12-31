package dev.pocketspan

import dev.pocketspan.core.b64
import android.content.Context
import androidx.core.content.edit
import java.util.Base64

class Mac(val fingerprint: ByteArray, val name: String, val hosts: List<String>, val port: Int)

/** Сопряжённый Mac: имя, отпечаток и адреса. Секретов здесь нет. */
class Store(context: Context) {
    private val prefs = context.getSharedPreferences("mac", Context.MODE_PRIVATE)

    var mac: Mac?
        get() = prefs.getString("fp", null)?.let {
            Mac(Base64.getUrlDecoder().decode(it), prefs.getString("name", null) ?: "Mac",
                prefs.getString("hosts", "")!!.split(",").filter(String::isNotEmpty), prefs.getInt("port", 0))
        }
        set(m) = prefs.edit {
            if (m == null) clear()
            else putString("fp", m.fingerprint.b64()).putString("name", m.name)
                .putString("hosts", m.hosts.joinToString(",")).putInt("port", m.port)
        }
}
