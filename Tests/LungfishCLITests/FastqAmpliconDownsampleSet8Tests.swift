// FastqAmpliconDownsampleSet8Tests.swift - Set 8's subsets that run no tool, through the leaf in process
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Darwin
import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// Runs `fastq amplicon-downsample` in process with `--format json` and reads its event lines.
enum AmpliconLeafHarness {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/amplicon-downsampling", isDirectory: true)

    static func fixture(_ relative: String) -> String { fixtures.appendingPathComponent(relative).path }

    struct Outcome {
        let status: Int32
        let events: [[String: Any]]

        func named(_ event: String) -> [[String: Any]] { events.filter { $0["event"] as? String == event } }
        var last: [String: Any] { events.last ?? [:] }
        var logLines: [String] { named("log").compactMap { $0["message"] as? String } }
    }

    /// The leaf's exit status (0 when it returns) and its event lines. `arguments` adds `--format json --threads 1`.
    static func run(_ arguments: [String]) async throws -> Outcome {
        var status: Int32 = 0
        let text = try await captureStandardOutput {
            do {
                let leaf = try FastqAmpliconDownsampleSubcommand.parse(arguments + ["--format", "json", "--threads", "1"])
                try await leaf.run()
            } catch let exit as ExitCode {
                status = exit.rawValue
            }
        }
        let events = text.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
        return Outcome(status: status, events: events)
    }

