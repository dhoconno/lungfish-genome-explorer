// BAMPrimerTrimSeveralSequencesBAMTests.swift - bam primer-trim refuses a BAM whose header lists several sequences
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// F12 (KNOWN-ISSUES-BIO-2, Q2 and items 2 and 3). iVar matches primers to reads by position and ignores sequence names. With
// a one-sequence scheme on a BAM of several sequences, `bam primer-trim` took the first @SQ name the scheme knows, and read
// no header at all when `--target-reference` was given, so iVar 1.4.4 clipped the reads on the other sequences with that
// scheme's primers, with no words (measured, `rulings/tmp-known-issues-bio-2/measure.py`). The command now reads the
// header first and refuses a BAM of more than one sequence before iVar runs. The built CLI runs against a stand-in conda
// root whose samtools prints the header a case gives and whose ivar leaves a mark and fails, so no real tool is needed.
// `BAMPrimerTrimSeveralSequencesBAMConformanceTests` runs the same refusal on a real BAM with the real tools.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

final class BAMPrimerTrimSeveralSequencesBAMTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "primer-trim-several-sequences")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The advice both refusals end with (KNOWN-ISSUES-BIO-2 item 2).
    static let advice = "Map the reads to one sequence at a time, import that sequence's primers as their own primer scheme, "
        + "and trim each BAM."

    /// The words of the refusal of a BAM whose header lists `listed`, which names `count` sequences.
    static func refusal(count: Int, listed: String) -> String {
        "Primer trim did not run. The BAM is mapped to a reference of \(count) sequences (\(listed)). iVar matches primers to "
            + "reads by position and ignores sequence names, so one trim would clip reads on the other sequences with this "
            + "scheme's primers. " + advice
    }

    /// The one-sequence scheme every case trims with. Its only sequence is MT192765.1.
    static var scheme: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // LungfishCLITests/
            .deletingLastPathComponent()  // Tests/
            .appendingPathComponent("LungfishWorkflowTests/Resources/primerschemes/mt192765-integration.lungfishprimers")
    }

    /// How one run ended.
    private struct Run {
        let status: Int32?
        let output: String
        let errorOutput: String
        /// Whether the stand-in ivar was started for anything but its version.
        let ivarRan: Bool
        let bundle: URL

        var diagnostics: String { "Status \(String(describing: status)). Output: \(output) Standard error: \(errorOutput)" }

        /// The message of the stream's `failed` event, or nil when it holds none.
        func failedWords() throws -> String? {
            let decoder = CLIEventLineDecoder()
            for line in output.split(separator: "\n") {
                if case .failed(let message, _)? = try decoder.decode(line: String(line)) { return message }
            }
            return nil
        }
    }

    /// Runs `bam primer-trim` with the app's words on a bundle whose source track is a stand-in file, against a stand-in
    /// samtools that prints a header listing `sequences` for `view -H` and a stand-in ivar that leaves a mark and exits 1.
    private func trim(headerListing sequences: [String], targetReference: String? = nil) async throws -> Run {
        guard let cli = CLISIGTERMHarness.cliBinaryURL(for: Self.self) else {
            throw XCTSkip("Inject LUNGFISH_CLI with the resolved swiftbuild product or build it beside the test bundle")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: Self.scheme.path), "the primer scheme fixture is missing")
        // Each run has a folder of its own, so a mark or a track of one run is never read by the next.
        let base = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fixture = try DerivedAlignmentTrackFixture.make(in: base)
        let header = base.appendingPathComponent("header.sam")
        let lines = ["@HD\tVN:1.6\tSO:coordinate"] + sequences.map { "@SQ\tSN:\($0)\tLN:29903" }
            + ["@PG\tID:minimap2\tPN:minimap2\tVN:2.28"]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: header)
        let ivarMark = base.appendingPathComponent("ivar-ran")
        let conda = base.appendingPathComponent("conda", isDirectory: true)
        try SIGTERMPinSupport.writeExecutable(
            """
            #!/bin/sh
            case "$1" in
              view) cat '\(header.path)'; exit 0 ;;
            esac
            echo "samtools 1.21"
            exit 0
            """,
            at: conda.appendingPathComponent("envs/samtools/bin/samtools")
        )
        try SIGTERMPinSupport.writeExecutable(
            """
            #!/bin/sh
            case "$*" in
              *version*) echo "iVar version 1.4.4"; exit 0 ;;
            esac
            touch '\(ivarMark.path)'
            exit 1
            """,
            at: conda.appendingPathComponent("envs/ivar/bin/ivar")
        )
        let scratch = base.appendingPathComponent("scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)

        var arguments = [
            "bam", "primer-trim",
            "--bundle", fixture.bundleURL.path,
            "--alignment-track", DerivedAlignmentTrackFixture.sourceTrackID,
            "--scheme", Self.scheme.path,
            "--name", "Sample 1 Primer Trim",
            "--format", "json",
            "--no-progress",
        ]
        if let targetReference { arguments += ["--target-reference", targetReference] }
        let spec = ToolProcessSpec(
            executableURL: cli,
            arguments: arguments,
            environment: CLISIGTERMHarness.childEnvironment(overriding: [
                "LUNGFISH_CONDA_ROOT": conda.path, "TMPDIR": scratch.path + "/",
            ]),
            workingDirectory: base,
            timeout: WaitBudget.lookup.duration,
            label: "primer-trim-several-sequences"
        )
        let result = try await ToolProcess.run(spec)
        var status: Int32?
        if case .exited(let code) = result.termination { status = code }
        return Run(
            status: status,
            output: String(decoding: result.stdout, as: UTF8.self),
            errorOutput: String(decoding: result.stderr, as: UTF8.self),
            ivarRan: FileManager.default.fileExists(atPath: ivarMark.path),
            bundle: fixture.bundleURL
        )
    }

    /// The refusal ends the command as every other refusal of `bam primer-trim` does (exit 1, one `failed` event with the
    /// words), starts no ivar and adds no track.
    private func assertRefusedBeforeIVar(_ run: Run, words: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertFalse(run.ivarRan, "ivar must not run on a BAM of several sequences. \(run.diagnostics)", file: file, line: line)
        XCTAssertEqual(run.status, 1, "the command's refusals exit 1. \(run.diagnostics)", file: file, line: line)
        XCTAssertEqual(try run.failedWords(), words, run.diagnostics, file: file, line: line)
        XCTAssertEqual(
            try BundleManifest.load(from: run.bundle).alignments.count, 2,
            "the bundle keeps its two tracks", file: file, line: line
        )
    }

    /// (a) Red at the base, where the command took MT192765.1, the first name the scheme knows, and started ivar on the
    /// whole BAM.
    func testABAMOfTwoSequencesIsRefusedBeforeIVarRuns() async throws {
        let run = try await trim(headerListing: ["MT192765.1", "segB"])
        try assertRefusedBeforeIVar(run, words: Self.refusal(count: 2, listed: "MT192765.1, segB"))
    }

    /// (a) Red at the base, where `--target-reference` skipped the header and ivar ran on the whole BAM.
    func testABAMOfTwoSequencesIsRefusedWithATargetReference() async throws {
        let run = try await trim(headerListing: ["segB", "MT192765.1"], targetReference: "MT192765.1")
        try assertRefusedBeforeIVar(run, words: Self.refusal(count: 2, listed: "segB, MT192765.1"))
    }

    /// The words of a BAM of many sequences name the first five and count the rest.
    func testTheWordsOfABAMOfEightSequencesNameFiveAndCountTheRest() async throws {
        let segments = (1...8).map { "seg\($0)" }
        let run = try await trim(headerListing: segments, targetReference: "seg1")
        try assertRefusedBeforeIVar(run, words: Self.refusal(count: 8, listed: "seg1, seg2, seg3, seg4, seg5 and 3 more"))
    }

    /// (b) The green control. A BAM of one sequence passes the check and reaches ivar, with and without
    /// `--target-reference`, and the stand-in ivar's failure ends the run.
    func testABAMOfOneSequenceGoesOnToIVar() async throws {
        for target in [nil, "MT192765.1"] {
            let run = try await trim(headerListing: ["MT192765.1"], targetReference: target)
            XCTAssertTrue(run.ivarRan, "a BAM of one sequence goes on to ivar. \(run.diagnostics)")
            XCTAssertTrue(try run.failedWords()?.hasPrefix("ivar trim failed") == true, run.diagnostics)
        }
    }

    /// Red at the base, whose words told a person to import the one sequence's primers and run the trim again, which on a
    /// BAM of all eight influenza segments leads to the fault above.
    func testTheSchemeRefusalGivesTheSameAdvice() {
        let error = PrimerSchemeResolver.ResolveError.severalSequences(scheme: "ARTIC flu A", sequences: ["PB2", "PB1"])
        let words = error.localizedDescription
        XCTAssertTrue(words.hasSuffix(" " + Self.advice), words)
        XCTAssertTrue(words.contains("ARTIC flu A tiles 2 sequences"), words)
    }
}
