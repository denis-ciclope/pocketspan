package dev.pocketspan

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/** Brings the link back after the phone restarts (once it is unlocked) and after the app is updated. */
class StartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        // Without a paired Mac there is nothing to connect to, and no reason to show a notification.
        if (Store(context).mac == null) return
        try {
            LinkService.start(context)
        } catch (e: IllegalStateException) {
            // Android refuses when the person has restricted the app in the background.
            Log.w("PocketSpan", "cannot start by itself: $e")
        }
    }
}
