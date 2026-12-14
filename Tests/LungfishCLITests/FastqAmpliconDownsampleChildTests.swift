// FastqAmpliconDownsampleChildTests.swift - Primer BED children through a stand-in aligner, and viral-recon on them
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

/// A stand-in minimap2: one SAM line per unit of the relabelled reads, from `line(unit)`.
private struct AmpliconStandInAligner: AmpliconSAMAligning {
    let line: @Sendable (Int) -> String

    func align(reference: URL, reads: [URL], preset: String, threads: Int, workingDirectory: URL,
               into assigner: AmpliconSAMAssigner) async throws -> (assigner: AmpliconSAMAssigner, step: AmpliconAlignerStep) {
        let text = try String(contentsOf: reads[0], encoding: .utf8)
        let units = text.split(separator: "\n", omittingEmptySubsequences: false).count / 4
        var assigner = assigner
        assigner.consume(Data(("@HD\tVN:1.6\n" + (0..<units).map(line).joined(separator: "\n") + "\n").utf8))
        assigner.finish()
        return (assigner, AmpliconAlignerStep(argv: ["minimap2", "-ax", preset, "--secondary=no"], exitStatus: 0,
                                              stderr: "", version: "2.28-r1209"))
    }
}

/// Plan Lane detail, row L2: viral-recon `resolveInputs` takes the Illumina child and the ONT child (Q-Q5, the child is
/// materialized), and the record and the manifest name minimap2 and its version.
final class FastqAmpliconDownsampleChildTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-child")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    private func fixture(_ relative: String) -> URL { URL(fileURLWithPath: AmpliconLeafHarness.fixture(relative)) }

    /// Copies `files` of a fixture set into a parent `.lungfishfastq` bundle and writes a child from it on the primer
    /// BED route, every unit placed on A41_001 (25 to 431).
    private func child(of set: String, files: [String], platform: AmpliconPlatform) async throws -> AmpliconDownsampleResult {
        let parent = folder.appendingPathComponent("\(set).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        var copies: [URL] = []
        for name in files {
            let copy = parent.appendingPathComponent(name)
            try FileManager.default.copyItem(at: fixture("\(set)/\(name)"), to: copy)
            copies.append(copy)
        }
        var options = AmpliconDownsampleOptions()
        options.cap = 50
        options.threads = 1
        options.platform = platform
        let output = folder.appendingPathComponent("\(set)-cap50.lungfishfastq", isDirectory: true)
        let reference = fixture("reference_MN908947.3.fasta")
        let scheme = try AmpliconPrimerScheme.load(bed: fixture("\(set)/primer.bed"), reference: reference)
        let stage = AmpliconPrimerBEDStage(
            scheme: scheme, reference: reference,
            aligner: AmpliconStandInAligner { "\($0)\t0\tMN908947.3\t26\t60\t406M\t*\t0\t0\t*\t*" }
        )
        let reads: AmpliconDownsampleInput.Reads = copies.count == 2 ? .paired(r1: copies[0], r2: copies[1]) : .single(copies[0])
        let request = AmpliconDownsampleRequest(input: AmpliconDownsampleInput(reads: reads, parentBundle: parent),
                                                output: output, options: options)
        return try await AmpliconDownsamplingService().run(request, binning: .primerBED(stage))
    }

    func testViralReconTakesTheIlluminaChildAndTheONTChild() async throws {
        let illumina = try await child(of: "set1a_ill2x150", files: ["R1.fastq", "R2.fastq"], platform: .illumina)
        XCTAssertEqual(illumina.keptUnits, 50)
        XCTAssertNotNil(FASTQBundle.loadDerivedManifest(in: illumina.output), "a child of a bundle has a manifest")
        let illuminaInputs = try ViralReconInputResolver.resolveInputs(from: [illumina.output])
        XCTAssertEqual(illuminaInputs.map(\.platform), [.illumina])
        XCTAssertFalse(illuminaInputs[0].fastqURLs.isEmpty)

        let ont = try await child(of: "set3_ont", files: ["reads.fastq"], platform: .ont)
        XCTAssertEqual(ont.keptUnits, 50)
        let ontInputs = try ViralReconInputResolver.resolveInputs(from: [ont.output])
        XCTAssertEqual(ontInputs.map(\.platform), [.nanopore])
        XCTAssertEqual(ontInputs[0].fastqURLs.map(\.lastPathComponent), ["reads.fastq"])
    }

    func testTheRecordNamesMinimap2AndThePrimerBEDRouteAndNoVsearch() async throws {
        let result = try await child(of: "set1a_ill2x150", files: ["R1.fastq", "R2.fastq"], platform: .illumina)
        XCTAssertFalse(FileManager.default.fileExists(atPath: result.output.appendingPathComponent("bed-vs-denovo.tsv").path))
        let record = try String(contentsOf: try XCTUnwrap(result.recordURL), encoding: .utf8)
        XCTAssertTrue(record.contains("minimap2"), record)
        XCTAssertTrue(record.contains("2.28-r1209"), "the record names minimap2's own version")
        XCTAssertTrue(record.contains("primer-bed"), "the record names the route")
        XCTAssertFalse(record.contains("vsearch"), "no vsearch step or version")
    }

    /// B1 of reviews/L2.md: minimap2 places the units of a primer BED child, so the manifest and its methods sentence
    /// name minimap2 and its version, never vsearch.
    func testThePrimerBEDChildManifestNamesMinimap2AndNotVsearch() async throws {
        let result = try await child(of: "set3_ont", files: ["reads.fastq"], platform: .ont)
        let operation = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result.output)).operation
        XCTAssertEqual(operation.toolUsed, "minimap2")
        XCTAssertEqual(operation.toolVersion, "2.28-r1209")
    }
}
