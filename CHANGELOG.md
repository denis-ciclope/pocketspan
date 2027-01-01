# Changelog

## 0.1.0 (not released yet)

The first version that works.

- Pairing with a QR code that works once, and a TLS 1.3 connection in which both sides check each other.
- Text and pictures copied on the Mac go to the phone by themselves, including picture files copied in Finder. HEIC and TIFF are converted to JPEG or PNG.
- Pictures can be sent to the Mac from the Android share menu, and text from the app.
- Extended clipboard, off by default: what is copied on the phone goes to the Mac by itself, through a helper started with adb. PocketSpan runs its own adb service and restarts it after the Mac wakes up.
- The phone finds the Mac on the network and reconnects on its own.
- English and Russian interface.
