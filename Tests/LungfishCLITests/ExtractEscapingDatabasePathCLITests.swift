// ExtractEscapingDatabasePathCLITests.swift - extract sequence --bundle names a track whose database path leaves the bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-ESCAPING-DB-PATH-UNNAMED (S3, SWIFT ruling backlog-zero-2026-11-29). A manifest can list an annotation track
// whose database path leaves the bundle, here through a symbolic link to `../outside.db`. The bundle reader refuses such
// a path, and `extract sequence --bundle` dropped the track with no word, while a track whose database is missing is
// named on standard error and in the completion line. Both are now named in the same left-out words. The built
// lungfish-cli runs against a stand-in bgzip and samtools, so no real tool and no network are needed.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

final class ExtractEscapingDatabasePathCLITests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "extract-escaping-db-path")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The four tracks of `AnnotationLeftOutTrackCLITests`, all readable, and a fifth, "outside genes", whose database is
    /// a real annotation database beside the bundle. A manifest that names it `../outside.db` is refused whole when the
    /// bundle opens (`BundleManifest+Validation.swift:91`), so the path that reaches the extraction is one inside the
    /// bundle that a symbolic link carries to `../outside.db`. The bundle reader refuses it, and only the path is wrong.
    private func makeBundleWithAnEscapingTrack() throws -> URL {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: [])
        let bed = root.appendingPathComponent("outside.bed")
        try ["chr1", "48", "60", "geneOut", "0", "+", "48", "60", "0", "1", "12", "0", "gene", "ID=geneOut;Name=geneOut"]
            .joined(separator: "\t").appending("\n").write(to: bed, atomically: true, encoding: .utf8)
        let count = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: root.appendingPathComponent("outside.db"))
        try FileManager.default.createSymbolicLink(
            atPath: bundle.appendingPathComponent("annotations/track-out.db").path, withDestinationPath: "../../outside.db"
        )
        let manifest = try BundleManifest.load(from: bundle).addingAnnotationTrack(AnnotationTrackInfo(
            id: "track-out", name: "outside genes", path: "annotations/track-out.db",
            databasePath: "annotations/track-out.db", annotationType: .gene, featureCount: count
        ))
        try manifest.save(to: bundle)
        return bundle
    }

    /// The four annotation tracks of `AnnotationLeftOutTrackCLITests`, all readable, and one variant track, "outside calls",
    /// whose database path is a symbolic link to `../outside.db`, the way the annotation case above is made. The extraction
    /// refuses the path before it opens the file, so any file stands for the database.
    private func makeBundleWithAnEscapingVariantTrack() throws -> URL {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: [])
        try Data("stand-in".utf8).write(to: root.appendingPathComponent("outside.db"))
        let variants = bundle.appendingPathComponent("variants", isDirectory: true)
        try FileManager.default.createDirectory(at: variants, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: variants.appendingPathComponent("track-out.db").path, withDestinationPath: "../../outside.db"
        )
        let manifest = try BundleManifest.load(from: bundle).addingVariantTrack(VariantTrackInfo(
            id: "calls-out", name: "outside calls", path: "variants/track-out.vcf.gz", indexPath: "",
            databasePath: "variants/track-out.db"
        ))
        try manifest.save(to: bundle)
        return bundle
    }

    func testARegionBundleNamesATrackWhoseDatabasePathLeavesTheBundle() throws {
        let bundle = try makeBundleWithAnEscapingTrack()
        let output = root.appendingPathComponent("Extractions/Whole.lungfishref", isDirectory: true)

        let run = try runCLI(
            ["extract", "sequence", bundle.path, "chr1:1-60", "--bundle", "--output", output.path],
            environment: ["LUNGFISH_CONDA_ROOT": try stubCondaRoot().path]
        )

        XCTAssertEqual(run.status, 0, "the extraction still writes. \(run.stdout) \(run.stderr)")
        let manifest = try BundleManifest.load(from: output)
        XCTAssertEqual(
            manifest.annotations.map(\.name).sorted(), ["genes a", "genes b", "genes d", "two-parent c"],
            "the four tracks inside the bundle are kept"
        )
        XCTAssertTrue(
            run.stderr.contains("outside genes: its annotation database is missing or cannot be read"),
            "one standard error line names the track whose path leaves the bundle. \(run.stderr)"
        )
        XCTAssertTrue(
            run.stdout.contains("1 annotation track is not in this bundle") && run.stdout.contains("outside genes"),
            "the completion line names it in the left-out words. \(run.stdout)"
        )
    }

    /// A variant track whose database path leaves the bundle is called a variant track, as every other left-out variant
    /// track is (NEWERDB review B1): on standard error, in the completion line and in the remedy.
    func testAVariantTrackWhoseDatabasePathLeavesTheBundleIsCalledAVariantTrack() throws {
        let bundle = try makeBundleWithAnEscapingVariantTrack()
        let output = root.appendingPathComponent("Extractions/Variant.lungfishref", isDirectory: true)

        let run = try runCLI(
            ["extract", "sequence", bundle.path, "chr1:1-60", "--bundle", "--output", output.path],
            environment: ["LUNGFISH_CONDA_ROOT": try stubCondaRoot().path]
        )

        XCTAssertEqual(run.status, 0, "the extraction still writes. \(run.stdout) \(run.stderr)")
        XCTAssertTrue(
            run.stderr.contains("outside calls: its variant database is missing or cannot be read, so its variants are not in this bundle."),
            "one standard error line names the variant track. \(run.stderr)"
        )
        XCTAssertTrue(run.stdout.contains("1 variant track is not in this bundle"), run.stdout)
        XCTAssertTrue(run.stdout.contains("outside calls"), run.stdout)
        XCTAssertTrue(run.stdout.contains("import those variants again"), run.stdout)
        XCTAssertFalse(run.stdout.contains("annotation track"), run.stdout)
    }

    /// A joined-exon extract keeps no source track, healthy or not, and names none (PR-10 row 1), so the track whose path
    /// leaves the bundle is not named there either.
    func testAJoinedExonExtractNamesNoTrack() throws {
        let bundle = try makeBundleWithAnEscapingTrack()
        let output = root.appendingPathComponent("Extractions/Joined.lungfishref", isDirectory: true)

        let run = try runCLI(
            [
                "extract", "sequence", bundle.path, "chr1:1-12,25-36", "--bundle", "--output", output.path,
                "--feature-name", "geneJ", "--feature-type", "gene", "--strand", "+", "--concatenate-exons",
            ],
            environment: ["LUNGFISH_CONDA_ROOT": try stubCondaRoot().path]
        )

        XCTAssertEqual(run.status, 0, "\(run.stdout) \(run.stderr)")
        XCTAssertFalse(run.stdout.contains("outside genes"), run.stdout)
        XCTAssertFalse(run.stderr.contains("outside genes"), run.stderr)
    }

    // MARK: - Runner, as in AnnotationLeftOutTrackCLITests

    /// A conda root whose bgzip gzips its last argument and whose samtools writes a `.fai` for `faidx` and answers
    /// every other call with a version. The CLI reads the root from `LUNGFISH_CONDA_ROOT`, so the stand-ins win.
    private func stubCondaRoot() throws -> URL {
        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        let bgzip = """
        #!/bin/sh
        case "$*" in
          *version*) echo "bgzip (htslib) 1.20"; exit 0 ;;
        esac
        for last in "$@"; do :; done
        gzip -f "$last"
        """
        let samtools = """
        #!/bin/sh
        if [ "$1" = "faidx" ]; then
          name=$(gzip -dc "$2" | head -n 1 | cut -c 2- | cut -d ' ' -f 1)
          length=$(gzip -dc "$2" | tail -n +2 | tr -d '\\n' | wc -c | tr -d ' ')
          printf '%s\\t%s\\t0\\t%s\\t%s\\n' "$name" "$length" "$length" "$length" > "$2.fai"
          exit 0
        fi
        echo "samtools 1.20"
        exit 0
        """
        for (path, script) in [("envs/htslib/bin/bgzip", bgzip), ("envs/samtools/bin/samtools", samtools)] {
            let binary = condaRoot.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
            try script.write(to: binary, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        }
        return condaRoot
    }

    /// Runs the built lungfish-cli and returns its exit status, standard output and standard error.
    private func runCLI(
        _ arguments: [String],
        environment: [String: String] = [:]
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let binary = try XCTUnwrap(
            CLISIGTERMHarness.cliBinaryURL(for: Self.self),
            "Inject LUNGFISH_CLI with the resolved swiftbuild product or build it beside the test bundle"
        )
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.environment = CLISIGTERMHarness.childEnvironment(overriding: environment)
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