    private static func captureStandardOutput(_ operation: () async throws -> Void) async throws -> String {
        let pipe = Pipe()
        let original = dup(STDOUT_FILENO)
        fflush(stdout)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        func restore() {
            fflush(stdout)
            dup2(original, STDOUT_FILENO)
            close(original)
            pipe.fileHandleForWriting.closeFile()
        }
        do {
            try await operation()
        } catch {
            restore()
            throw error
        }
        restore()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

/// Set 8 of the A2 sets at cap 50, the subsets that run no tool (plan Lane detail, row L2, and set8_degenerate/expect.tsv).
/// `empty` gives an empty child with an info line, and `mismatched_*` and `duplicate_ids*` exit 65 naming the first bad
/// record before any tool runs. The other 11 subsets run vsearch, in FastqAmpliconDownsampleSet8ConformanceTests.
final class FastqAmpliconDownsampleSet8Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-set8")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    private func child(_ name: String) -> String { folder.appendingPathComponent("\(name).lungfishfastq").path }

    func testEmptyInputGivesAnEmptyChildAndAnInfoLine() async throws {
        let cases: [(String, [String], String)] = [
            ("plain", [AmpliconLeafHarness.fixture("set8_degenerate/empty/empty.fastq")], "reads"),
            ("gzip", [AmpliconLeafHarness.fixture("set8_degenerate/empty/empty.fastq.gz")], "reads"),
            ("pair", [AmpliconLeafHarness.fixture("set8_degenerate/empty/empty_R1.fastq.gz"),
                      "--r2", AmpliconLeafHarness.fixture("set8_degenerate/empty/empty_R2.fastq.gz")], "read pairs"),
        ]
        for (name, input, unit) in cases {
            let outcome = try await AmpliconLeafHarness.run(input + ["--output", child(name), "--cap", "50"])
            XCTAssertEqual(outcome.status, 0, name)
            XCTAssertTrue(outcome.logLines.contains("The input holds no reads, so the child is empty."), "\(name): \(outcome.logLines)")
            XCTAssertTrue(outcome.named("log").allSatisfy { $0["level"] as? String != "warning" }, name)
            XCTAssertEqual(outcome.last["event"] as? String, "complete", name)
            XCTAssertEqual(outcome.last["message"] as? String, "Kept 0 of 0 \(unit) in 0 amplicons.", name)
            let kept = try String(contentsOfFile: child(name) + "/kept-ids.txt", encoding: .utf8)
            XCTAssertEqual(kept, "", name)
            let table = try String(contentsOfFile: child(name) + "/amplicons.tsv", encoding: .utf8)
            XCTAssertEqual(table.split(separator: "\n").count, 1, "\(name): only the header")
        }
    }

    func testMatesOutOfStepExit65NamingTheRecord() async throws {
        for name in ["mismatched_tail", "mismatched_middle"] {
            let outcome = try await AmpliconLeafHarness.run([
                AmpliconLeafHarness.fixture("set8_degenerate/\(name)/R1.fastq"),
                "--r2", AmpliconLeafHarness.fixture("set8_degenerate/\(name)/R2.fastq"),
                "--output", child(name), "--cap", "50",
            ])
            XCTAssertEqual(outcome.status, 65, name)
            XCTAssertEqual(outcome.last["event"] as? String, "failed", name)
            let words = outcome.last["error"] as? String ?? ""
            XCTAssertTrue(words.contains("record"), "\(name): \(words)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: child(name)), name)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "no child and no scratch")
    }

    func testRepeatedIDsExit65() async throws {
        // L1b's words name the repeated read ID and the record that is not a mate.
        let cases: [(String, [String], String)] = [
            ("duplicate_ids", [AmpliconLeafHarness.fixture("set8_degenerate/duplicate_ids/R1.fastq"),
                               "--r2", AmpliconLeafHarness.fixture("set8_degenerate/duplicate_ids/R2.fastq")], "more than once"),
            ("duplicate_ids_ont", [AmpliconLeafHarness.fixture("set8_degenerate/duplicate_ids_ont/reads.fastq")],
             "more than once (records 1 and 2 of reads.fastq), and record 8 is not a mate"),
        ]
        for (name, input, words) in cases {
            let outcome = try await AmpliconLeafHarness.run(input + ["--output", child(name), "--cap", "50"])
            XCTAssertEqual(outcome.status, 65, name)
            XCTAssertEqual(outcome.last["event"] as? String, "failed", name)
            XCTAssertTrue((outcome.last["error"] as? String ?? "").contains(words), "\(name): \(outcome.last)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: child(name)), name)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "no child and no scratch")
    }

    /// R-BIO-2 item 1: ONT reads with no primer BED exit 65 with the ruling's words before any tool runs. The platform
    /// is read from the headers here, as `--platform auto` does.
    func testOntWithoutAPrimerBEDExits65WithTheRulingsWords() async throws {
        let outcome = try await AmpliconLeafHarness.run([
            AmpliconLeafHarness.fixture("set8_degenerate/one_read_ont/reads.fastq"), "--output", child("ont"), "--cap", "50",
        ])
        XCTAssertEqual(outcome.status, 65)
        XCTAssertEqual(outcome.last["event"] as? String, "failed")
        XCTAssertEqual(outcome.last["error"] as? String,
                       "De novo amplicon bins are not validated for Oxford Nanopore reads: in tests they mixed unrelated "
                           + "amplicons. Give the primer scheme (--primer-bed and the reference) to downsample ONT reads.")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "no child and no scratch")
    }

    /// F9: the primer BED route is the only route, so a run needs `--primer-bed` and `--reference`. Without either it
    /// is a usage error (exit 64) that names both, before any read is read or any tool runs, on every platform.
    func testARunWithoutAPrimerBEDOrAReferenceIsAUsageErrorNamingBoth() async throws {
        let words = "Downsampling needs a primer scheme. Give --primer-bed with the scheme's BED file and --reference "
            + "with its reference FASTA."
        let bed = AmpliconLeafHarness.fixture("set1a_ill2x150/primer.bed")
        let reference = AmpliconLeafHarness.fixture("reference_MN908947.3.fasta")
        let cases: [(String, [String])] = [("neither", []), ("bed-only", ["--primer-bed", bed]),
                                           ("reference-only", ["--reference", reference])]
        for (name, extra) in cases {
            let leaf = try XCTUnwrap(try LungfishCLI.parseAsRoot(
                ["fastq", "amplicon-downsample", "R1.fastq", "--r2", "R2.fastq", "--output", "c.lungfishfastq"] + extra
            ) as? FastqAmpliconDownsampleSubcommand)
            XCTAssertThrowsError(try leaf.options(), "\(name): an Illumina pair") { error in
                XCTAssertEqual((error as? AmpliconDownsampleError)?.exitCode, 64, name)
                XCTAssertEqual(error.localizedDescription, words, name)
            }
            let outcome = try await AmpliconLeafHarness.run([
                AmpliconLeafHarness.fixture("set8_degenerate/one_read_ont/reads.fastq"), "--output", child(name), "--cap", "50",
            ] + extra)
            XCTAssertEqual(outcome.status, 64, "\(name): an ONT read")
            XCTAssertEqual(outcome.last["event"] as? String, "failed", name)
            XCTAssertEqual(outcome.last["error"] as? String, words, name)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "no child and no scratch")
    }

    /// `--threads` belongs to GlobalOptions, and the leaf reads it from there with its own default of 8. A second
    /// `--threads` on the leaf stopped every command of the CLI tree in a debug build ("Multiple (2) Option or Flag
    /// arguments are named --threads").
    func testTheLeafParsesFromTheRootAndReadsThreadsFromTheGlobalOptions() throws {
        let given = try XCTUnwrap(try LungfishCLI.parseAsRoot(
            ["fastq", "amplicon-downsample", "reads.fastq", "--output", "c.lungfishfastq", "--threads", "2"]
        ) as? FastqAmpliconDownsampleSubcommand)
        XCTAssertEqual(try given.options().threads, 2)
        let defaulted = try XCTUnwrap(try LungfishCLI.parseAsRoot(
            ["fastq", "amplicon-downsample", "reads.fastq", "--output", "c.lungfishfastq"]
        ) as? FastqAmpliconDownsampleSubcommand)
        XCTAssertEqual(try defaulted.options().threads, AmpliconDownsamplingDefaults.threads)
    }

    /// R-PLAT-1 Q3: `--platform-origin` says where a given `--platform` came from. All six names reach the options, it
    /// needs `--platform illumina` or `ont`, and a name it does not know is a usage error (exit 64).
    func testPlatformOriginNeedsAGivenPlatformAndNamesAKnownOrigin() throws {
        func options(_ extra: [String]) throws -> AmpliconDownsampleOptions {
            let leaf = try XCTUnwrap(try LungfishCLI.parseAsRoot(
                ["fastq", "amplicon-downsample", "reads.fastq", "--output", "c.lungfishfastq"] + extra
            ) as? FastqAmpliconDownsampleSubcommand)
            return try leaf.options()
        }
        XCTAssertEqual(try options([]).platformOrigin, .cli)
        for origin in AmpliconPlatformOrigin.allCases {
            let given = try options(["--platform", "ont", "--platform-origin", origin.rawValue])
            XCTAssertEqual(given.platform, .ont, origin.rawValue)
            XCTAssertEqual(given.platformOrigin, origin, origin.rawValue)
        }
        for extra in [["--platform-origin", "tool-picker"],
                      ["--platform", "auto", "--platform-origin", "sra-metadata"],
                      ["--platform", "ont", "--platform-origin", "elsewhere"]] {
            XCTAssertThrowsError(try options(extra), "\(extra)") { error in
                XCTAssertEqual((error as? AmpliconDownsampleError)?.exitCode, 64, "\(extra)")
            }
        }
    }
}
