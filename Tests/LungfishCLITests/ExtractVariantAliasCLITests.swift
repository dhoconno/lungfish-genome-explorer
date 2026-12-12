// ExtractVariantAliasCLITests.swift - extract sequence --bundle keeps the calls the viewer shows on a chromosome named otherwise
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-VARIANT-ZERO-CALL-ALIAS (BIO S1). `extract sequence --bundle` builds the region bundle through the builder the app's
// Extract Sequence runs, so it shared the fault. A variant track whose VCF names the chromosome MN908947.3, with a `##contig`
// length equal to the 60 bases of `chr1`, shows its calls on `chr1` in the viewer, and the command copied none of them when
// they all lay in the first half, with no word. The built lungfish-cli runs against a stand-in bgzip and samtools, as in
// `ExtractEscapingDatabasePathCLITests`, so no real tool and no network are needed.
//
// Counted by hand from the VCF lines below: calls at 1-based 5, 12, 20 and 27, and the region chr1:10-24 holds 12 and 20.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

final class ExtractVariantAliasCLITests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "extract-variant-alias")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The bundle of `AnnotationLeftOutTrackCLITests` with one variant track, `name`, of four calls on `contig` at 1-based 5,
    /// 12, 20 and 27, with a `##contig` line of `contigLength`.
    func makeBundle(variantTrack name: String, contig: String, contigLength: Int) throws -> URL {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: [])
        let vcf = root.appendingPathComponent("\(name).vcf")
        try [
            "##fileformat=VCFv4.2",
            "##contig=<ID=\(contig),length=\(contigLength)>",
            "##FORMAT=<ID=GT,Number=1,Type=String,Description=\"Genotype\">",
            "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1",
            "\(contig)\t5\t.\tT\tA\t50\tPASS\t.\tGT\t0/1",
            "\(contig)\t12\t.\tG\tT\t50\tPASS\t.\tGT\t1/1",
            "\(contig)\t20\t.\tC\tG\t50\tPASS\t.\tGT\t0/1",
            "\(contig)\t27\t.\tG\tC\t50\tPASS\t.\tGT\t1/1",
        ].joined(separator: "\n").appending("\n").write(to: vcf, atomically: true, encoding: .utf8)
        let variants = bundle.appendingPathComponent("variants", isDirectory: true)
        try FileManager.default.createDirectory(at: variants, withIntermediateDirectories: true)
        _ = try VariantDatabase.createFromVCF(vcfURL: vcf, outputURL: variants.appendingPathComponent("\(name).db"))
        try BundleManifest.load(from: bundle).addingVariantTrack(VariantTrackInfo(
            id: name, name: name, path: "variants/\(name).vcf.gz", indexPath: "", databasePath: "variants/\(name).db"
        )).save(to: bundle)
        return bundle
    }

    func testARegionBundleKeepsTheCallsOfAChromosomeTheVCFNamesOtherwise() throws {
        let bundle = try makeBundle(variantTrack: "calls-mn", contig: "MN908947.3", contigLength: 60)
        let output = root.appendingPathComponent("Extractions/Region.lungfishref", isDirectory: true)

        let run = try runCLI(
            ["extract", "sequence", bundle.path, "chr1:10-24", "--bundle", "--output", output.path],
            environment: ["LUNGFISH_CONDA_ROOT": try stubCondaRoot().path]
        )

        XCTAssertEqual(run.status, 0, "\(run.stdout) \(run.stderr)")
        let manifest = try BundleManifest.load(from: output)
        XCTAssertEqual(manifest.variants.map(\.name), ["calls-mn"], "the track the viewer shows is in the bundle. \(run.stdout)")
        XCTAssertEqual(manifest.variants.map(\.variantCount), [2], "the calls at 12 and 20 of chr1:10-24")
        XCTAssertFalse(run.stdout.contains("variant track"), "no track is named as left out. \(run.stdout)")
    }

    func testARegionBundleNamesATrackWhoseChromosomeMatchesNothing() throws {
        let bundle = try makeBundle(variantTrack: "calls-x", contig: "segment-x", contigLength: 900)
        let output = root.appendingPathComponent("Extractions/Unplaced.lungfishref", isDirectory: true)

        let run = try runCLI(
            ["extract", "sequence", bundle.path, "chr1:10-24", "--bundle", "--output", output.path],
            environment: ["LUNGFISH_CONDA_ROOT": try stubCondaRoot().path]
        )

        XCTAssertEqual(run.status, 0, "the extraction still writes. \(run.stdout) \(run.stderr)")
        XCTAssertEqual(try BundleManifest.load(from: output).variants.map(\.name), [])
        XCTAssertTrue(
            run.stderr.contains("warning: calls-x: its variant database could not be copied into this bundle (its calls are on "
                + "segment-x, which matches no chromosome of the source bundle by name or by length"),
            "one standard error line names the track and why. \(run.stderr)"
        )
        XCTAssertTrue(run.stdout.contains("1 variant track is not in this bundle"), run.stdout)
        XCTAssertTrue(run.stdout.contains("and import the VCF again). Extract again."), run.stdout)
    }

    // MARK: - Runner, as in ExtractEscapingDatabasePathCLITests

    /// A conda root whose bgzip gzips its last argument and whose samtools writes a `.fai` for `faidx` and answers
    /// every other call with a version. The CLI reads the root from `LUNGFISH_CONDA_ROOT`, so the stand-ins win.
    func stubCondaRoot() throws -> URL {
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
    func runCLI(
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
