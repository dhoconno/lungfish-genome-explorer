// EsVirituMissingOutputProbeTests.swift - What the EsViritu viewer reads when one output of a result is missing
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane ESV, the probe BIO-B.md item 6 asks for on row ESVIRITU-COPY-BACK-DROPS-OUTPUT. Before the fix, a file
// that EsViritu wrote in the temp folder and that could not be moved into the output folder was lost while the run finished.
// The viewer opens the `esviritu.sqlite` that `build-db esviritu` makes from the result folder, so each test builds that
// database from the real `esviritu-mini` result with one of its files removed and reads it back as the viewer does. No
// samtools runs, since the copy holds no BAM (`BuildDbStreamCapture.esVirituResultWithoutBAMs`).

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI

final class EsVirituMissingOutputProbeTests: XCTestCase {
    private static let sample = "SRR35517703"

    /// What the viewer gets from the database: detections by sample, and the coverage windows of `sample`.
    private struct Shown: Equatable {
        let detections: [String: Int]
        let coverageWindows: Int
    }

    /// Builds the database of a copy of `esviritu-mini` with `sample`'s file of `suffix` removed, and the lines it printed.
    private func shown(removing suffix: String?) async throws -> (Shown, [String]) {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let result = try BuildDbStreamCapture.esVirituResultWithoutBAMs(in: scratch)
        if let suffix {
            try FileManager.default.removeItem(at: result.appendingPathComponent("\(Self.sample)/\(Self.sample).\(suffix)"))
        }
        let lines = ProbeLines()
        let events = BuildDbEventSink(
            progress: { _, _ in }, text: { lines.append($0) }, textWarning: { lines.append($0) }, warning: { lines.append($0) }
        )
        let options = BuildDbRunOptions(globalOptions: try GlobalOptions.parse([]))
        _ = try await BuildDbCommand.EsVirituSubcommand.buildDatabase(in: result, options: options, events: events)
        let db = try EsVirituDatabase(at: result.appendingPathComponent("esviritu.sqlite"))
        let detections = Dictionary(uniqueKeysWithValues: try db.fetchSamples().map { ($0.sample, $0.detectionCount) })
        let windows = try db.fetchRows(samples: [Self.sample]).reduce(0) {
            $0 + (try db.fetchCoverageWindows(sample: Self.sample, accession: $1.accession)).count
        }
        return (Shown(detections: detections, coverageWindows: windows), lines.all)
    }

    /// The assembly summary: the viewer reads nothing from it, so a result without it shows the same.
    func testAResultWithoutItsAssemblySummaryShowsTheSame() async throws {
        let (full, _) = try await shown(removing: nil)
        let (missing, _) = try await shown(removing: "detected_virus.assembly_summary.tsv")

        XCTAssertGreaterThan(full.detections[Self.sample] ?? 0, 0, "\(full)")
        XCTAssertEqual(missing, full)
    }

    /// The coverage windows: the same detections, and no windows, where the detail pane draws "No coverage data".
    func testAResultWithoutItsCoverageWindowsShowsTheSameDetectionsAndNoCoverage() async throws {
        let (full, _) = try await shown(removing: nil)
        let (missing, _) = try await shown(removing: "virus_coverage_windows.tsv")

        XCTAssertGreaterThan(full.coverageWindows, 0, "\(full)")
        XCTAssertEqual(missing.detections, full.detections)
        XCTAssertEqual(missing.coverageWindows, 0)
    }

    /// The detection table: `build-db` skips a sample folder without one and says nothing, so the viewer shows the other
    /// samples alone. A run whose table did not reach its output folder fails (`EsVirituPipeline.detect`'s guard on the
    /// detection table), so a finished result never lacks it; a batch lists that sample as failed.
    func testAResultWithoutASamplesDetectionTableShowsTheOtherSamplesAndNoWords() async throws {
        let (full, _) = try await shown(removing: nil)
        let (missing, lines) = try await shown(removing: "detected_virus.info.tsv")

        XCTAssertNil(missing.detections[Self.sample], "\(missing)")
        XCTAssertEqual(missing.detections, full.detections.filter { $0.key != Self.sample })
        XCTAssertFalse(lines.contains { $0.contains(Self.sample) }, "build-db named the sample: \(lines)")
    }
}

/// The lines a build printed, in order, from any thread.
private final class ProbeLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        lines.append(line)
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}
