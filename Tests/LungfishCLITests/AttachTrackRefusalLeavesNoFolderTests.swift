// AttachTrackRefusalLeavesNoFolderTests.swift - a refused attach leaves no annotations folder behind
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCLI
import LungfishCore
import LungfishIO
import LungfishTestSupport

/// REPEATED-NAME-REFUSAL-WORDS item e. The attach made `annotations/` before the repeated-name check
/// (`ReferenceBundleAnnotationImportService.swift:251-252`), so a refused attach left an empty folder in a
/// bundle that had none. The folder is now made only once the check has passed.
final class AttachTrackRefusalLeavesNoFolderTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "attach-track-refusal-folder")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testARefusedAttachLeavesNoAnnotationsFolder() async throws {
        let bundle = try makeBundle(names: ["seq1", "seq1"])
        let gff = root.appendingPathComponent("genes.gff3")
        try "##gff-version 3\nseq1\ttest\tgene\t1\t5\t.\t+\t.\tID=gene1;Name=gene1\n"
            .write(to: gff, atomically: true, encoding: .utf8)

        do {
            try await SequenceCommand.AttachTrack.parse([bundle.path, gff.path, "--quiet"]).execute(emit: { _ in })
            XCTFail("The attach to a bundle with two sequences named seq1 finished, and a refusal was expected")
        } catch {
            XCTAssertTrue(CLIFailureWords.describe(error).contains("two or more sequences named \"seq1\""), "\(error)")
        }

        let folder = bundle.appendingPathComponent("annotations", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "the refusal leaves no annotations folder")
    }

    /// A reference bundle as an earlier version left it, with one sequence for each entry of `names`.
    private func makeBundle(names: [String]) throws -> URL {
        let bundle = root.appendingPathComponent("Reference.lungfishref", isDirectory: true)
        let genome = bundle.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genome, withIntermediateDirectories: true)
        let sequence = "ACGTACGTAC"
        var fasta = ""
        var fai = ""
        var chromosomes: [ChromosomeInfo] = []
        for (index, name) in names.enumerated() {
            let header = ">\(name) record\(index + 1)\n"
            let offset = fasta.utf8.count + header.utf8.count
            fasta += header + sequence + "\n"
            fai += "\(name)\t\(sequence.count)\t\(offset)\t\(sequence.count)\t\(sequence.count + 1)\n"
            chromosomes.append(ChromosomeInfo(
                name: name, length: Int64(sequence.count), offset: Int64(offset),
                lineBases: sequence.count, lineWidth: sequence.count + 1
            ))
        }
        try fasta.write(to: genome.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8)
        try fai.write(to: genome.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        try BundleManifest(
            formatVersion: "1.0",
            name: "Reference",
            identifier: "org.lungfish.tests.refusal-folder",
            source: SourceInfo(organism: "Test organism", assembly: "test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(sequence.count * names.count),
                chromosomes: chromosomes
            )
        ).save(to: bundle)
        return bundle
    }
}
