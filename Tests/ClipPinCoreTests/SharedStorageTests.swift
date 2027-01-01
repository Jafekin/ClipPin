import Testing
@testable import ClipPinCore

struct SharedStorageTests {
    @Test("Code outside the app stops instead of opening the user's history")
    func noDefaultFolder() async throws {
        try #require(ClipPinStorage.sharedDirectoryURL == nil)
        await #expect(processExitsWith: .failure) { _ = ClipPinStorage.shared }
    }
}
