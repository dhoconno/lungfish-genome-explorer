// AttachTrackRepeatedNameTests.swift - sequence attach-track refuses a bundle that holds a repeated sequence name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

/// Lane N4. A bundle built before lane N3 can hold two sequences of one name, and attaching a GFF3 to it
/// trapped in `AnnotationDatabase.createFromGFF3` (`Dictionary(uniqueKeysWithValues:)`). The app runs the
/// attach as a `lungfish-cli` child (`AppDelegate.beginAnnotationTrackImportOperation`), so the tests run the
/// built CLI with the app's words, and a trap shows as a signal in a failed test, not as a lost test run.
final class AttachTrackRepeatedNameTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "attach-track-repeated-name")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testAttachingAGFF3ToABundleWithARepeatedNameIsRefusedAndTheBundleIsUnchanged() async throws {
        let bundle = try makeBundle(names: ["seq1", "seq1"])
        let manifestURL = bundle.appendingPathComponent(BundleManifest.filename)
        let manifestBefore = try Data(contentsOf: manifestURL)

        let result = try await runAttach(bundle: bundle, annotations: try writeOneGeneGFF3())

        guard case .exited(let code) = result.termination, code != 0 else {
            return XCTFail("The attach ended with \(result.termination), and a refusal was expected. \(result.stderrText)")
        }
        let words = try failedEventWords(result.stdoutText)
        XCTAssertTrue(words.contains("two or more sequences named \"seq1\""), words)
        XCTAssertTrue(words.contains("Import the reference again from a FASTA file"), words)
        XCTAssertTrue(words.contains("the first word of each header is unique"), words)
        XCTAssertEqual(try Data(contentsOf: manifestURL), manifestBefore, "the manifest is as it was")
        XCTAssertEqual(annotationFiles(in: bundle), [], "the refusal writes no annotation database")
    }

    func testAttachingAGFF3ToABundleWithUniqueNamesAttachesAsBefore() async throws {
        let bundle = try makeBundle(names: ["seq1", "seq2"])

        let result = try await runAttach(bundle: bundle, annotations: try writeOneGeneGFF3())

        XCTAssertEqual(result.termination, .exited(code: 0), result.stderrText)
        let manifest = try BundleManifest.load(from: bundle)
        XCTAssertEqual(manifest.annotations.count, 1)
        XCTAssertEqual(manifest.annotations.first?.featureCount, 1)
        XCTAssertEqual(annotationFiles(in: bundle), ["genes-import-provenance.json", "genes.db"])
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
            label: "attach-track-repeated-name"
        )
        return try await ToolProcess.run(spec)
    }

    /// The message of the `failed` event the app's row shows.
    private func failedEventWords(_ output: String) throws -> String {
        let decoder = CLIEventLineDecoder()
        for line in output.split(separator: "\n") {
            if case .failed(let message, _)? = try decoder.decode(line: String(line)) { return message }
        }
        XCTFail("No failed event in the output. \(output)")
        return ""
    }

    private func writeOneGeneGFF3() throws -> URL {
        let url = root.appendingPathComponent("genes.gff3")
        try "##gff-version 3\nseq1\ttest\tgene\t1\t5\t.\t+\t.\tID=gene1;Name=gene1\n"
            .write(to: url, atomically: true, encoding: .utf8)
        return url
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
                name: name,
                length: Int64(sequence.count),
                offset: Int64(offset),
                lineBases: sequence.count,
                lineWidth: sequence.count + 1
            ))
        }
        try fasta.write(to: genome.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8)
        try fai.write(to: genome.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        try BundleManifest(
            formatVersion: "1.0",
            name: "Reference",
            identifier: "org.lungfish.tests.repeated-name",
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

    private func annotationFiles(in bundle: URL) -> [String] {
        let folder = bundle.appendingPathComponent("annotations", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }
}
