import Foundation
import XCTest
@testable import LungfishApp

@MainActor
final class SRAArchiveReviewDraftStoreTests: XCTestCase {
    func testDraftSurvivesSwitchingSamples() {
        let store = SRAArchiveReviewDraftStore { _ in XCTFail("Unexpected failure") }
        let snapshot = UUID()
        let a = SRAArchiveReviewDraftStore.Key(bundle: URL(fileURLWithPath: "/a"), snapshot: snapshot)
        let b = SRAArchiveReviewDraftStore.Key(bundle: URL(fileURLWithPath: "/b"), snapshot: snapshot)
        let other = SRAArchiveReviewDraftStore.Key(bundle: a.bundle, snapshot: UUID())
        store[a].note = "first"
        store[a].author = "Reviewer"
        store[b].note = "second"
        store[other].correction = "older"
        XCTAssertEqual(store[a].note, "first")
        XCTAssertEqual(store[a].author, "Reviewer")
        XCTAssertEqual(store[b].note, "second")
        XCTAssertTrue(store[a].correction.isEmpty)
        XCTAssertEqual(store[other].correction, "older")
    }

    func testSaveFailureIsReportedAfterViewDismissal() async {
        var messages: [String] = []
        let store = SRAArchiveReviewDraftStore { messages.append($0) }
        let key = SRAArchiveReviewDraftStore.Key(bundle: URL(fileURLWithPath: "/sample"), snapshot: UUID())
        store[key].note = "keep"
        let saved = await store.save(key) { _ in throw CocoaError(.fileWriteNoPermission) }
        XCTAssertFalse(saved)
        XCTAssertTrue(messages.first?.contains("sample") == true)
        XCTAssertEqual(store[key].note, "keep")
        XCTAssertFalse(store.saving.contains(key))
        let retry = await store.save(key) { _ in store[key].note = "newer" }
        XCTAssertTrue(retry)
        XCTAssertEqual(store[key].note, "newer")
        let done = await store.save(key) { _ in }
        XCTAssertTrue(done)
        XCTAssertTrue(store[key].note.isEmpty)
    }
}
