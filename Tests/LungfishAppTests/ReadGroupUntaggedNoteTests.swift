// ReadGroupUntaggedNoteTests.swift - The read group list says what unchecking a group does to the reads that have none
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// READGROUP-UNCHECK-HIDES-UNTAGGED (S3). Unchecking one read group in the Inspector hides the reads that carry no read
// group as well, since the viewer keeps only the reads of the checked groups, as the consensus does. No word said so,
// and those reads cannot be shown alone. The list now says so under it while a group is unchecked.

import XCTest
@testable import LungfishApp

@MainActor
final class ReadGroupUntaggedNoteTests: XCTestCase {
    private func makeModel(selected: Set<String>) -> ReadStyleSectionViewModel {
        let model = ReadStyleSectionViewModel()
        model.readGroups = [
            ReadGroupEntry(id: "RG1", sample: "A", library: nil, platform: nil),
            ReadGroupEntry(id: "RG2", sample: "B", library: nil, platform: nil),
        ]
        model.selectedReadGroups = selected
        return model
    }

    func testAnUncheckedGroupSaysTheReadsWithNoGroupAreHiddenToo() {
        let model = makeModel(selected: ["RG1"])
        XCTAssertEqual(model.untaggedReadsNote, "Reads with no read group are hidden while any group is unchecked.")
    }

    func testNoNoteWhileEveryGroupIsChecked() {
        XCTAssertNil(makeModel(selected: []).untaggedReadsNote, "an empty selection is every group")
    }

    func testNoNoteForAFileWithNoReadGroups() {
        XCTAssertNil(ReadStyleSectionViewModel().untaggedReadsNote)
    }
}
