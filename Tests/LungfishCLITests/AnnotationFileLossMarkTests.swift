// AnnotationFileLossMarkTests.swift - A GFF3 or GenBank file that leaves out annotation tracks says so itself
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GFF3-GENBANK-FILE-HAS-NO-LOSS-MARK (S3, BIO ruling on BIO-c). A bundle's manifest can list an annotation track whose
// database is missing. `bundle export-gff3` and `convert --include-annotations` write the other tracks and name the
// missing one in their message, on standard error and in the record, but the file itself said nothing, so a copy that
// was passed on looked complete. A file that leaves out a track now carries one `#` comment line right after
// `##gff-version 3` in GFF3 (a `##` line is kept for directives), and one `COMMENT` line in each GenBank record, each
// naming the tracks. A file that leaves out nothing is byte for byte as before. The built lungfish-cli runs each route.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

final class AnnotationFileLossMarkTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "annotation-file-loss-mark")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The sentence the completion message ends on, which the file's line repeats.
    private func words(step: String) -> String {
        "1 annotation track is not in this file, because its annotation database is missing or cannot be read: "
            + "two-parent c. Reopen the bundle, and if this repeats, import those annotations again. Then \(step) again."
    }

    // MARK: - GFF3

    func testGFF3ExportOfABundleWithOneMissingDatabaseNamesItInACommentLineAfterTheVersionLine() throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: ["track-c"])
        let output = root.appendingPathComponent("NG-4tracks.gff3")

        let run = try runCLI(["bundle", "export-gff3", bundle.path, "-o", output.path])

        XCTAssertEqual(run.status, 0, "the export still writes. \(run.stdout) \(run.stderr)")
        let lines = try String(contentsOf: output, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "##gff-version 3")
        XCTAssertEqual(lines.dropFirst().first, "# " + words(step: "export"))
        XCTAssertEqual(lines.filter { $0.hasPrefix("##") }, ["##gff-version 3"], "no second directive")
        XCTAssertEqual(lines.filter { !$0.isEmpty && !$0.hasPrefix("#") }.count, 3, "the other tracks' genes follow")
    }

    /// `convert` writes GFF3 too. Its file carries the same line, with its own step word.
    func testGFF3ConvertOfABundleWithOneMissingDatabaseNamesItInACommentLineAfterTheVersionLine() throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: ["track-c"])
        let output = root.appendingPathComponent("NG-4tracks-convert.gff3")

        let run = try runCLI([
            "convert", bundle.path, "--to", output.path, "--to-format", "gff3", "--include-annotations",
        ])

        XCTAssertEqual(run.status, 0, "the conversion still writes. \(run.stdout) \(run.stderr)")
        let lines = try String(contentsOf: output, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "##gff-version 3")
        XCTAssertEqual(lines.dropFirst().first, "# " + words(step: "convert"))
        XCTAssertEqual(lines.filter { $0.hasPrefix("##") }, ["##gff-version 3"], "no second directive")
    }

    /// A file with every track read matches what the writer gave before, byte for byte.
    func testGFF3ExportOfAHealthyBundleIsByteForByteWhatTheWriterGives() async throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: [])
        let output = root.appendingPathComponent("healthy.gff3")
        let expected = root.appendingPathComponent("expected.gff3")
        let loaded = try AnnotationGFF3Export.loadBundleAnnotations(bundleURL: bundle)
        try await GFF3Writer.write(loaded.annotations, to: expected, source: AnnotationGFF3Export.featureSource)

        let run = try runCLI(["bundle", "export-gff3", bundle.path, "-o", output.path])

        XCTAssertEqual(run.status, 0, "\(run.stdout) \(run.stderr)")
        XCTAssertEqual(try Data(contentsOf: output), try Data(contentsOf: expected))
        XCTAssertFalse(run.stdout.contains("not in this file"), run.stdout)
    }

    // MARK: - GenBank

    func testGenBankConvertOfABundleWithOneMissingDatabaseNamesItInACOMMENTLine() async throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: ["track-c"])
        let output = root.appendingPathComponent("NG-4tracks.gb")

        let run = try runCLI([
            "convert", bundle.path, "--to", output.path, "--to-format", "genbank", "--include-annotations",
        ])

        XCTAssertEqual(run.status, 0, "the conversion still writes. \(run.stdout) \(run.stderr)")
        let lines = try String(contentsOf: output, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertEqual(lines.filter { $0.hasPrefix("COMMENT") }, ["COMMENT     " + words(step: "convert")])
        let records = try await GenBankReader(url: output).readAll()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.flatMap(\.annotations).count, 3, "the file still reads back with the other tracks' genes")
    }

    /// A file with every track read has no COMMENT line, so its header is what the writer gave before.
    func testGenBankConvertOfAHealthyBundleHasNoCOMMENTLine() throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: [])
        let output = root.appendingPathComponent("healthy.gb")

        let run = try runCLI([
            "convert", bundle.path, "--to", output.path, "--to-format", "genbank", "--include-annotations",
        ])

        XCTAssertEqual(run.status, 0, "\(run.stdout) \(run.stderr)")
        let lines = try String(contentsOf: output, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertTrue(lines[0].hasPrefix("LOCUS"), lines[0])
        XCTAssertEqual(lines[1], "FEATURES             Location/Qualifiers")
        XCTAssertFalse(lines.contains { $0.hasPrefix("COMMENT") })
    }

    // MARK: - Running the built CLI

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
        return try AnnotationLeftOutTrackCLITests.runBounded(process)
    }
}
