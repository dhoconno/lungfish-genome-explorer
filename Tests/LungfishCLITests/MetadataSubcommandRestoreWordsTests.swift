// MetadataSubcommandRestoreWordsTests.swift - The words `lungfish import metadata` prints after an import stops
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane W3A-17, METADATA-CLI-UNCHANGED-WORDS-BEFORE-RESTORE (S3). When the result's run record could not be
// read, the import printed "The result is unchanged" before the restore ran, so the words were false when the restore
// threw. The words now come after the restore returns, and a restore that throws names the metadata file left in place.
// A run-level test would need a restore that fails, and the snapshot has no seam for one, so the words are pinned here.

import XCTest
@testable import LungfishCLI

final class MetadataSubcommandRestoreWordsTests: XCTestCase {
    private let metadataURL = URL(fileURLWithPath: "/Data/Run.lungfish12s/metadata/sample_metadata.tsv")

    /// A restore that threw does not say the result is unchanged, and it names the metadata file.
    func testARestoreThatThrewDoesNotSayUnchangedAndNamesTheMetadataFile() {
        let words = MetadataSubcommand.stoppedImportWords(restored: false, metadataURL: metadataURL)

        XCTAssertFalse(words.lowercased().contains("unchanged"), words)
        XCTAssertTrue(words.contains(metadataURL.path), words)
        XCTAssertTrue(words.contains("sample_metadata_edits.json"), words)
        XCTAssertTrue(words.contains("before you use it"), words)
    }

    /// A restore that returned says the result is unchanged.
    func testARestoreThatReturnedSaysTheResultIsUnchanged() {
        XCTAssertEqual(
            MetadataSubcommand.stoppedImportWords(restored: true, metadataURL: metadataURL),
            "The result is unchanged."
        )
    }
}
