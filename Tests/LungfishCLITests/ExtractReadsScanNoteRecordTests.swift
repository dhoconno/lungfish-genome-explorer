// ExtractReadsScanNoteRecordTests.swift - The scan notes a TaxTriage extraction hands back reach the command's record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishCLI

/// EXTRACT-CLI-RECORD-NO-SCAN-NOTE (X6-6B, review X6-6 R3 test b). The default tier, with no samtools: the one helper
/// that puts the resolver's scan notes in the command's record joins them as the app's records join them, under the
/// keys the app's records use, and adds nothing when there are no notes. The run itself is
/// `ExtractReadsCLIRecordScanNoteConformanceTests`.
final class ExtractReadsScanNoteRecordTests: XCTestCase {
    func testTheNotesGoUnderTheAppsKeysJoinedByASpace() {
        let resolved = ExtractReadsSubcommand.recordingScanNotes(
            ["A.", "B."], in: ["tool": ParameterValue.string("taxtriage")],
            key: ClassifierReadResolver.bamScanNoteResolvedKey, as: ParameterValue.string
        )
        XCTAssertEqual(resolved, ["tool": .string("taxtriage"), "bamScanNote": .string("A. B.")])

        let bundle = ExtractReadsSubcommand.recordingScanNotes(
            ["A.", "B."], in: ["strategy": "Classifier"], key: ClassifierReadResolver.bamScanNoteBundleKey, as: { $0 }
        )
        XCTAssertEqual(bundle, ["strategy": "Classifier", "classifierExtractionBAMScanNote": "A. B."])
    }

    func testNoNotesLeaveTheRecordAsItIs() {
        let parameters: [String: ParameterValue] = ["tool": .string("taxtriage")]
        XCTAssertEqual(
            ExtractReadsSubcommand.recordingScanNotes(
                [], in: parameters, key: ClassifierReadResolver.bamScanNoteResolvedKey, as: ParameterValue.string
            ),
            parameters
        )
        XCTAssertEqual(
            ExtractReadsSubcommand.recordingScanNotes(
                [], in: ["strategy": "Classifier"], key: ClassifierReadResolver.bamScanNoteBundleKey, as: { $0 }
            ),
            ["strategy": "Classifier"]
        )
        XCTAssertNil(ClassifierReadResolver.joinedScanNote([]))
    }

    /// A layout built without notes, as the Kraken 2 dispatch and `.singleEnd` build theirs, holds none.
    func testALayoutWithoutAScanHoldsNoNotes() {
        XCTAssertEqual(ClassifierExtractionLayout(pairingMode: .interleaved, roles: nil).scanNotes, [])
        XCTAssertEqual(ClassifierExtractionLayout.singleEnd.scanNotes, [])
        XCTAssertEqual(
            ClassifierExtractionLayout(pairingMode: .singleEnd, roles: nil, scanNotes: ["A."]).scanNotes, ["A."]
        )
    }
}
