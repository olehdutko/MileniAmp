import XCTest
@testable import BandcampKit

final class CredentialStoreTests: XCTestCase {
    func testSaveLoadUpdateAndDeleteRoundTrip() throws {
        // A unique service keeps the test away from the user's real Bandcamp login.
        let store = KeychainCredentialStore(service: "org.mileniamp.bandcamp.tests.\(UUID().uuidString)")
        defer { store.delete() }
        XCTAssertNil(store.load())

        try store.save(.init(username: "user-a", password: "pass-a"))
        XCTAssertEqual(store.load(), .init(username: "user-a", password: "pass-a"))

        try store.save(.init(username: "user-b", password: "pass-b"))
        XCTAssertEqual(store.load(), .init(username: "user-b", password: "pass-b"), "saving again replaces the login")

        store.delete()
        XCTAssertNil(store.load())
    }
}
