# Architecture

```mermaid
flowchart LR
  subgraph Phone
    UI1[Screen] --> S[LinkService]
    S --> H1[ModuleHost]
    H1 --> M1[ClipboardModule]
    S --> C[Connection]
  end
  subgraph Mac
    P[LinkServer] --> H2[ModuleHost]
    H2 --> M2[ClipboardModule]
    UI2[Menu bar panel] --> P
  end
  C <-->|TLS 1.3, both sides pinned| P
```

| Folder | What is inside |
|---|---|
| `core-kotlin/` | Protocol, secure connection, module host and modules in plain Kotlin. Nothing from Android, so a Windows app can use it later |
| `android/` | The app: screen, background service, Android Keystore, discovery |
| `mac/Sources/PocketSpanCore` | The same protocol and modules in Swift, plus the server and Keychain |
| `mac/Sources/PocketSpan` | The menu bar app |
| `mac/Sources/pocketspan-testserver` | The Mac side without a window, for tests only |
| `clipboard-helper/` | Optional: the small program that reads the phone's clipboard, started by the Mac through adb |
| `test-vectors/` | Examples that both languages have to read the same way |

## Automatic clipboard

- **Mac to phone.** The Mac checks the clipboard counter 2–3 times a second and sends new text and images through the `clipboard` module. Clips marked as secret by password managers are only sent by hand, with `sensitive` set. On the phone that is text sent from the app while the marked clip it was pasted from is still on the clipboard. The receiver marks such a clip as hidden and clears it after 60 seconds. Android does not let an app in the background see whether something else was copied since, so there the clipboard is cleared anyway, unless PocketSpan is on the screen. Of files copied in Finder the first picture is sent, other files are skipped. HEIC, TIFF and the like become JPEG, or PNG if transparent.
- **Phone to Mac.** Android does not let apps read the clipboard in the background. *Extended clipboard* is off by default and lives only on the Mac. The Mac finds the phone, copies the helper to it, and reads the helper's output through adb. The Mac app runs its own adb service on local port 47322, and restarts it after sleep or when it cannot reach a phone that the app itself can reach. The helper opens no port. If it is not available, everything else keeps working.
- **Share menu.** Android apps decide themselves what can be copied, so pictures can also be sent with *Share → PocketSpan*. `ShareActivity` reads the picture and `LinkService` sends it through the `clipboard` module, waiting up to 20 seconds for the Mac. This does not need *Extended clipboard*.
- **No loops.** The phone app labels what it puts on the clipboard, and the helper skips that label without reading the content. The Mac remembers the counter after its own writes.
- **Images** received by the phone are kept in memory and handed out by `ClipImageProvider`. They are not written to disk.

## Rules

- **One owner per state.** On the Mac everything about the connection and modules runs on one queue. On Android modules run on one worker thread, and a second thread connects and reads.
- **Modules do not know about the network.** They get messages and a `send` function. The host decides who is active and keeps an error in one module away from the others.
- **The phone always connects, the computer always listens.** The phone retries after 1, 2, 4 … 60 seconds, and at once when the network changes or the Mac is found.
- **Texts for people live in translation files** (`mac/Resources`, `android/app/src/main/res/values*`), not in code.

## Tests

`LinkTest` starts the real Mac server and connects to it with the real phone code. It covers pairing, strangers, expired and reused secrets, and turning a module off. `VectorTest` and the Swift tests check the shared examples.
