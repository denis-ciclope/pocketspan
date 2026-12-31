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
| `test-vectors/` | Examples that both languages have to read the same way |

## Rules

- **One owner per state.** On the Mac everything about the connection and modules runs on one queue. On Android modules run on one worker thread, and a second thread connects and reads.
- **Modules do not know about the network.** They get messages and a `send` function. The host decides who is active and keeps an error in one module away from the others.
- **The phone always connects, the computer always listens.** The phone retries after 1, 2, 4 … 60 seconds, and at once when the network changes or the Mac is found.
- **Texts for people live in translation files** (`mac/Resources`, `android/app/src/main/res/values*`), not in code.

## Tests

`LinkTest` starts the real Mac server and connects to it with the real phone code. It covers pairing, strangers, expired and reused secrets, and turning a module off. `VectorTest` and the Swift tests check the shared examples.
