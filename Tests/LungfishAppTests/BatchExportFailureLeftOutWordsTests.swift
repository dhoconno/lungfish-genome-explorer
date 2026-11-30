// BatchExportFailureLeftOutWordsTests.swift - A batch export that fails part way still names what its written files leave out
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BATCH-EXPORT-FAILURE-LOSES-LEFTOUT-WORDS (S3, UX ruling on UX-b). The batch GenBank export names each annotation
// track a file lacks, with its file, when the batch ends well. When a later bundle failed, the loop threw and the
// result of the files it had already written went with it, so the alert and the row's error said nothing about the
// tracks those files leave out, and the person kept files that look complete. The loop now reports each file it writes,
// and the failure's words add "The files already written leave out these tracks: <names>." after the failure's own.

import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

final class BatchExportFailureLeftOutWordsTests: XCTestCase {
    private struct DiskFull: LocalizedError {
        var errorDescription: String? { "The disk is full." }
    }

    private static let parent = AnnotationDatabase.LeftOutTrack(id: "track-c", name: "two-parent c")
    private static let genes = AnnotationDatabase.LeftOutTrack(id: "genes", name: "Genes")

    /// Runs the loop over the bundles named in `bundles`, each exported to `<name>.gb`. A bundle leaves out the tracks
    /// `leaving` gives it, and `failing` throws. It returns what the loop reported as written and the error that ended it.
    private func runBatch(
        bundles: [String], leaving: [String: [AnnotationDatabase.LeftOutTrack]], failing: String
    ) async -> (written: [(file: String, tracks: [AnnotationDatabase.LeftOutTrack])], error: (any Error)?) {
        let urls = bundles.map { URL(fileURLWithPath: "/tmp/batch-failure/\($0).lungfishref", isDirectory: true) }
        var targets: [URL: URL] = [:]
        for (name, url) in zip(bundles, urls) {
            targets[url] = URL(fileURLWithPath: "/tmp/batch-failure/out/\(name).gb")
        }
        var written: [(file: String, tracks: [AnnotationDatabase.LeftOutTrack])] = []
        do {
            _ = try await AppDelegate.exportBatchNamingLeftOutTracks(
                bundleURLs: urls, targets: targets,
                beforeEach: { _, _, _ in },
                export: { bundleURL, _ in
                    let name = bundleURL.deletingPathExtension().lastPathComponent
                    if name == failing { throw DiskFull() }
                    return SequenceExportRoute.Outcome(count: 1, leftOutTracks: leaving[name] ?? [])
                },
                written: { written.append(($0, $1)) }
            )
            return (written, nil)
        } catch {
            return (written, error)
        }
    }

    /// Bundle a leaves out a track and bundle b fails, so the row and the alert name the track and its file.
    func testABatchThatFailsPartWayKeepsTheLeftOutOfTheFilesItWroteAndTheRowAndAlertNameTheTrack() async throws {
        let run = await runBatch(bundles: ["a", "b"], leaving: ["a": [Self.parent]], failing: "b")

        XCTAssertEqual(run.written.map(\.file), ["a.gb"], "b failed, so only a was written")
        XCTAssertEqual(run.written.map(\.tracks), [[Self.parent]])
        let error = try XCTUnwrap(run.error)
        let words = AppDelegate.batchSequenceExportFailureWords(error, written: run.written)
        let sentence = "The files already written leave out these tracks: two-parent c (a.gb)."
        XCTAssertEqual(words.detail, "The disk is full. " + sentence, "the row's detail and its errorDetail")
        XCTAssertEqual(words.report.whatHappened, AppFailureReports.exportSequences(error).whatHappened + " " + sentence)
    }

    /// Each written file that lacks a track is named with its file, and a written file that lacks none is not named.
    func testTheSentenceNamesEachWrittenFileThatLeftTracksOut() async throws {
        let run = await runBatch(
            bundles: ["a", "b", "c", "d"], leaving: ["a": [Self.parent], "b": [], "c": [Self.genes, Self.parent]], failing: "d"
        )

        XCTAssertEqual(run.written.map(\.file), ["a.gb", "b.gb", "c.gb"])
        let words = AppDelegate.batchSequenceExportFailureWords(try XCTUnwrap(run.error), written: run.written)
        XCTAssertEqual(
            words.detail,
            "The disk is full. The files already written leave out these tracks: two-parent c (a.gb); Genes, two-parent c (c.gb)."
        )
    }

    /// A batch that fails before any file left a track out keeps the words it had, byte for byte.
    func testABatchThatFailsBeforeAnyWrittenFileLeftATrackOutKeepsItsWords() async throws {
        let run = await runBatch(bundles: ["a", "b"], leaving: [:], failing: "b")

        XCTAssertEqual(run.written.map(\.file), ["a.gb"])
        let error = try XCTUnwrap(run.error)
        let words = AppDelegate.batchSequenceExportFailureWords(error, written: run.written)
        XCTAssertEqual(words.detail, error.localizedDescription)
        XCTAssertEqual(words.report, AppFailureReports.exportSequences(error))
    }
}
