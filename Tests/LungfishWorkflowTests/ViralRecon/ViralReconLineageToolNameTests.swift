// ViralReconLineageToolNameTests.swift - A lineage table's tool is read from the part of its name LGE writes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X4-4, row VIRALRECON-LINEAGE-FILE-NAME-CLASH (md:45). A sample whose name holds
// "pangolin", "nextclade", "freyja" or "demix" kept its Nextclade copy under a name that read as another tool, so the
// Inspector labelled it "Freyja Variant Mix". The tool is read from the token LGE writes before the extension
// (`S1.nextclade.csv`), never from the sample's part of the name.

import XCTest
@testable import LungfishWorkflow

final class ViralReconLineageToolNameTests: XCTestCase {
    private var root: URL!
    private let consensusRoot = "variants/ivar/consensus/bcftools"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vr-lineage-name-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func flatFolder(_ name: String) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // The row's own red test. The copy ingest makes of sample `freyja1`'s Nextclade table reads as Nextclade.
    func testASampleNamedFreyja1KeepsANextcladeCopyThatReadsNextclade() throws {
        let source = root.appendingPathComponent("\(consensusRoot)/nextclade/freyja1.csv")
        let tool = try XCTUnwrap(ViralReconLineageTool.classify(source), "the folder says Nextclade")
        XCTAssertEqual(tool, .nextclade)

        let copy = try flatFolder("lineage").appendingPathComponent(tool.qualifiedFileName(for: source))
        try Data("seqName;clade;qc.overallStatus\nfreyja1;21K;good\n".utf8).write(to: copy)

        XCTAssertEqual(ViralReconLineageTool.classify(copy), .nextclade, copy.lastPathComponent)
    }

    // Every tool's table of a sample named for any tool, and for a dotted sample, keeps its own tool once copied flat.
    func testASampleNamedForALineageToolKeepsEachTablesOwnTool() throws {
        let flat = try flatFolder("lineage-all")
        var misread: [String] = []
        for sample in ["pangolin1", "nextclade1", "freyja1", "demix1", "S1.pangolin", "S1.freyja"] {
            let tables: [(tool: ViralReconLineageTool, source: String, header: String)] = [
                (.pangolin, "\(consensusRoot)/pangolin/\(sample).pangolin.csv", "taxon,lineage,conflict\n\(sample),B.1,0.0\n"),
                (.nextclade, "\(consensusRoot)/nextclade/\(sample).csv", "seqName;clade;qc.overallStatus\n\(sample);21K;good\n"),
                (.freyja, "variants/freyja/demix/\(sample).tsv", "\tsummarized\n\(sample)\t[('Omicron', 1.0)]\n"),
            ]
            for table in tables {
                let source = root.appendingPathComponent(table.source)
                XCTAssertEqual(ViralReconLineageTool.classify(source), table.tool, "\(table.source) by its folder")
                let copy = flat.appendingPathComponent(table.tool.qualifiedFileName(for: source))
                try Data(table.header.utf8).write(to: copy)
                let read = ViralReconLineageTool.classify(copy)
                if read != table.tool {
                    misread.append("\(copy.lastPathComponent) reads as \(read.map(\.rawValue) ?? "nothing"), not \(table.tool.rawValue)")
                }
            }
        }
        XCTAssertEqual(misread, [], "each flat copy reads as the tool that wrote it")
    }

    // A bundle an older version ingested holds Nextclade's table under the bare sample name, so only its header says.
    func testABareCopyFromAnOlderVersionReadsByItsHeaderWhateverTheSampleIsCalled() throws {
        let flat = try flatFolder("older-lineage")
        for sample in ["pangolin1", "nextclade1", "freyja1", "demix1"] {
            let bare = flat.appendingPathComponent("\(sample).csv")
            try Data("seqName;clade;qc.overallStatus\n\(sample);21K;good\n".utf8).write(to: bare)
            XCTAssertEqual(ViralReconLineageTool.classify(bare), .nextclade, sample)
        }
    }

    // The names that already said their tool still do, and the sample's part never does.
    func testTheTokenBeforeTheExtensionNamesTheToolAndTheSamplesPartDoesNot() {
        let cases: [(String, ViralReconLineageTool?)] = [
            ("S1.pangolin.csv", .pangolin), ("S1.nextclade.csv", .nextclade), ("S1.freyja.tsv", .freyja),
            ("S1.demix.tsv", .freyja), ("S1.1.pangolin.csv", .pangolin), ("S1.pangolin.nextclade.csv", .nextclade),
            ("S1.csv", nil), ("S1.1.tsv", nil), ("freyja1.csv", nil), ("demix_S1.tsv", nil), ("nextclade.csv", nil),
        ]
        for (name, tool) in cases {
            XCTAssertEqual(ViralReconLineageTool.fromFileName(URL(fileURLWithPath: "/x/\(name)")), tool, name)
        }

        let nextclade = ViralReconLineageTool.nextclade
        XCTAssertEqual(nextclade.qualifiedFileName(for: URL(fileURLWithPath: "/x/freyja1.csv")), "freyja1.nextclade.csv")
        XCTAssertEqual(nextclade.qualifiedFileName(for: URL(fileURLWithPath: "/x/S1.pangolin.csv")), "S1.pangolin.nextclade.csv")
        XCTAssertEqual(nextclade.qualifiedFileName(for: URL(fileURLWithPath: "/x/S1.csv")), "S1.nextclade.csv")
        XCTAssertEqual(ViralReconLineageTool.pangolin.qualifiedFileName(for: URL(fileURLWithPath: "/x/S1.pangolin.csv")), "S1.pangolin.csv")
        XCTAssertEqual(ViralReconLineageTool.freyja.qualifiedFileName(for: URL(fileURLWithPath: "/x/S1.demix.tsv")), "S1.demix.tsv")
    }
}
