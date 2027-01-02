# Changelog

## 0.1.2 (2 January 2027)

- PocketSpan opens by itself at login on the Mac, with a switch in the panel. On the phone it starts after a restart, once the phone is unlocked, and after an update, if a Mac is paired.

## 0.1.1 (2 January 2027)

- A copy that a password manager marked as secret, when sent by hand from either device, stays hidden on the other device and is cleared after a minute. As before, it is never sent by itself, and now the Mac app says so.
- Both apps warn that the phone's keyboard may keep a sent password in its own clipboard history.
- The Mac app waits a moment before it reads a new copy, in case the mark is added after the text.

## 0.1.0 (2 January 2027)

The first version that works.

- Pairing with a QR code that works once, and a TLS 1.3 connection in which both sides check each other.
- Text and pictures copied on the Mac go to the phone by themselves, including picture files copied in Finder. HEIC and TIFF are converted to JPEG or PNG.
- Pictures can be sent to the Mac from the Android share menu, and text from the app.
- Extended clipboard, off by default: what is copied on the phone goes to the Mac by itself, through a helper started with adb. PocketSpan runs its own adb service and restarts it after the Mac wakes up.
- The phone finds the Mac on the network and reconnects on its own.
- English and Russian interface.
