#!/usr/bin/env python3
"""Writes the shared examples. Run it after changing the protocol, then run the tests of every app."""
import base64, json, pathlib, struct

here = pathlib.Path(__file__).parent

def save(name, data):
    (here / name).write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

def frame(body, kind=1):
    if not isinstance(body, bytes):
        body = json.dumps(body, ensure_ascii=False).encode()
    return struct.pack(">IB", len(body) + 1, kind) + body

def attached(message, data, json_size=None):
    body = json.dumps(message, ensure_ascii=False).encode()
    return frame(struct.pack(">I", len(body) if json_size is None else json_size) + body + data, kind=2)

frames = []
def good(name, message, raw=None, before_auth=False, data=None):
    frames.append(dict(name=name, hex=(raw or frame(message)).hex(), before_auth=before_auth, message=message,
                       data=None if data is None else data.hex()))
def bad(name, raw, before_auth=False):
    frames.append(dict(name=name, hex=raw.hex(), before_auth=before_auth, message=None))

good("hello with modules", {"t": "link.hello", "v": 2, "name": "Phone", "modules": {"clipboard": 1}}, before_auth=True)
good("ping", {"t": "link.ping"})
good("text with emoji, quotes and newlines", {"t": "clipboard.set", "id": "1", "text": "Привет 👋\n\"x\" \\ \t", "sensitive": True})
good("escaped characters", {"t": "clipboard.set", "id": "1", "text": "😀/é"},
     frame(b'{"t":"clipboard.set","id":"1","text":"\\ud83d\\ude00\\/\\u00e9"}'))
good("unknown message type is still a message", {"t": "future.thing", "x": [1, {"y": None}]})
good("unknown fields are kept", {"t": "link.pong", "later": True})
chunk = {"t": "clipboard.chunk", "id": "1"}
good("message with data", chunk, attached(chunk, b"\x00\xff\x01"), data=b"\x00\xff\x01")
good("message with empty data", chunk, attached(chunk, b""), data=b"")
bad("data frame shorter than its json", attached(chunk, b"", json_size=9999))
bad("data frame with a negative json size", attached(chunk, b"", json_size=0xffffffff))
bad("data frame without a json size", frame(b"\x00\x00", kind=2))
bad("zero length", bytes(4))
bad("length without content", struct.pack(">IB", 1, 1))
bad("length over the limit", b"\xff\xff\xff\xff\x01")
bad("too long before authorization", struct.pack(">IB", 4097, 1) + b" " * 4096, before_auth=True)
bad("unknown frame kind", frame(b"{}", kind=9))
bad("not json", frame(b"hello"))
bad("cut json", frame(b'{"t":"link.ping"'))
bad("text after json", frame(b'{"t":"link.ping"} x'))
bad("array instead of object", frame(b'["t"]'))
bad("no type", frame(b'{"a":1}'))
bad("type is a number", frame(b'{"t":1}'))
bad("invalid utf-8", frame(b'{"t":"\xff\xfe"}'))
save("frames.json", frames)

def clip(name, fields, ok):
    m = {"t": "clipboard.set", **fields}
    return dict(name=name, message=m, accepted=ok)
save("clipboard.json", [
    clip("plain", {"id": "a", "text": "hi", "sensitive": False}, {"id": "a", "text": "hi", "sensitive": False}),
    clip("secret", {"id": "a", "text": "hi", "sensitive": True}, {"id": "a", "text": "hi", "sensitive": True}),
    clip("sensitive left out", {"id": "a", "text": "hi"}, {"id": "a", "text": "hi", "sensitive": False}),
    clip("empty text", {"id": "a", "text": ""}, {"id": "a", "text": "", "sensitive": False}),
    clip("no id", {"text": "hi"}, None),
    clip("no text", {"id": "a"}, None),
    clip("text is a number", {"id": "a", "text": 5}, None),
    clip("sensitive is a string", {"id": "a", "text": "hi", "sensitive": "yes"}, None),
    clip("sensitive is a number", {"id": "a", "text": "hi", "sensitive": 1}, None),
])

def image(name, fields, ok):
    m = {"t": "clipboard.image", **fields}
    return dict(name=name, message=m, accepted=ok)
png = {"id": "a", "mime": "image/png", "size": 10}
save("clipboard-image.json", [
    image("png", png, {**png, "sensitive": False}),
    image("secret jpeg", {**png, "mime": "image/jpeg", "sensitive": True}, {**png, "mime": "image/jpeg", "sensitive": True}),
    image("largest", {**png, "size": 20971520}, {**png, "size": 20971520, "sensitive": False}),
    image("too large", {**png, "size": 20971521}, None),
    image("empty", {**png, "size": 0}, None),
    image("negative size", {**png, "size": -1}, None),
    image("size is a string", {**png, "size": "10"}, None),
    image("not an image", {**png, "mime": "text/html"}, None),
    image("svg can carry scripts", {**png, "mime": "image/svg+xml"}, None),
    image("no id", {"mime": "image/png", "size": 10}, None),
])

fp, secret = bytes(range(32)), bytes(range(224, 256))
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
F, S = b64(fp), b64(secret)
def offer(name, uri, ok=True, hosts=("192.0.2.1", "198.51.100.7"), title="Mac"):
    return dict(name=name, uri=uri, offer=dict(hosts=list(hosts), port=47321, fingerprint=fp.hex(),
                                              secret=secret.hex(), name=title) if ok else None)
ok = f"pocketspan://pair?v=2&h=192.0.2.1,198.51.100.7&p=47321&f={F}&s={S}&n="
save("offers.json", [
    offer("normal", ok + "Mac"),
    offer("name with spaces and Cyrillic", ok + "%D0%9C%D0%BE%D0%B9%20Mac", title="Мой Mac"),
    offer("web address", "https://example.com", False),
    offer("empty", "", False),
    offer("old protocol", (ok + "Mac").replace("v=2", "v=1"), False),
    offer("other scheme", (ok + "Mac").replace("pocketspan:", "other:"), False),
    offer("short fingerprint", (ok + "Mac").replace(F, "AAAA"), False),
    offer("bad port", (ok + "Mac").replace("47321", "70000"), False),
    offer("no secret", (ok + "Mac").replace(f"&s={S}", ""), False),
])
