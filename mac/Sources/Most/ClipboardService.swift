import AppKit

enum Clipboard {
    static func read() -> String? { NSPasteboard.general.string(forType: .string) }

    static func write(_ text: String) {
        let p = NSPasteboard.general
        p.clearContents()
        p.setString(text, forType: .string)
    }
}
