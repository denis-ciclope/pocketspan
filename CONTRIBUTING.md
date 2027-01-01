# Contributing

Bug reports are welcome. Please say which phone, Android version and macOS version you have, and do not paste anything private from your clipboard. For a larger change, open an issue first so we can agree on it.

## Building

You need Apple's Command Line Tools with Swift 6 (the full Xcode is not necessary), JDK 17, and the Android SDK with `platform-tools`, platform `android-37.1` and build-tools `36.0.0`. Set `JAVA_HOME` and `ANDROID_HOME` to where they are. From the project folder:

```sh
mac/build.sh                                    # makes mac/dist/PocketSpan.app
(cd android && ./gradlew :app:installDebug)     # installs on a phone with USB debugging on
```

On the first run `mac/build.sh` makes its own signing certificate, kept in `~/Library/Application Support/PocketSpan-dev`. An Android app you built is signed with a different key than the released one, so uninstall one before installing the other.

## Tests

Build the Mac side first, because the phone tests start it:

```sh
cd mac
swift test
swift build --product pocketspan-testserver
cd ../android
POCKETSPAN_TESTSERVER=$PWD/../mac/.build/debug/pocketspan-testserver ./gradlew :core:test
```

Without `POCKETSPAN_TESTSERVER` the tests that connect the two sides are skipped.

## Changing messages

The Swift and Kotlin code have to agree. Update [PROTOCOL.md](docs/PROTOCOL.md), add examples to `test-vectors/generate.py` and run it. [ADDING_MODULE.md](docs/ADDING_MODULE.md) goes through a whole feature.

Text that people see goes into the translation files, in English and Russian. Code and comments are in English.
