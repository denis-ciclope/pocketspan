# Adding a module

A module is one feature with its own switch. Take `ClipboardModule` as the example: it exists in Kotlin and in Swift.

1. **Describe the messages** in [PROTOCOL.md](PROTOCOL.md). Names look like `battery.state`, where `battery` is the module name.
2. **Add examples** to `test-vectors/generate.py`, valid and broken ones, and run it.
3. **Write the Kotlin module** in `core-kotlin`. Implement `Module`:
   - `name`, `version`, `messages` and, if needed, `permissions`;
   - `connected` when both sides have it on, `disconnected` when that ends;
   - `receive` for its messages. Check every field, because the other side may be newer or broken.

   Anything that needs Android is passed in as a function, as `apply` is in `ClipboardModule`.
4. **Write the Swift module** in `mac/Sources/PocketSpanCore` in the same shape.
5. **Register it** in the `ModuleHost(...)` list in `LinkService.kt` and in `PocketSpanApp.swift`.
6. **Name it** in the translation files of both apps, in English and Russian.
7. **Test it**: read the examples in both languages, and add a case to `LinkTest`.

Raise the module's `version` when its messages change. `connected` receives the version of the other side, so a new module can still talk to an old one.

Never log message content.
