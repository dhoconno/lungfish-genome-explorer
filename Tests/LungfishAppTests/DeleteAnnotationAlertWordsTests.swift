// DeleteAnnotationAlertWordsTests.swift - The delete alert of a drawer row names the gene (ANNOTATION-DELETE-ALERT-NAMES-NO-GENE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp

/// The Delete Annotation? alert on a drawer row read "1 annotation", so a person who pressed it on a gene row could not
/// read which gene it would remove. The viewer's own alert names the annotation. One row is named and several are counted.
@MainActor
final class DeleteAnnotationAlertWordsTests: XCTestCase {
    func testOneRowNamesItsGene() {
        XCTAssertEqual(
            ViewerViewController.deleteAnnotationsDetail(names: ["nrdA"]),
            "This will permanently remove \"nrdA\" from the reference bundle. Empty annotation tracks will also be removed.")
    }

    /// The control. Several rows are counted, and a row with no name has none to read, so it is counted too.
    func testSeveralRowsAndANamelessRowAreCounted() {
        XCTAssertEqual(
            ViewerViewController.deleteAnnotationsDetail(names: ["nrdA", "nrdB", "nrdC"]),
            "This will permanently remove 3 annotations from the reference bundle. Empty annotation tracks will also be removed.")
        XCTAssertEqual(
            ViewerViewController.deleteAnnotationsDetail(names: [""]),
            "This will permanently remove 1 annotation from the reference bundle. Empty annotation tracks will also be removed.")
    }
}
