# PocketSpan protocol, version 2

The computer listens on a TCP port (usually 47321) and the phone connects to it.
Shared examples of valid and invalid data are in [test-vectors](../test-vectors). Every app has to agree with them.

## Encryption and identity

- TLS 1.3 only. Session resumption is off, so certificates are checked on every connection.
- Each side has its own self-signed certificate with a P-256 key. The private key stays in Keychain or Android Keystore.
- A **fingerprint** is the SHA-256 of the whole certificate in DER form.
- The phone accepts only the computer whose fingerprint it saved, or the one from the QR code while pairing.
- The computer requires a client certificate and accepts only the paired phone. While pairing is open it lets an unknown certificate in, but takes only `link.pair` from it.

## Pairing

The QR code contains:

    pocketspan://pair?v=2&h=<ip,ip>&p=<port>&f=<fingerprint>&s=<secret>&n=<name>

`f` and `s` are base64url without `=`. The secret is 32 random bytes. It lives for 120 seconds, works once, and is dropped after 5 wrong attempts.

1. The phone connects and compares the computer's fingerprint with the QR code. If it differs, the phone hangs up and the secret is never sent.
2. The phone sends `link.pair` with the secret.
3. The computer checks the secret, saves the phone's fingerprint, drops the secret and answers `link.paired`.

One phone is paired at a time. A new pairing replaces the old one.

## Frames

| Field | Size | Meaning |
|---|---|---|
| length | 4 bytes, big-endian | size of kind and content together |
| kind | 1 byte | 1 is a JSON message |
| content | length − 1 | UTF-8 JSON object with a string field `t` |

A frame is at most 4 MiB, or 4 KiB before authorization. A wrong length, an unknown kind or broken JSON closes the connection.

Files will not use this connection, so that a large video cannot delay text. Their format will be added together with the files module.

## Messages

`t` is `module.action`. The prefix `link` belongs to the connection itself.

| `t` | From | Fields | Meaning |
|---|---|---|---|
| `link.pair` | phone | `v`, `name`, `modules`, `secret` | pair |
| `link.hello` | phone | `v`, `name`, `modules` | connect when already paired |
| `link.paired`, `link.welcome` | computer | `v`, `name`, `modules` | accepted |
| `link.error` | computer | `code` | `version`, `bad_secret` or `not_paired`, then the connection closes |
| `link.modules` | both | `modules` | a module was turned on or off |
| `link.ping`, `link.pong` | phone, computer | | is the other side still there |

`v` is the sender's protocol version. A side refuses only versions older than the oldest one it supports (now 2). Newer versions are accepted.

`modules` lists what is turned on, with versions: `{"clipboard": 1}`. A module works only while both sides list it.

Unknown messages, unknown fields and messages of modules that are off are skipped.

The phone sends `link.ping` every 30 seconds. Silence of 75 seconds on the phone or 100 seconds on the computer ends the connection. A connection has 10 seconds to authorize.

### Module `clipboard`, version 1

| `t` | Fields | Meaning |
|---|---|---|
| `clipboard.set` | `id`, `text`, `sensitive` (optional, false) | put the text on the clipboard, at most 1 MiB in UTF-8 |
| `clipboard.ack` | `id` | the text is on the clipboard |

A field of the wrong type makes the whole message invalid, and it is skipped.

## Discovery

Bonjour service `_pocketspan._tcp`. The TXT record `id` holds the first 8 bytes of the computer's fingerprint in hex. This is only a hint about the address. TLS decides who it is. The fallback is the last working address and the addresses from the QR code.

## Privacy

Message content and the pairing secret never reach logs or the disk.
