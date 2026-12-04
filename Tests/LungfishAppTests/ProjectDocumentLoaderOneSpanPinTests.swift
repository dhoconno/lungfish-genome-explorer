// ProjectDocumentLoaderOneSpanPinTests.swift - probe PROJECT-DOCUMENT-SPLICED-CDS-ONE-INTERVAL of lane PA1
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishApp

/// Probe PROJECT-DOCUMENT-SPLICED-CDS-ONE-INTERVAL (backlog zero 2026-11-29, lane PA1), a pin: not reproduced.
///
/// `ProjectDocumentLoader` and `ProjectHydrationWorker` rebuild each annotation of a native project as one interval,
/// because the project store keeps one row a feature with one start and one end (`ProjectStore`'s `annotations` table)
/// and its one writer, `ProjectFile.addAnnotation(to:type:name:range:...)`, takes one range. No route in `Sources`
/// calls that writer, so no spliced CDS reaches a project document, and a row the store does hold loads as exactly its
/// stored span and strand. A spliced feature lives in a reference bundle's annotation database, whose BED12 blocks
/// `AnnotationDatabaseRecord.toAnnotation()` reads back as parts.
@MainActor
final class ProjectDocumentLoaderOneSpanPinTests: XCTestCase {
    func testAStoredProjectAnnotationLoadsAsItsOneStoredSpanAndStrand() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OneSpan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try ProjectFile.create(at: root.appendingPathComponent("one-span.lungfish"), name: "One span")
        let sequenceID = try project.addSequence(Sequence(name: "invented", alphabet: .dna, bases: "ATGAAACCCGGGTTTTAA"))
        try project.addAnnotation(to: sequenceID, type: "CDS", name: "cds1", range: 3..<15, strand: "-")
        try project.save()

        let documents = try ProjectDocumentLoader.loadSequences(from: project)
        XCTAssertEqual(documents.count, 1)
        let annotations = try XCTUnwrap(documents.first?.annotations)
        XCTAssertEqual(annotations.count, 1)
        let cds = try XCTUnwrap(annotations.first)
        XCTAssertEqual(cds.type, .cds)
        XCTAssertEqual(cds.intervals.map { [$0.start, $0.end] }, [[3, 15]])
        XCTAssertEqual(cds.strand, .reverse)
    }
}
