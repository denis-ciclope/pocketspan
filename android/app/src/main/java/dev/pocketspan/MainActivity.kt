package dev.pocketspan

import android.Manifest
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import dev.pocketspan.core.Offer

class MainActivity : ComponentActivity() {
    private val askNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        LinkService.start(this)
        if (savedInstanceState == null) askNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        setContent {
            val c = LocalContext.current
            MaterialTheme(if (isSystemInDarkTheme()) dynamicDarkColorScheme(c) else dynamicLightColorScheme(c)) {
                Surface(Modifier.fillMaxSize()) { Screen(::scan) }
            }
        }
    }

    private fun scan() {
        val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
        GmsBarcodeScanning.getClient(this, options).startScan()
            .addOnSuccessListener { code ->
                val offer = code.rawValue?.let(Offer::parse)
                if (offer == null) LinkService.note(getString(R.string.error_not_our_code)) else LinkService.pair(offer)
            }
            .addOnFailureListener { LinkService.note(getString(R.string.error_scanner)) }
    }
}

@Composable
private fun Screen(scan: () -> Unit) {
    val s by LinkService.state.collectAsStateWithLifecycle()
    // remember, not rememberSaveable: the typed text must not reach the disk.
    var text by remember { mutableStateOf("") }
    Column(
        Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text(stringResource(R.string.app_name), style = MaterialTheme.typography.headlineMedium)
        Text(
            when {
                s.connected -> stringResource(R.string.status_connected, s.macName ?: "Mac")
                s.macName != null -> stringResource(R.string.status_no_link, s.macName!!)
                else -> stringResource(R.string.status_not_paired)
            },
            style = MaterialTheme.typography.titleMedium,
            color = if (s.connected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (s.note.isNotEmpty()) Text(s.note)
        if (s.macName != null) {
            OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(),
                label = { Text(stringResource(R.string.text_label)) }, minLines = 3)
            Button({ LinkService.send(text) }, Modifier.fillMaxWidth(), enabled = s.canSendText && text.isNotEmpty()) {
                Text(stringResource(R.string.send))
            }
        }
        if (s.macName == null) Button(scan, Modifier.fillMaxWidth(), enabled = !s.pairing) { Text(stringResource(R.string.scan)) }
        else Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedButton(scan, enabled = !s.pairing) { Text(stringResource(R.string.scan_again)) }
            TextButton({ LinkService.forget() }) { Text(stringResource(R.string.forget)) }
        }
        HorizontalDivider()
        Text(stringResource(R.string.modules), style = MaterialTheme.typography.titleMedium)
        s.modules.forEach { ModuleSwitch(it) }
    }
}

@Composable
private fun ModuleSwitch(m: ModuleRow) {
    Row(
        Modifier.fillMaxWidth().toggleable(m.enabled, role = Role.Switch) { LinkService.setModule(m.name, it) },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(if (m.name == "clipboard") stringResource(R.string.module_clipboard) else m.name)
            val hint = when {
                m.enabled && m.missingPermission -> R.string.module_needs_permission
                m.enabled && m.onMac == false -> R.string.module_off_on_mac
                else -> null
            }
            if (hint != null) Text(stringResource(hint), style = MaterialTheme.typography.bodySmall)
        }
        Switch(m.enabled, onCheckedChange = null)
    }
}
