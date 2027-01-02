import Foundation
import Testing
@testable import PocketSpan

/// Never touches the real login items.
struct LoginItemTests {
    private struct Failure: Error {}

    @Test func isTurnedOnByItselfOnlyOnce() throws {
        let name = "pocketspan-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let app = URL(fileURLWithPath: "/Applications/PocketSpan.app")
        var calls = 0

        LoginItem.setUpOnce(defaults, app: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1/d/PocketSpan.app")) { calls += 1 }
        #expect(calls == 0)
        LoginItem.setUpOnce(defaults, app: app) { calls += 1; throw Failure() }
        #expect(calls == 1)
        // It failed, so the next launch tries again.
        LoginItem.setUpOnce(defaults, app: app) { calls += 1 }
        #expect(calls == 2)
        LoginItem.setUpOnce(defaults, app: app) { calls += 1 }
        #expect(calls == 2)
    }
}
