package dev.pocketspan

import dev.pocketspan.core.ModuleSettings
import dev.pocketspan.core.b64
import android.content.Context
import androidx.core.content.edit
import java.util.Base64

class Mac(val fingerprint: ByteArray, val name: String, val hosts: List<String>, val port: Int)

/** The paired Mac and the module switches. There are no secrets here. */
class Store(context: Context) : ModuleSettings {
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

    private val switches = context.getSharedPreferences("modules", Context.MODE_PRIVATE)
    override fun isEnabled(module: String) = switches.getBoolean(module, true)
    override fun setEnabled(module: String, on: Boolean) = switches.edit { putBoolean(module, on) }
}
