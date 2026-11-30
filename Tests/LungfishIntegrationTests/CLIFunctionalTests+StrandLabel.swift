// CLIFunctionalTests+StrandLabel.swift - extract sequence --bundle --strand - names the bases it wrote
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCLI
@testable import LungfishCore
@testable import LungfishWorkflow

/// PROBE-S1 items 2 and 3 (PR-10 row 7, EXTRACT-STRAND-HELP). `extract sequence --bundle --feature-name
/// --strand -` without `--reverse-complement` writes the feature's plus-strand bases. The header says so and
/// standard error warns. `--reverse-complement`, `--strand +` and the app's Extract dialog with Reverse
/// complement ticked keep their bases and headers and give no warning. The bundle route runs the managed
/// bgzip and samtools faidx, so without them each case checks standard error and skips the header.
extension CLIFunctionalTests {
    private static let twinWhole = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/annotated-reference-twin/TwinWhole.lungfishref", isDirectory: true)

    func testStrandMinusWithoutReverseComplementWarnsAndTagsTheHeader() async throws {
        let run = try await runTwinExtraction(["--strand", "-"], output: "minus")
        XCTAssertTrue(run.warnings.contains("warning: --strand - without --reverse-complement"), run.warnings)
        XCTAssertTrue(run.warnings.contains("[plus-strand bases]"), run.warnings)
        let header = try XCTUnwrap(run.header ?? skipHeader(run))
        XCTAssertEqual(header, ">GENEB [chrT:1001-1400, 1-based] [gene] [strand: -] [plus-strand bases] [400 bp]")
    }

    func testStrandMinusWithReverseComplementKeepsItsHeaderAndGivesNoWarning() async throws {
        let run = try await runTwinExtraction(["--strand", "-", "--reverse-complement"], output: "turned")
        XCTAssertFalse(run.warnings.contains("[plus-strand bases]"), run.warnings)
        let header = try XCTUnwrap(run.header ?? skipHeader(run))
        XCTAssertEqual(
            header, ">GENEB [chrT:1001-1400, 1-based] [gene] [strand: -] [reverse complement] [feature orientation] [400 bp]"
        )
    }

    func testStrandPlusKeepsItsHeaderAndGivesNoWarning() async throws {
        let run = try await runTwinExtraction(["--strand", "+"], output: "plus")
        XCTAssertFalse(run.warnings.contains("[plus-strand bases]"), run.warnings)
        let header = try XCTUnwrap(run.header ?? skipHeader(run))
        XCTAssertEqual(header, ">GENEB [chrT:1001-1400, 1-based] [gene] [strand: +] [400 bp]")
    }

    /// The app's row shows the `complete` event's message, so that message carries the warning's words too
    /// (Codex review of STR, item 4).
    func testStrandMinusWithoutReverseComplementSaysSoInTheCompletionMessage() async throws {
        let run = try await runTwinExtraction(["--strand", "-", "--format", "json"], output: "minus-events")
        _ = try XCTUnwrap(run.header ?? skipHeader(run))
        XCTAssertTrue(
            run.output.contains(
                "Bundle ready. The minus-strand feature keeps its plus-strand bases, tagged [plus-strand bases] in the header."
            ),
            run.output
        )
    }

