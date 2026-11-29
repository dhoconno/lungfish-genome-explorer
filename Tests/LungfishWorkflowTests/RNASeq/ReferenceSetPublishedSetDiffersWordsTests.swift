// ReferenceSetPublishedSetDiffersWordsTests.swift - The words of a damaged published set
// (sweep 2026-11-28 lane M5, REFSET-PUBLISHED-SET-DIFFERS-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishIO
import XCTest
@testable import LungfishWorkflow

/// A published set that differs from its manifest says which folder to move to the Trash and then to build the set again.
/// A build meets the same refusal while the folder is there, and no command removes a set, so "Build it again or remove
/// it" gave a person nothing to do.
final class ReferenceSetPublishedSetDiffersWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("refset-differs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A built set and a copy of it under `name` beside it, which one test damages.
    private func builtSetAndCopy(_ name: String) async throws -> (set: ReferenceSetOutcome, copy: URL) {
        let (set, _, _) = try await ReferenceSetMitoFixture.build(.lge, root: root, deriver: StandInTranscriptDeriver())
        let copy = root.appendingPathComponent("damaged-\(name)", isDirectory: true)
        try FileManager.default.copyItem(at: set.url, to: copy)
        return (set, copy)
    }

    private func owner() -> ReferenceSetOwner {
        ReferenceSetOwner(storageRoot: root, deriver: StandInTranscriptDeriver(), provenanceWriter: ProvenanceWriter(signingProvider: nil))
    }

    /// The set's id and file in the words, then the one folder to move to the Trash, and no removal no command offers.
    private func assertSaysToTrash(_ error: Error, id: String, file: String, folder: URL, line: UInt = #line) {
        let words = error.localizedDescription
        XCTAssertTrue(words.contains(id), words, line: line)
        XCTAssertTrue(words.contains(file), words, line: line)
        XCTAssertTrue(words.contains(folder.path), "the words name no folder: \(words)", line: line)
        XCTAssertTrue(words.contains("Trash"), words, line: line)
        XCTAssertTrue(words.contains("build the set again"), words, line: line)
        XCTAssertFalse(words.contains("Build it again or remove it"), words, line: line)
    }

    func testASetWhoseManifestNamesAnotherIDSaysWhichFolderToTrash() async throws {
        let (set, copy) = try await builtSetAndCopy("id")
        var manifest = try ReferenceSetManifest.load(from: copy)
        manifest.id = "another-set-0123456789ab"
        try manifest.encoded().write(to: copy.appendingPathComponent(ReferenceSetManifest.filename))
        XCTAssertThrowsError(try owner().settled(copy, id: set.manifest.id)) { error in
            assertSaysToTrash(error, id: set.manifest.id, file: ReferenceSetManifest.filename, folder: copy)
        }
    }

    func testASetMissingAFileItNamesSaysWhichFolderToTrash() async throws {
        let (set, copy) = try await builtSetAndCopy("missing")
        try FileManager.default.removeItem(at: copy.appendingPathComponent("derived/genes.tsv"))
        XCTAssertThrowsError(try owner().settled(copy, id: set.manifest.id)) { error in
            assertSaysToTrash(error, id: set.manifest.id, file: "derived/genes.tsv", folder: copy)
        }
    }

    func testASetWhoseDerivedFileChangedSizeSaysWhichFolderToTrash() async throws {
        let (set, copy) = try await builtSetAndCopy("size")
        try Data("replaced\n".utf8).write(to: copy.appendingPathComponent("derived/transcripts.tsv"))
        XCTAssertThrowsError(try owner().settled(copy, id: set.manifest.id)) { error in
            assertSaysToTrash(error, id: set.manifest.id, file: "derived/transcripts.tsv", folder: copy)
        }
    }
}
