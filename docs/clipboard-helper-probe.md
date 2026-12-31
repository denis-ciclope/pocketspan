# Clipboard helper probe

Question: can a process started through adb read the Android clipboard in the background?
Tested on a Pixel 9, Android 17 (API 37), platform-tools 37.0.3, December 2026.

| Check | Result |
|---|---|
| Text | Works (plain text and text copied from a web page) |
| Images | Works for a JPEG copied in Chrome; other apps were not tested |
| Start after a reboot | Works 3 times out of 3 over Wi-Fi, with no cable and no new pairing code |
| "Pasted from your clipboard" message | Shown once per read. The app is named "Shell" |

## Reboot timing

| Reboot | Connection | Helper ready, relative to unlock |
|---|---|---|
| 1 | `adb connect` issued by the Mac | about 6 s after |
| 2 | adb reconnected by itself | about 2 s before |
| 3 | adb reconnected by itself | about 25 s before (the phone was left locked on purpose) |

In the third run the same process, started before the first unlock, read a copy made after it.

## How it works

- A small jar is started with `app_process` and runs as the shell user (uid 2000), using the package name `com.android.shell`.
- It calls the hidden `android.content.IClipboard` interface by reflection. This is not a public API and may break with any Android update.
- Android sends two change events per copy. The helper compares the timestamp from `getPrimaryClipDescription`, which carries no content, and reads the clipboard only when it is new: one read, one message.
- An image arrives as a `content://` URI. The probe read it with the `content read` shell command.
- Port 5555 stayed closed. Wireless debugging must be on and the network marked as trusted.

The message can only be hidden with the system-wide setting "Show clipboard access". PocketSpan must not change it.
