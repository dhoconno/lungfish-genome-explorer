// BAMPrimerTrimSeveralSequencesBAMConformanceTests.swift - bam primer-trim refuses a real BAM of two sequences
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// F12. The stand-in class `BAMPrimerTrimSeveralSequencesBAMTests` shows the refusal comes before ivar. This class makes a
// real sorted and indexed BAM whose header lists two sequences with the managed samtools and runs the command in process,
// so the managed samtools reads the header. It needs samtools and ivar in ~/.lungfish, and skips without them unless
// LUNGFISH_REQUIRE_TOOLS is set.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishCLI

final class BAMPrimerTrimSeveralSequencesBAMConformanceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "primer-trim-several-sequences-conformance")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A bundle whose one track is a BAM of reads on MT192765.1 and on segB, sorted and indexed by the managed samtools.
    private func makeBundleOfTwoSequences() async throws -> URL {
        let bundle = root.appendingPathComponent("Two.lungfishref", isDirectory: true)
        let alignments = bundle.appendingPathComponent("alignments", isDirectory: true)
        try FileManager.default.createDirectory(at: alignments, withIntermediateDirectories: true)
        let read = String(repeating: "ACGT", count: 25)
        let quality = String(repeating: "I", count: 100)
        let sam = [
            "@HD\tVN:1.6\tSO:unsorted",
            "@SQ\tSN:MT192765.1\tLN:29903",
            "@SQ\tSN:segB\tLN:1000",
            "readA\t0\tMT192765.1\t101\t60\t100M\t*\t0\t0\t\(read)\t\(quality)",
            "readB\t0\tsegB\t101\t60\t100M\t*\t0\t0\t\(read)\t\(quality)",
        ].joined(separator: "\n") + "\n"
        let samURL = root.appendingPathComponent("two.sam")
        try Data(sam.utf8).write(to: samURL)
        let bam = alignments.appendingPathComponent("source.sorted.bam")
        for arguments in [["sort", "-o", bam.path, samURL.path], ["index", bam.path]] {
            let result: NativeToolResult
            do {
                result = try await NativeToolRunner.shared.run(.samtools, arguments: arguments, timeout: WaitBudget.lookup.seconds)
            } catch let error as NativeToolError {
                switch error {
                case .toolNotFound, .toolsDirectoryNotFound:
                    try ToolAvailability.skipOrFail("samtools is not installed in ~/.lungfish: \(error)")
                default:
                    throw error
                }
            }
            XCTAssertTrue(result.isSuccess, "samtools \(arguments[0]) failed: \(result.stderr)")
        }
        let manifest = BundleManifest(
            name: "Two",
            identifier: "bundle.f12.\(UUID().uuidString)",
            source: SourceInfo(organism: "Virus", assembly: "MT192765.1", database: "test"),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln-source", name: "Source Alignment", format: .bam,
                    sourcePath: "alignments/source.sorted.bam", indexPath: "alignments/source.sorted.bam.bai"
                ),
            ]
        )
        try manifest.save(to: bundle)
        return bundle
    }

    /// Runs the command in process on a new bundle of two sequences with `extra` arguments, and asserts the refusal's words
    /// and that the bundle keeps its one track.
    private func assertRefused(_ extra: [String], file: StaticString = #filePath, line: UInt = #line) async throws {
        let bundle = try await makeBundleOfTwoSequences()
        let subcommand = try BAMCommand.PrimerTrimSubcommand.parse([
            "--bundle", bundle.path,
            "--alignment-track", "aln-source",
            "--scheme", BAMPrimerTrimSeveralSequencesBAMTests.scheme.path,
            "--name", "Primer-trimmed",
        ] + extra)
        do {
            _ = try await subcommand.executeForTesting { _ in }
            XCTFail("a BAM of two sequences must be refused", file: file, line: line)
        } catch let error as NativeToolError {
            switch error {
            case .toolNotFound, .toolsDirectoryNotFound:
                try ToolAvailability.skipOrFail("samtools or ivar is not installed in ~/.lungfish: \(error)", file: file, line: line)
            default:
                XCTFail("expected the refusal, got \(error)", file: file, line: line)
            }
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                BAMPrimerTrimSeveralSequencesBAMTests.refusal(count: 2, listed: "MT192765.1, segB"),
                file: file, line: line
            )
        }
        XCTAssertEqual(
            try BundleManifest.load(from: bundle).alignments.map(\.id), ["aln-source"], "no track is added", file: file, line: line
        )
    }

    /// (a) Red at the base, where the command took MT192765.1, the first name the scheme knows, and trimmed the whole BAM.
    func testARealBAMOfTwoSequencesIsRefused() async throws {
        try await assertRefused([])
    }

    /// (a) Red at the base, where `--target-reference` skipped the header and the command trimmed the whole BAM.
    func testARealBAMOfTwoSequencesIsRefusedWithATargetReference() async throws {
        try await assertRefused(["--target-reference", "MT192765.1"])
    }
}
