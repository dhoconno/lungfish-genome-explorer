// BEDAttachTrackFaultCountTests.swift - sequence attach-track refuses a BED with three bad lines once, with a count
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-BED-REFUSAL-FIRST-LINE-ONLY (backlog-zero lane W3A-10). The app runs an attach as a `lungfish-cli` child with
// the arguments `ReferenceBundleAnnotationImportService.attachTrackArguments` gives, so this run is the app's route and
// the CLI's. A BED of minus-strand BLAST hits written end before start was refused at its first line only.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

final class BEDAttachTrackFaultCountTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "bed-attach-fault-count")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A bundle with one track attaches a BED of three swapped lines. The refusal names line 1 and "2 more", the command
    /// exits non-zero, and the bundle's manifest and its track are as they were.
    func testAttachingABEDWithThreeSwappedLinesNamesLineOneAndTwoMoreAndKeepsTheTrack() async throws {
        let bundle = try makeBundle()
        let good = root.appendingPathComponent("genes.bed")
        try Data("chr1\t10\t60\tgeneA\t0\t+\nchr1\t200\t260\tgeneB\t0\t-\n".utf8).write(to: good)
        let first = try await runAttach(bundle: bundle, annotations: good)
        XCTAssertEqual(first.termination, .exited(code: 0), first.stderrText)
        let manifestBefore = try Data(contentsOf: bundle.appendingPathComponent("manifest.json"))
        let filesBefore = try annotationFiles(in: bundle)

        let hits = root.appendingPathComponent("hits.bed")
        try Data("chr1\t500\t400\thit1\t0\t-\nchr1\t300\t350\thitOK\t0\t+\nchr1\t700\t650\thit2\t0\t-\nchr1\t900\t800\thit3\t0\t-\n".utf8)
            .write(to: hits)
        let result = try await runAttach(bundle: bundle, annotations: hits)

        XCTAssertNotEqual(result.termination, .exited(code: 0), "the attach is refused")
        let said = result.stdoutText + result.stderrText
        XCTAssertTrue(said.contains("Feature \\\"hit1\\\" on chr1 (line 1 of hits.bed) ends before it starts, and 2 more lines have a bad start, end or block, so nothing was stored. Fix the 3 lines and try again.")
            || said.contains("Feature \"hit1\" on chr1 (line 1 of hits.bed) ends before it starts, and 2 more lines have a bad start, end or block, so nothing was stored. Fix the 3 lines and try again."), said)
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent("manifest.json")), manifestBefore, "the manifest is as it was")
        XCTAssertEqual(try annotationFiles(in: bundle), filesBefore, "no track file is added or changed")
        let manifest = try BundleManifest.load(from: bundle)
        XCTAssertEqual(manifest.annotations.map(\.featureCount), [2], "the one track keeps its two features")
    }

    // MARK: - Helpers

    /// Each file under the bundle's `annotations` folder with its bytes, by path.
    private func annotationFiles(in bundle: URL) throws -> [String: Data] {
        let folder = bundle.appendingPathComponent("annotations", isDirectory: true)
        var files: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            files[name] = try Data(contentsOf: folder.appendingPathComponent(name))
        }
        return files
    }

    /// Runs the built `lungfish-cli` with the words the Import Center and a sidebar drop run.
    private func runAttach(bundle: URL, annotations: URL) async throws -> ToolProcessResult {
        guard let cli = CLISIGTERMHarness.cliBinaryURL(for: Self.self) else {
            throw XCTSkip("Inject LUNGFISH_CLI with the resolved swiftbuild product or build it beside the test bundle")
        }
        let arguments = ReferenceBundleAnnotationImportService.attachTrackArguments(
            sourceURL: annotations, bundleURL: bundle, trackID: nil, trackName: nil
        ) + ["--format", "json"]
        let spec = ToolProcessSpec(
            executableURL: cli,
            arguments: arguments,
            environment: CLISIGTERMHarness.childEnvironment(),
            workingDirectory: root,
            timeout: WaitBudget.lookup.duration,
            label: "bed-attach-fault-count"
        )
        return try await ToolProcess.run(spec)
    }

    /// A one-sequence reference bundle of 1,000 bases named chr1.
    private func makeBundle() throws -> URL {
        let bundle = root.appendingPathComponent("Reference.lungfishref", isDirectory: true)
        let genome = bundle.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genome, withIntermediateDirectories: true)
        let sequence = String(repeating: "ACGTACGTAC", count: 100)
        let header = ">chr1\n"
        try (header + sequence + "\n").write(to: genome.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8)
        try "chr1\t\(sequence.count)\t\(header.utf8.count)\t\(sequence.count)\t\(sequence.count + 1)\n"
            .write(to: genome.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        try BundleManifest(
            formatVersion: "1.0",
            name: "Reference",
            identifier: "org.lungfish.tests.bed-attach-fault-count",
            source: SourceInfo(organism: "Test organism", assembly: "test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(sequence.count),
                chromosomes: [ChromosomeInfo(
                    name: "chr1", length: Int64(sequence.count), offset: Int64(header.utf8.count),
                    lineBases: sequence.count, lineWidth: sequence.count + 1
                )]
            )
        ).save(to: bundle)
        return bundle
    }
}
