import AppKit
import PocketSpanCore

/// Reads and writes the Mac clipboard and notices when something new is copied.
@MainActor
final class MacClipboard {
    /// Called when the user copies something. Not called for what PocketSpan itself puts on the clipboard.
    var onCopy: ((Clip) -> Void)?
    /// Called instead of `onCopy` for what the copying app marked as secret.
    var onSecret: (() -> Void)?

    private let board: NSPasteboard
    private let secretLife: TimeInterval
    /// The counter value of the received secret that still has to be cleared.
    private var secret: Int?
    private var seen: Int
    private var timer: Timer?
    private var lazyTiff: TiffProvider?

    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let hidden = [concealed.rawValue, "org.nspasteboard.TransientType", "com.agilebits.onepassword"]
        .map(NSPasteboard.PasteboardType.init(rawValue:))
    private static let types: [String: NSPasteboard.PasteboardType] = [
        "image/png": .png, "image/jpeg": .init("public.jpeg"), "image/webp": .init("org.webmproject.webp"),
        "image/gif": .init("com.compuserve.gif"),
    ]

    init(board: NSPasteboard = .general, secretLife: TimeInterval = 60) {
        self.board = board
        self.secretLife = secretLife
        seen = board.changeCount
        // macOS has no notification for this. Reading the counter costs next to nothing.
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Password managers mark what they copy.
    var isSecret: Bool { board.availableType(from: Self.hidden) != nil }

    private func check() {
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        let mine = seen
        // The app may still be writing, and the mark may come after the text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated { self?.copied(mine) }
        }
    }

    private func copied(_ mine: Int) {
        // If it changed again, the next check takes care of it.
        guard seen == mine, board.changeCount == mine else { return }
        guard !isSecret else { onSecret?(); return }
        read { [weak self] clip in
            if let self, let clip, self.seen == mine { self.onCopy?(clip) }
        }
    }

    /// Gives nil if there is neither text nor a picture. Pictures may take a moment to convert.
    func read(_ done: @escaping @MainActor (Clip?) -> Void) {
        // Files copied in Finder also carry their name and icon, which is not what was copied.
        if board.availableType(from: [.fileURL]) != nil {
            let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            DispatchQueue.global(qos: .userInitiated).async {
                let clip = files.first(where: ImageFile.isImage).flatMap(ImageFile.read)
                DispatchQueue.main.async { done(clip) }
            }
            return
        }
        if let s = board.string(forType: .string), !s.isEmpty { return done(.text(s)) }
        for mime in ["image/jpeg", "image/png", "image/gif"] {
            if let d = board.data(forType: Self.types[mime]!) { return done(.image(mime: mime, data: d)) }
        }
        guard let tiff = board.data(forType: .tiff) else { return done(nil) }
        DispatchQueue.global(qos: .userInitiated).async {
            let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
            DispatchQueue.main.async { done(png.map { .image(mime: "image/png", data: $0) }) }
        }
    }

    /// A secret is marked for clipboard managers, stays on this Mac and is cleared after a minute.
    func write(_ clip: Clip, sensitive: Bool) {
        board.prepareForNewContents(with: sensitive ? .currentHostOnly : [])
        lazyTiff = nil
        switch clip {
        case .text(let s): board.setString(s, forType: .string)
        case .image(let mime, let data):
            let item = NSPasteboardItem()
            if let type = Self.types[mime] { item.setData(data, forType: type) }
            // Many apps only paste TIFF. It is large, so it is made when somebody asks for it.
            let p = TiffProvider(data)
            lazyTiff = p
            item.setDataProvider(p, forTypes: [.tiff])
            board.writeObjects([item])
        }
        if sensitive {
            board.addTypes([Self.concealed], owner: nil)
            board.setData(Data(), forType: Self.concealed)
        }
        seen = board.changeCount
        secret = sensitive ? seen : nil
        guard let mine = secret else { return }
        // Wall time also counts while the Mac sleeps.
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + secretLife) { [weak self] in
            MainActor.assumeIsolated { if let self, self.secret == mine { self.clearSecret() } }
        }
    }

    /// Does nothing if something else was copied since.
    func clearSecret() {
        defer { secret = nil }
        guard let secret, board.changeCount == secret else { return }
        board.clearContents()
        lazyTiff = nil
        seen = board.changeCount
    }
}

private final class TiffProvider: NSObject, NSPasteboardItemDataProvider {
    private let data: Data
    init(_ d: Data) { data = d }
    func pasteboard(_ p: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if let t = NSImage(data: data)?.tiffRepresentation { item.setData(t, forType: type) }
    }
}
