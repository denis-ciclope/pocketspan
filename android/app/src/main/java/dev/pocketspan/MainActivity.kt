package dev.pocketspan

import dev.pocketspan.core.Offer
import android.Manifest
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import kotlinx.coroutines.flow.update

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

    private fun note(s: String) = LinkService.state.update { it.copy(note = s) }

    private fun scan() {
        val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
        GmsBarcodeScanning.getClient(this, options).startScan()
            .addOnSuccessListener { code ->
                val offer = code.rawValue?.let(Offer::parse)
                if (offer == null) note("Это не код PocketSpan") else LinkService.pair(offer)
            }
            .addOnFailureListener { note("Сканер не запустился. Он загружается при первом запуске, попробуйте через минуту") }
    }
}

@Composable
private fun Screen(scan: () -> Unit) {
    val s by LinkService.state.collectAsStateWithLifecycle()
    // remember, а не rememberSaveable: введённый текст не должен попадать на диск.
    var text by remember { mutableStateOf("") }
    Column(
        Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text("PocketSpan", style = MaterialTheme.typography.headlineMedium)
        Text(
            when {
                s.connected -> "Подключено: ${s.macName}"
                s.macName != null -> "Нет связи с ${s.macName}"
                else -> "Mac не сопряжён"
            },
            style = MaterialTheme.typography.titleMedium,
            color = if (s.connected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (s.note.isNotEmpty()) Text(s.note)
        if (s.macName != null) {
            OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), label = { Text("Текст для Mac") }, minLines = 3)
            Button({ LinkService.send(text) }, Modifier.fillMaxWidth(), enabled = s.connected && text.isNotEmpty()
                && text.toByteArray().size <= 1024 * 1024) { Text("Отправить на Mac") }
        }
        Spacer(Modifier.height(8.dp))
        if (s.macName == null) Button(scan, Modifier.fillMaxWidth(), enabled = !s.pairing) { Text("Сканировать код") }
        else Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedButton(scan, enabled = !s.pairing) { Text("Сканировать код заново") }
            TextButton({ LinkService.forget() }) { Text("Забыть Mac") }
        }
    }
}