    /// The app's Extract dialog on a minus feature with Reverse complement ticked, its default.
    func testTheAppRouteWithReverseComplementTickedKeepsItsHeaderAndGivesNoWarning() async throws {
        let source = try twinCopy()
        let output = tempDirectory.appendingPathComponent("app.lungfishref", isDirectory: true)
        let feature = SequenceAnnotation(
            type: .gene, name: "GENEB", chromosome: "chrT", start: 1000, end: 1400, strand: .reverse
        )
        let argv = SequenceExtractionPipeline.cliArguments(
            source: .annotation(feature), flank5Prime: 0, flank3Prime: 0, reverseComplement: true,
            concatenateExons: false, sourceBundleURL: source, bundleName: nil, sampleFilter: nil,
            outputBundleURL: output, nextFreeName: false
        )
        XCTAssertEqual(Array(argv.prefix(2)), ["extract", "sequence"])
        let command = try ExtractSequenceSubcommand.parse(Array(argv.dropFirst(2)))
        XCTAssertEqual(command.strand, "-", "the app passes the feature's strand")
        XCTAssertTrue(command.reverseComplement, "the ticked box passes --reverse-complement")
        let run = try await capture(command, output: output)
        XCTAssertFalse(run.warnings.contains("[plus-strand bases]"), run.warnings)
        let header = try XCTUnwrap(run.header ?? skipHeader(run))
        XCTAssertTrue(run.output.contains("Bundle ready"), run.output)
        XCTAssertFalse(run.output.contains("[plus-strand bases]"), run.output)
        XCTAssertEqual(
            header, ">GENEB [chrT:1001-1400, 1-based] [gene] [strand: -] [reverse complement] [feature orientation] [400 bp]"
        )
    }

    // MARK: - Helpers

    private struct TwinRun {
        let warnings: String
        let output: String
        let failure: String?
        let header: String?
    }

    private func skipHeader(_ run: TwinRun) throws -> String? {
        throw XCTSkip("The header check needs the managed bgzip and samtools: \(run.failure ?? "no bundle")")
    }

    private func twinCopy() throws -> URL {
        let source = tempDirectory.appendingPathComponent("TwinWhole.lungfishref", isDirectory: true)
        if !FileManager.default.fileExists(atPath: source.path) {
            try FileManager.default.copyItem(at: Self.twinWhole, to: source)
        }
        return source
    }

    private func runTwinExtraction(_ arguments: [String], output name: String) async throws -> TwinRun {
        let source = try twinCopy()
        let output = tempDirectory.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        let command = try ExtractSequenceSubcommand.parse(
            [source.path, "chrT:1001-1400", "--bundle", "--feature-name", "GENEB", "--feature-type", "gene"]
                + arguments + ["--output", output.path]
        )
        return try await capture(command, output: output)
    }

    /// Runs `command` with standard output and standard error written to files, and returns what they
    /// received and the first line of the bundle's genome when the run published one.
    private func capture(_ command: ExtractSequenceSubcommand, output: URL) async throws -> TwinRun {
        let outURL = tempDirectory.appendingPathComponent("stdout-\(UUID().uuidString).txt")
        let errURL = tempDirectory.appendingPathComponent("stderr-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let outFile = try FileHandle(forWritingTo: outURL)
        let errFile = try FileHandle(forWritingTo: errURL)
        fflush(stdout)
        fflush(stderr)
        let savedOut = dup(STDOUT_FILENO)
        let saved = dup(STDERR_FILENO)
        dup2(outFile.fileDescriptor, STDOUT_FILENO)
        dup2(errFile.fileDescriptor, STDERR_FILENO)
        var failure: String?
        do {
            try await command.run()
        } catch {
            failure = String(describing: error)
        }
        fflush(stdout)
        fflush(stderr)
        dup2(savedOut, STDOUT_FILENO)
        dup2(saved, STDERR_FILENO)
        close(savedOut)
        close(saved)
        try outFile.close()
        try errFile.close()
        let printed = try String(contentsOf: outURL, encoding: .utf8)
        let warnings = try String(contentsOf: errURL, encoding: .utf8)
        guard failure == nil else { return TwinRun(warnings: warnings, output: printed, failure: failure, header: nil) }
        return TwinRun(warnings: warnings, output: printed, failure: nil, header: try firstGenomeLine(in: output))
    }

    private func firstGenomeLine(in bundle: URL) throws -> String? {
        let files = (FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
        let genome = try XCTUnwrap(files.first { $0.lastPathComponent.hasSuffix(".fa.gz") }, "the bundle holds a bgzip genome")
        let gunzip = Process()
        gunzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gunzip.arguments = ["-dc", genome.path]
        let pipe = Pipe()
        gunzip.standardOutput = pipe
        try gunzip.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        gunzip.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").first.map(String.init)
    }
}
