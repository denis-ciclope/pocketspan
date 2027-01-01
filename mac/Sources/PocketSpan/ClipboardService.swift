import AppKit
import PocketSpanCore

/// Reads and writes the Mac clipboard and notices when something new is copied.
@MainActor
final class MacClipboard {
    /// Called when the user copies something. Not called for what PocketSpan itself puts on the clipboard.
    var onCopy: ((Clip) -> Void)?

    private let board = NSPasteboard.general
    private var seen: Int
    private var timer: Timer?
    private var lazyTiff: TiffProvider?

    private static let hidden = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword"]
        .map(NSPasteboard.PasteboardType.init(rawValue:))
    private static let types: [String: NSPasteboard.PasteboardType] = [
        "image/png": .png, "image/jpeg": .init("public.jpeg"), "image/webp": .init("org.webmproject.webp"),
        "image/gif": .init("com.compuserve.gif"),
    ]

    init() {
        seen = board.changeCount
        // macOS has no notification for this. Reading the counter costs next to nothing.
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func check() {
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        // Password managers mark what they copy.
        guard board.availableType(from: Self.hidden) == nil else { return }
        let mine = seen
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

    func write(_ clip: Clip) {
        board.clearContents()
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
