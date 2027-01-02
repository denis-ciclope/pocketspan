# PocketSpan

[Русский](README.ru.md)

Copy on your Mac, paste on your Android phone, and the other way round. The two devices talk directly over your Wi-Fi. There is no account and no server in between.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-en-dark.png">
  <img src="docs/images/panel-en-light.png" width="301" alt="The PocketSpan panel in the Mac menu bar: connected to a Pixel 9, a button that sends the clipboard, and two switches">
</picture>

This is version 0.1. I use it with a Pixel 9 and an M1 MacBook on macOS 15, and have not tried it on anything else. [Download it here](https://github.com/denis-ciclope/pocketspan/releases/latest).

## What it does

**Mac to phone.** Press ⌘C and the text or picture is on the phone's clipboard. Picture files copied in Finder work too. HEIC photos arrive as JPEG, because many Android apps cannot paste HEIC.

**Phone to Mac.** Android does not let apps read the clipboard in the background, so there are three ways:

- Share a picture from any app and choose PocketSpan. It lands on the Mac's clipboard.
- Type or paste text into the PocketSpan app and press *Send to Mac*.
- Turn on *Extended clipboard*, and whatever you copy on the phone appears on the Mac by itself. It needs some setup, [described below](#extended-clipboard).

Text can be up to 1 MB and a picture up to 20 MB.

## Before you use it

- **Do not rely on it with passwords.** Copies that a password manager marks as hidden are not sent automatically, but not every app marks them: many browser extensions do not, and neither does text you select and copy yourself. If you send a marked copy with the *Send clipboard to phone* button, it stays marked as hidden on the phone and is cleared after a minute. The phone's keyboard may still keep it in its own clipboard history: Gboard does, and PocketSpan cannot remove it from there. You can delete it in the keyboard or turn its clipboard history off. Turn the *Clipboard* switch off when you need to be sure.
- If you copy several files in Finder, only the first picture is sent. Other kinds of files are not sent at all.
- One phone is paired with one Mac at a time.
- PocketSpan opens by itself when you log in to the Mac, and on the phone after a restart, once you unlock it. You can turn it off on the Mac with the *Open at login* switch. If you force-stop the app on the phone, open it once yourself.
- Extended clipboard reconnects after the Mac has been asleep, but that part is new and has had little testing.

If you need files, notifications and remote control as well, [KDE Connect](https://kdeconnect.kde.org/) does far more than this.

## Install

You need macOS 14 or newer, Android 14 or newer with Google Play services, and both devices on the same Wi-Fi.

1. On the Mac, download `PocketSpan-…-mac.zip` from the [latest release](https://github.com/denis-ciclope/pocketspan/releases/latest), unpack it and move PocketSpan to Applications.
2. Open it. macOS will refuse, because the app is not registered with Apple. Go to *System Settings → Privacy & Security*, scroll down, press *Open Anyway* and confirm. This is needed once. A phone icon appears in the menu bar. Allow access to the local network if macOS asks.
3. On the phone, download `PocketSpan-…-android.apk` from the same page and open it. Android will ask you to allow installing apps from your browser.
4. On the Mac, click the icon and choose *Connect a phone…* to get a QR code.
5. Open PocketSpan on the phone, tap *Scan code* and point it at the screen. The code is valid for two minutes.

Google is [tightening the rules](https://developer.android.com/developer-verification/guides) for apps from developers who have not registered with it, and I have not. If your phone refuses to install the APK, install it from a computer with `adb install`.

You can also [build both apps yourself](CONTRIBUTING.md#building).

## Extended clipboard

This part goes around the Android restriction. The Mac uses `adb`, Android's developer tool, to start a small helper on the phone that reads the clipboard. It is off by default, and an Android update may break it.

1. Install `adb` on the Mac. With Homebrew it is `brew install android-platform-tools`.
2. On the phone, open *Developer options → Wireless debugging* and turn it on. Only do this on a network you trust.
3. Tap *Pair device with pairing code*, and on the Mac run `adb pair` with the address and the code shown on the phone.
4. Turn on *Extended clipboard* in the PocketSpan panel. After a few seconds it should say *Working*.

Android shows a "pasted from your clipboard" message, with the app named Shell, each time the helper reads something. The helper skips copies that are marked as sensitive.

## How it is protected

The connection uses TLS 1.3, and each device accepts only the other's certificate, which it remembers from pairing. The secret in the QR code works once. Keys are kept in Keychain and in Android Keystore, and what you copy is never written to a log. The details are in the [protocol description](docs/PROTOCOL.md).

## Code

The Mac app is written in Swift and the Android app in Kotlin. Both are checked against the same [example messages](test-vectors), and the tests connect the real phone code to the real Mac code.

- [How it is put together](docs/ARCHITECTURE.md)
- [Protocol](docs/PROTOCOL.md)
- [Adding a feature](docs/ADDING_MODULE.md)
- [What we learned about reading the clipboard through adb](docs/clipboard-helper-probe.md)
- [Building, testing and sending changes](CONTRIBUTING.md)
- [Changelog](CHANGELOG.md)

## License

[Apache License 2.0](LICENSE). You may use, change and share the code, also in your own products, as long as you keep the license and the copyright notices.
