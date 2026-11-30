// GFF3RefusalWordsTests.swift - The GFF3 export's refusal does not claim how many tracks the bundle lists
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GFF3-REFUSAL-COUNTS-ONLY-LEFTOUT (S4, backlog-zero W5-5). `bundle export-gff3` refuses when no annotation could be
// read and a listed database is missing, and it said "<bundle> lists 3 annotation tracks" with the count of the left-out
// tracks. A track whose database opens and holds no feature is not left out, so a bundle of four tracks, one of them
// empty, read as a bundle of three. The refusal now names the left-out tracks and claims no total.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport

final class GFF3RefusalWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "gff3-refusal-words")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testRefusalOfABundleWithOneEmptyTrackAndThreeMissingOnesClaimsNoTotal() throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: ["track-b", "track-c", "track-d"])
        // Track a opens and holds no feature, so the bundle lists four tracks and only three are left out.
        let database = bundle.appendingPathComponent("annotations/track-a.db")
        try FileManager.default.removeItem(at: database)
        let emptyBED = root.appendingPathComponent("empty.bed")
        try Data().write(to: emptyBED)
        XCTAssertEqual(try AnnotationDatabase.createFromBED(bedURL: emptyBED, outputURL: database), 0)
        let output = root.appendingPathComponent("none.gff3")

        let run = try runCLI(["bundle", "export-gff3", bundle.path, "-o", output.path])

        XCTAssertNotEqual(run.status, 0, "nothing can be written")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let words = run.stdout + run.stderr
        XCTAssertFalse(words.contains("lists 3"), "the bundle lists four tracks, so the words claim no total. \(words)")
        XCTAssertTrue(
            words.contains(
                "No annotations could be read from NG-4tracks. Nothing was written. "
                    + "The annotation databases of 3 tracks are missing or cannot be read: genes b, two-parent c, genes d. "
                    + "Reopen the bundle, and if this repeats, import those annotations again."
            ),
            words
        )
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
