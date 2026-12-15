// ViralReconInspectorLineageRowTests.swift - The Inspector's lineage rows for a sample named for another tool
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X4-4, row VIRALRECON-LINEAGE-FILE-NAME-CLASH (md:45). A sample whose name holds
// "pangolin", "nextclade", "freyja" or "demix" kept its Nextclade copy under a name the Inspector read as another tool.

import XCTest
@testable import LungfishApp
@testable import LungfishWorkflow

final class ViralReconInspectorLineageRowTests: XCTestCase {
    private func makeBundle(lineage: [(name: String, content: String)]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vr-x44-\(UUID().uuidString)", isDirectory: true)
        let lineageDirectory = root.appendingPathComponent("lineage", isDirectory: true)
        try FileManager.default.createDirectory(at: lineageDirectory, withIntermediateDirectories: true)
        for file in lineage {
            try Data(file.content.utf8).write(to: lineageDirectory.appendingPathComponent(file.name))
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    // Sample `freyja1`'s Nextclade table kept a name the Inspector read as Freyja's, and so labelled it "Freyja Variant
    // Mix". Both the copy ingest now writes and the bare copy an older version wrote read as Nextclade.
    func testASampleNamedFreyja1HasANextcladeRowThatReadsNextclade() throws {
        let table = "seqName;clade;qc.overallStatus\nfreyja1;21K;good\n"
        let source = URL(fileURLWithPath: "/tmp/vr/variants/ivar/consensus/bcftools/nextclade/freyja1.csv")
        let copyName = try XCTUnwrap(ViralReconLineageTool.classify(source)).qualifiedFileName(for: source)
        let current = try makeBundle(lineage: [(copyName, table)])
        let older = try makeBundle(lineage: [("freyja1.csv", table)])

        for (bundle, name) in [(current, copyName), (older, "freyja1.csv")] {
            let labels = ViralReconDocumentStateBuilder.rows(forBundleAt: bundle).map(\.label)
            XCTAssertEqual(labels, ["Nextclade Clade"], "the bundle holding \(name)")
        }
    }

    // F-NCSV, walk W12 of 2026.12.3. Clicking the Nextclade Clade row showed "The table has inconsistent row lengths or
    // an unterminated quoted field." The row's file previews in the app, and the reader that preview uses
    // (`ReportPreview`) reads Nextclade's `;` table with one column a field.
    @MainActor func testTheNextcladeCladeRowOpensItsSemicolonTableInTheApp() throws {
        let table = "index;seqName;clade;substitutions;errors\n0;S1 MN908947.3;21K;C241T,C3037T,A23403G;\n"
        let bundle = try makeBundle(lineage: [("S1.nextclade.csv", table)])
        let row = try XCTUnwrap(ViralReconDocumentStateBuilder.rows(forBundleAt: bundle)
            .first { $0.label == "Nextclade Clade" })
        XCTAssertTrue(ViralReconDocumentSection.previewsInApp(row.fileURL))
        let loaded = try ReportTable(contentsOf: row.fileURL)
        XCTAssertEqual(loaded.headers, ["index", "seqName", "clade", "substitutions", "errors"])
        XCTAssertEqual(loaded.rows, [["0", "S1 MN908947.3", "21K", "C241T,C3037T,A23403G", ""]])
    }
}
