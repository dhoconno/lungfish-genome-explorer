// ConvertGFF3AllMissingWordsTests.swift - A GFF3 convert of a bundle whose databases are all missing says why nothing was written
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// CONVERT-GFF3-ALL-MISSING-WORDS (S3, backlog-zero X8-7). `lungfish-cli convert <bundle> --to-format gff3` refused a
// bundle that lists tracks whose databases are all missing with "No annotations to write to GFF3", which says nothing of
// the tracks. It now says what `bundle export-gff3` says (`GFF3RefusalWordsTests`) in the same words, naming the tracks
// whose database could not be read and claiming no total, since a track whose database opens and holds no feature is not
// left out. A bundle that really holds no annotation keeps the old refusal.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport

final class ConvertGFF3AllMissingWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "convert-gff3-all-missing")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testAGFF3ConvertWithEveryDatabaseMissingNamesTheTracksAndSaysNoneCouldBeRead() throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(
            in: root, removing: ["track-a", "track-b", "track-c", "track-d"]
        )
        let output = root.appendingPathComponent("none.gff3")

        let run = try runCLI(["convert", bundle.path, "--to", output.path, "--to-format", "gff3", "--include-annotations"])

        XCTAssertNotEqual(run.status, 0, "nothing can be written")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let words = run.stdout + run.stderr
        XCTAssertFalse(words.contains("No annotations to write to GFF3"), "the bundle lists tracks. \(words)")
        XCTAssertTrue(
            words.contains(
                "No annotations could be read from NG-4tracks. Nothing was written. "
                    + "The annotation databases of 4 tracks are missing or cannot be read: genes a, genes b, two-parent c, genes d. "
                    + "Reopen the bundle, and if this repeats, import those annotations again."
            ),
            words
        )
    }

    /// A track whose database opens and holds no feature is not left out, so the words name the three missing ones and
    /// claim no total.
    func testOneEmptyTrackAndThreeMissingOnesClaimNoTotal() throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: ["track-b", "track-c", "track-d"])
        try replaceWithAnEmptyDatabase(bundle, track: "track-a")
        let output = root.appendingPathComponent("none.gff3")

        let run = try runCLI(["convert", bundle.path, "--to", output.path, "--to-format", "gff3", "--include-annotations"])

        XCTAssertNotEqual(run.status, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let words = run.stdout + run.stderr
        XCTAssertFalse(words.contains("lists "), "the words claim no total. \(words)")
        XCTAssertTrue(
            words.contains(
                "No annotations could be read from NG-4tracks. Nothing was written. "
                    + "The annotation databases of 3 tracks are missing or cannot be read: genes b, two-parent c, genes d. "
                    + "Reopen the bundle, and if this repeats, import those annotations again."
            ),
            words
        )
    }

    /// A pin. Every database opens and none holds a feature, so no track is left out and the refusal keeps its words.
    func testABundleWhoseDatabasesAllOpenAndHoldNothingKeepsTheOldRefusal() throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: [])
        for track in ["track-a", "track-b", "track-c", "track-d"] {
            try replaceWithAnEmptyDatabase(bundle, track: track)
        }
        let output = root.appendingPathComponent("none.gff3")

        let run = try runCLI(["convert", bundle.path, "--to", output.path, "--to-format", "gff3", "--include-annotations"])

        XCTAssertNotEqual(run.status, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertTrue((run.stdout + run.stderr).contains("No annotations to write to GFF3"), run.stdout + run.stderr)
    }

    private func replaceWithAnEmptyDatabase(_ bundle: URL, track: String) throws {
        let database = bundle.appendingPathComponent("annotations/\(track).db")
        try? FileManager.default.removeItem(at: database)
        let emptyBED = root.appendingPathComponent("empty-\(track).bed")
        try Data().write(to: emptyBED)
        XCTAssertEqual(try AnnotationDatabase.createFromBED(bedURL: emptyBED, outputURL: database), 0)
    }

    /// Runs the built lungfish-cli and returns its exit status, standard output and standard error.
    private func runCLI(_ arguments: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
        let binary = try XCTUnwrap(
            CLISIGTERMHarness.cliBinaryURL(for: Self.self),
            "Inject LUNGFISH_CLI with the resolved swiftbuild product or build it beside the test bundle"
        )
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.environment = CLISIGTERMHarness.childEnvironment(overriding: [:])
        process.currentDirectoryURL = root
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self))
    }
}
