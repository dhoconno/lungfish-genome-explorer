// FASTQSubcommandInputNoteTests.swift - The Note a fastq subcommand prints when it reads a bundle in place of the file it was given
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// FASTQ-CHUNK-NOTE-UNPINNED. A `fastq` subcommand given one file of a multi-file bundle (an ONT import's chunk or a merge's
// member, listed in `source-files.json`) reads the whole bundle, and one Note on standard error says so
// (`FASTQSubcommandInput.swift:91-93`). `FastqSubcommandBundleInputTests` pins the reads that come back and not the Note, so
// dropping the Note would leave a run that reads more than the file named with no word. The Note for the preview of a virtual
// bundle (`:84-86`) had no test either, and the same fixtures pin it here. No tool runs.

import Foundation
import XCTest
@testable import LungfishCLI
import LungfishIO
import LungfishTestSupport

final class FASTQSubcommandInputNoteTests: XCTestCase {
    private var root: URL!
    private var shapes: BundleShapeFixtures!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "fastq-input-note")
        shapes = try BundleShapeFixtures(in: root.appendingPathComponent("Project.lungfish/Imports", isDirectory: true))
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// Resolves `path` as `fastq trim` does, and returns the input with the lines the call wrote that start with `Note:`.
    private func resolve(_ path: URL) async throws -> (input: FASTQSubcommandInput, notes: [String]) {
        let output = root.appendingPathComponent("out.fastq")
        let captured = try await StandardErrorCapture.run {
            try await FASTQSubcommandInput.resolve(path.path, operationName: "trim", contextURL: output)
        }
        let notes = captured.standardError.split(separator: "\n").map(String.init).filter { $0.hasPrefix("Note:") }
        return (captured.value, notes)
    }

    /// A chunk of the multi-file bundle reads as the whole bundle, joined, and one Note names the chunk and the bundle.
    /// The Note ends on the way to read the chunk alone, which is a copy outside the bundle (X10-1, FASTQ-CHUNK-NOTE-UNPINNED).
    func testAFileOfAMultiFileBundleSaysItReadsTheWholeBundle() async throws {
        let (input, notes) = try await resolve(shapes.multiFileChunks[1])
        defer { input.cleanup() }

        XCTAssertEqual(
            notes,
            ["Note: run_1.fastq is one file of the multi-file bundle multi.lungfishfastq, not all of its reads. Reading the bundle instead. "
                + "To read this file alone, copy it out of the bundle first."],
            "the one Note names the file given and its bundle and says how to read the file alone"
        )
        XCTAssertEqual(input.bundleURL?.lastPathComponent, "multi.lungfishfastq")
        XCTAssertTrue(input.wasMaterialized, "the bundle's files were joined for the run")
        XCTAssertEqual(
            try BundleShapeFixtures.readNames(in: input.executionURL), ["m1", "m2", "m3", "m4", "m5"],
            "the Note's words are true: the run reads the five reads of the bundle, not the three of the chunk"
        )
    }

    /// The preview of a virtual bundle reads as the bundle, and a Note says the preview is not the reads.
    func testThePreviewOfAVirtualBundleSaysItReadsTheBundle() async throws {
        let (input, notes) = try await resolve(shapes.oriented.appendingPathComponent("preview.fastq"))
        defer { input.cleanup() }

        XCTAssertEqual(
            notes,
            ["Note: preview.fastq is the preview of the virtual bundle single-oriented.lungfishfastq, not its reads. Reading the bundle instead."]
        )
        XCTAssertEqual(input.bundleURL?.lastPathComponent, "single-oriented.lungfishfastq")
    }

    /// Controls: no Note where the file given is the data. The bundle named whole, a loose file and the file of a
    /// single-file bundle each print none.
    func testNoNoteWhereTheFileGivenIsTheData() async throws {
        let loose = root.appendingPathComponent("loose.fastq")
        try BundleShapeFixtures.fastq(["l1", "l2"]).write(to: loose, atomically: true, encoding: .utf8)
        for (label, path) in [
            ("the multi-file bundle named whole", shapes.multiFile),
            ("a loose file", loose),
            ("the file of a single-file bundle", shapes.single.appendingPathComponent("single.fastq")),
        ] {
            let (input, notes) = try await resolve(path)
            input.cleanup()
            XCTAssertEqual(notes, [], "\(label) prints no Note")
        }
    }
}
