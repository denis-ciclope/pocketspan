import AppKit
import Testing
@testable import PocketSpan
@testable import PocketSpanCore

/// Uses clipboards of its own, never the one the person works with. All passwords here are made up.
@MainActor
struct SecretTests {
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private func pause(_ s: Double) async throws { try await Task.sleep(for: .seconds(s)) }

    @Test func markedCopiesAreNotSentByThemselves() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let mac = MacClipboard(board: board)
        var sent: [Clip] = [], secrets = 0
        mac.onCopy = { sent.append($0) }
        mac.onSecret = { secrets += 1 }

        board.clearContents()
        board.setString("made-up-password", forType: .string)
        board.setString("", forType: Self.concealed)
        try await pause(1.2)
        #expect(sent.isEmpty)
        #expect(secrets == 1)
        #expect(mac.isSecret)

        board.clearContents()
        board.setString("plain", forType: .string)
        try await pause(1.2)
        #expect(sent == [.text("plain")])
        #expect(!mac.isSecret)
    }

    @Test func receivedSecretIsMarkedAndCleared() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let mac = MacClipboard(board: board, secretLife: 1)
        mac.write(.text("made-up-password"), sensitive: true)
        #expect(board.string(forType: .string) == "made-up-password")
        #expect(mac.isSecret)
        try await pause(2)
        #expect(board.string(forType: .string) == nil)

        mac.write(.text("plain"), sensitive: false)
        #expect(!mac.isSecret)
        try await pause(2)
        #expect(board.string(forType: .string) == "plain")
    }

    @Test func newerCopyIsNotCleared() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let mac = MacClipboard(board: board, secretLife: 1)
        mac.write(.text("made-up-password"), sensitive: true)
        board.clearContents()
        board.setString("newer", forType: .string)
        try await pause(2)
        #expect(board.string(forType: .string) == "newer")
    }
}
