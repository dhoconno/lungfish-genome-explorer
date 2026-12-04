// GeneiousPartialImportTests.swift - a Geneious import that keeps some documents names the kinds it did not import
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishWorkflow
@testable import LungfishApp

/// GENEIOUS-PARTIAL-IMPORT-NO-DROPPED-KINDS. The app passes no flags, so an import that keeps a reference and drops an
/// alignment or a tree ended Completed with no warning. The import must add one warning that names each kind it did
/// not import with a count, so the Operations row ends Completed with Warnings.
final class GeneiousPartialImportTests: XCTestCase {
    private static let alignmentClass = "com.biomatters.geneious.publicapi.documents.sequence.DefaultAlignmentDocument"
    private static let treeClass = "com.biomatters.geneious.publicapi.documents.treedocument.DefaultTreeDocument"

    /// A source folder with `reference.fa` and one Geneious XML file for each class in `documentClasses`.
    private func makeSource(documentClasses: [String]) throws -> (project: URL, source: URL) {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try ">ref\nACGT\n".write(to: source.appendingPathComponent("reference.fa"), atomically: true, encoding: .utf8)
        for (index, documentClass) in documentClasses.enumerated() {
            try GeneiousRefusalFixtures.documentXML(documentClass: documentClass, name: "Doc\(index)")
                .write(to: source.appendingPathComponent("Doc\(index).geneious"), atomically: true, encoding: .utf8)
        }
        return (projectURL, source)
    }

    private let appOptions = GeneiousImportOptions(importStandaloneReferences: true, preserveUnsupportedArtifacts: false)

    func testAnImportThatKeepsAReferenceAndDropsAnAlignmentWarnsAndNamesTheKind() async throws {
        let (projectURL, source) = try makeSource(documentClasses: [Self.alignmentClass])

        let result = try await stageTestService()
            .importGeneiousExport(sourceURL: source, projectURL: projectURL, options: appOptions)

        XCTAssertEqual(result.nativeBundleURLs.count, 1, "The reference is still imported.")
        XCTAssertTrue(
            result.warnings.contains { $0.contains("DefaultAlignmentDocument") },
            "The warnings must name the kind the import did not keep: \(result.warnings)"
        )
        XCTAssertTrue(
            result.warnings.contains(
                "Lungfish did not import 1 Geneious document in this export, of these kinds: DefaultAlignmentDocument (1). "
                    + "Export them from Geneious in another format, such as FASTA for an alignment or Newick for a tree, "
                    + "and import that file."
            ),
            "\(result.warnings)"
        )
        let report = try String(contentsOf: result.reportURL, encoding: .utf8)
        XCTAssertTrue(report.contains("DefaultAlignmentDocument (1)"), "The import report lists the warning too.")
    }

    func testTheWarningCountsEachKindAndSaysDocumentsForMoreThanOne() async throws {
        let (projectURL, source) = try makeSource(
            documentClasses: [Self.treeClass, Self.alignmentClass, Self.alignmentClass]
        )

        let result = try await stageTestService()
            .importGeneiousExport(sourceURL: source, projectURL: projectURL, options: appOptions)

        let dropped = result.warnings.filter { $0.hasPrefix("Lungfish did not import") }
        XCTAssertEqual(
            dropped,
            [
                "Lungfish did not import 3 Geneious documents in this export, of these kinds: "
                    + "DefaultAlignmentDocument (2), DefaultTreeDocument (1). "
                    + "Export them from Geneious in another format, such as FASTA for an alignment or Newick for a tree, "
                    + "and import that file."
            ]
        )
    }

    /// With `--preserve-unsupported` every document has a destination, so none is named as not imported.
    func testPreservedDocumentsAreNotNamedAsNotImported() async throws {
        let (projectURL, source) = try makeSource(documentClasses: [Self.alignmentClass])

        let result = try await stageTestService().importGeneiousExport(
            sourceURL: source,
            projectURL: projectURL,
            options: GeneiousImportOptions(importStandaloneReferences: true, preserveUnsupportedArtifacts: true)
        )

        XCTAssertEqual(result.preservedArtifactURLs.count, 1)
        XCTAssertFalse(result.warnings.contains { $0.hasPrefix("Lungfish did not import") }, "\(result.warnings)")
    }

    /// An import that drops nothing adds no such warning.
    func testAnImportOfOnlyAReferenceAddsNoWarning() async throws {
        let (projectURL, source) = try makeSource(documentClasses: [])

        let result = try await stageTestService()
            .importGeneiousExport(sourceURL: source, projectURL: projectURL, options: appOptions)

        XCTAssertFalse(result.warnings.contains { $0.hasPrefix("Lungfish did not import") }, "\(result.warnings)")
    }
}
