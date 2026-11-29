// SequenceExtractionTrackCopyFailureTests.swift - An extracted bundle names the source track whose copy failed
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-TRACK-COPY-FAIL-LOG-ONLY (S3). The builder opens each source annotation track before the build and names the
// ones it cannot read, so the run's words and its record say the new bundle lacks them. A track that opened and then
// failed to copy into the new bundle wrote a log line and nothing else, so the bundle lacked its features with no word
// where a person reads. The failed track is now named with the others. Each case runs the track path against a stand-in
// bgzip and samtools in a stand-in home, so no real tool is needed.

import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

final class SequenceExtractionTrackCopyFailureTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "extraction-track-copy-failure")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// 60 bases of `chr1`.
    private static let sequence = "ACGTTGCAACGGATCCATGCAAGCTTGACCTAGGTACCGAATTCGGCCATGGCATGCAAT"
    private static let chromosome = ChromosomeInfo(name: "chr1", length: 60, offset: 6, lineBases: 60, lineWidth: 61)

    /// A track id longer than a file name can be. The copy names its files after the track's id, so the copy of a track
    /// with this id throws, as a full disk or a folder that cannot be written would make any copy throw, while the track's
    /// own database still opens.
    private static let unwritableTrackID = String(repeating: "b", count: 300)

    /// A runner whose managed bgzip gzips its last argument and whose samtools writes a `.fai` for `faidx` and answers
    /// every other call with a version, the stand-ins `AnnotationLeftOutTrackCLITests` runs the CLI against.
    private func makeStandInRunner() throws -> NativeToolRunner {
        let home = root.appendingPathComponent("home", isDirectory: true)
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
        for (environment, executable, script) in [("htslib", "bgzip", bgzip), ("samtools", "samtools", samtools)] {
            let directory = home.appendingPathComponent(".lungfish/conda/envs/\(environment)/bin", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(executable)
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview)
    }

    /// A source annotation database of one gene at `start` to `end` on `chromosome`.
    private func makeSourceDatabase(
        name: String, gene: String, chromosome: String = "chr1", start: Int, end: Int
    ) throws -> URL {
        let bedURL = root.appendingPathComponent("\(name).bed")
        try [
            chromosome, "\(start)", "\(end)", gene, "0", "+", "\(start)", "\(end)", "0", "1", "\(end - start)", "0", "gene",
            "ID=\(gene);Name=\(gene)",
        ].joined(separator: "\t").appending("\n").write(to: bedURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("\(name).db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: databaseURL)
        return databaseURL
    }

    /// Builds the region bundle of the whole contig with the source `tracks`, on the builder's own track path.
    private func extractWholeContig(
        keeping tracks: [SequenceExtractionSourceAnnotationTrack]
    ) async throws -> (url: URL, leftOut: [AnnotationDatabase.LeftOutTrack]) {
        let output = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let request = SequenceExtractionBundleBuildRequest(
            result: LungfishCore.ExtractionResult(
                fastaHeader: "chr1:1-60", nucleotideSequence: Self.sequence, proteinSequence: nil,
                sourceName: "chr1:1-60", chromosome: "chr1", effectiveStart: 0, effectiveEnd: 60,
                isReverseComplement: false),
            outputDirectory: output,
            sourceBundleName: "Source Ref",
            desiredBundleName: "Region",
            sourceBundleChromosomes: [Self.chromosome],
            sourceAnnotationTracks: tracks,
            commandContext: SequenceExtractionBundleCommandContext(
                workflowName: "fixture", toolName: "fixture", argv: ["fixture"],
                explicitOptions: [:], defaultOptions: [:], resolvedOptions: [:], inputURLs: []))
        let built = try await SequenceExtractionBundleBuilder(toolRunner: try makeStandInRunner())
            .buildBundleNamingLeftOutTracks(request: request)
        return (built.url, built.leftOutAnnotationTracks)
    }

    /// The `left_out_tracks` the new bundle's record holds, or nil when the record writes no such key.
    private func recordedLeftOutTracks(in bundleURL: URL) throws -> ParameterValue? {
        let envelope = try ProvenanceJSON.decoder.decode(
            ProvenanceEnvelope.self,
            from: Data(contentsOf: bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)))
        return envelope.options.resolvedDefaults[AnnotationDatabase.LeftOutWords.provenanceKey]
    }

    /// The track whose copy throws is returned by name, the track beside it is still copied, and the record and the
    /// run's closing words name the one that is not in the bundle.
    func testATrackWhoseCopyFailsIsNamedAsLeftOutAndTheOtherTrackIsKept() async throws {
        let healthy = try makeSourceDatabase(name: "genes-a", gene: "geneA", start: 0, end: 12)
        let failing = try makeSourceDatabase(name: "genes-b", gene: "geneB", start: 12, end: 24)

        let run = try await extractWholeContig(keeping: [
            .init(id: "track-a", name: "genes a", databaseURL: healthy, annotationType: .gene),
            .init(id: Self.unwritableTrackID, name: "genes b", databaseURL: failing, annotationType: .gene),
        ])

        XCTAssertEqual(
            run.leftOut, [AnnotationDatabase.LeftOutTrack(id: Self.unwritableTrackID, name: "genes b")],
            "the track that failed to copy is named")
        XCTAssertEqual(
            try BundleManifest.load(from: run.url).annotations.map(\.name), ["genes a"],
            "the healthy track is still copied and the failed one is not in the bundle")
        XCTAssertEqual(
            try recordedLeftOutTracks(in: run.url), .array([.string("genes b")]), "the record names the missing track")
        let words = SequenceExtractionPipeline.BuildOutcome(bundleURL: run.url, leftOutTracks: run.leftOut).completionMessage
        XCTAssertTrue(words.contains("genes b"), "the run's closing words name the track. \(words)")
        XCTAssertTrue(words.hasSuffix("Then extract again."), "the words say to extract again. \(words)")
    }

    /// A track the build could not open and a track whose copy failed are both named, each once, and the record keeps
    /// the names in the order the run found them.
    func testAMissingDatabaseAndAFailedCopyAreBothNamedOnce() async throws {
        let healthy = try makeSourceDatabase(name: "genes-a", gene: "geneA", start: 0, end: 12)
        let failing = try makeSourceDatabase(name: "genes-b", gene: "geneB", start: 12, end: 24)
        let missing = root.appendingPathComponent("gone.db")

        let run = try await extractWholeContig(keeping: [
            .init(id: "track-m", name: "genes m", databaseURL: missing, annotationType: .gene),
            .init(id: "track-a", name: "genes a", databaseURL: healthy, annotationType: .gene),
            .init(id: Self.unwritableTrackID, name: "genes b", databaseURL: failing, annotationType: .gene),
        ])

        XCTAssertEqual(run.leftOut.map(\.name), ["genes m", "genes b"], "each track is named once")
        XCTAssertEqual(try BundleManifest.load(from: run.url).annotations.map(\.name), ["genes a"])
        XCTAssertEqual(try recordedLeftOutTracks(in: run.url), .array([.string("genes m"), .string("genes b")]))
    }

    /// A track with no feature in the region is skipped on purpose, so it is not a failure and nothing names it.
    func testATrackWithNoFeatureInTheRegionIsNotNamed() async throws {
        let healthy = try makeSourceDatabase(name: "genes-a", gene: "geneA", start: 0, end: 12)
        let elsewhere = try makeSourceDatabase(name: "genes-z", gene: "geneZ", chromosome: "chr2", start: 0, end: 12)

        let run = try await extractWholeContig(keeping: [
            .init(id: "track-a", name: "genes a", databaseURL: healthy, annotationType: .gene),
            .init(id: "track-z", name: "genes z", databaseURL: elsewhere, annotationType: .gene),
        ])

        XCTAssertEqual(run.leftOut, [], "a track that keeps no feature in the region is not a track that failed")
        XCTAssertEqual(try BundleManifest.load(from: run.url).annotations.map(\.name), ["genes a"])
        XCTAssertNil(try recordedLeftOutTracks(in: run.url), "the record writes no left-out key")
    }
}
