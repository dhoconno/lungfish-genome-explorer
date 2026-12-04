// BEDAttachTrackCRLFTests.swift - sequence attach-track keeps every line of a BED file with CRLF line ends
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-BED-CRLF-ONE-LINE (probe lane PA2). The app runs an attach as a `lungfish-cli` child with the arguments
// `ReferenceBundleAnnotationImportService.attachTrackArguments` gives, so this one run is the app's route and the CLI's.
// A BED file saved on Windows ends its lines with "\r\n", which `createFromBED` could read as one line.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

final class BEDAttachTrackCRLFTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "bed-attach-crlf")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A two-line CRLF BED6 file attaches as a track of two features, and its database holds two rows.
    func testAttachingATwoLineCRLFBEDFileStoresTwoFeatures() async throws {
        let bundle = try makeBundle()
        let bed = root.appendingPathComponent("genes.bed")
        try Data("chr1\t10\t60\tgeneA\t0\t+\r\nchr1\t200\t260\tgeneB\t0\t-\r\n".utf8).write(to: bed)

        let result = try await runAttach(bundle: bundle, annotations: bed)

        XCTAssertEqual(result.termination, .exited(code: 0), result.stderrText)
        let manifest = try BundleManifest.load(from: bundle)
        XCTAssertEqual(manifest.annotations.count, 1)
        XCTAssertEqual(manifest.annotations.first?.featureCount, 2, "the track counts both lines")
        let databasePath = try XCTUnwrap(manifest.annotations.first?.databasePath)
        let rows = try AnnotationDatabase(url: bundle.appendingPathComponent(databasePath))
            .queryByRegion(chromosome: "chr1", start: 0, end: 1_000)
        XCTAssertEqual(rows.map(\.name).sorted(), ["geneA", "geneB"])
    }

    // MARK: - Helpers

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
            label: "bed-attach-crlf"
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
            identifier: "org.lungfish.tests.bed-attach-crlf",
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
