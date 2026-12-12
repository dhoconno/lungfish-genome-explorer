// SequenceExtractionTrackCopyFailureTests.swift - An extracted bundle names the source track whose copy failed
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-TRACK-COPY-FAIL-LOG-ONLY (S3). The builder opens each source annotation track before the build and names the
// ones it cannot read, so the run's words and its record say the new bundle lacks them. A track that opened and then
// failed to copy into the new bundle wrote a log line and nothing else, so the bundle lacked its features with no word
// where a person reads. The failed track is now named with the others. Each case runs the track path against a stand-in
// bgzip and samtools in a stand-in home, so no real tool is needed.
//
// EXTRACT-VARIANT-COPY-FAIL-LOG-ONLY (S2). A source variant track whose database could not be opened or whose copy
// failed was skipped the same way, so the new bundle lacked its calls and a reader could take the region for call-free.
// It is now named with the others. The one `LeftOutTrack` carries `isVariantTrack`, so the words call it a variant track,
// and a variant database a newer version of Lungfish made says to update Lungfish (backlog-zero NEWERDB).

import LungfishCore
import LungfishIO
import LungfishTestSupport
import SQLite3
import XCTest
@testable import LungfishWorkflow

final class SequenceExtractionTrackCopyFailureTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "extraction-track-copy-failure")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// 60 bases of `chr1`.
    static let sequence = "ACGTTGCAACGGATCCATGCAAGCTTGACCTAGGTACCGAATTCGGCCATGGCATGCAAT"
    static let chromosome = ChromosomeInfo(name: "chr1", length: 60, offset: 6, lineBases: 60, lineWidth: 61)

    /// A track id longer than a file name can be. The copy names its files after the track's id, so the copy of a track
    /// with this id throws, as a full disk or a folder that cannot be written would make any copy throw, while the track's
    /// own database still opens.
    static let unwritableTrackID = String(repeating: "b", count: 300)

    /// A runner whose managed bgzip gzips its last argument and whose samtools writes a `.fai` for `faidx` and answers
    /// every other call with a version, the stand-ins `AnnotationLeftOutTrackCLITests` runs the CLI against.
    func makeStandInRunner() throws -> NativeToolRunner {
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
    func makeSourceDatabase(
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

    /// A source variant database of two calls on `contig`, at 1-based 10 and 30, for one sample. The reference bases
    /// are those of `sequence`. The `##contig` line gives the length of `chr1`, so a contig named otherwise is placed on
    /// `chr1` by that length, as the viewer places it (EXTRACT-VARIANT-ZERO-CALL-ALIAS), though both calls lie in the
    /// first half of the 60 bases.
    func makeSourceVariantDatabase(name: String, contig: String = "chr1") throws -> URL {
        let vcfURL = root.appendingPathComponent("\(name).vcf")
        try [
            "##fileformat=VCFv4.2",
            "##contig=<ID=\(contig),length=60>",
            "##FORMAT=<ID=GT,Number=1,Type=String,Description=\"Genotype\">",
            "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1",
            "\(contig)\t10\t.\tC\tT\t50\tPASS\t.\tGT\t0/1",
            "\(contig)\t30\t.\tC\tA\t40\tPASS\t.\tGT\t1/1",
        ].joined(separator: "\n").appending("\n").write(to: vcfURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("\(name).db")
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: databaseURL)
        return databaseURL
    }

    /// Builds the region bundle of the whole contig with the source `tracks` and `variants`, on the builder's own track
    /// path.
    func extractWholeContig(
        keeping tracks: [SequenceExtractionSourceAnnotationTrack] = [],
        keepingVariants variants: [SequenceExtractionSourceVariantTrack] = [],
        joined: Bool = false,
        outside: [AnnotationDatabase.LeftOutTrack] = [],
        bundleChromosomes: [ChromosomeInfo] = [SequenceExtractionTrackCopyFailureTests.chromosome]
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
            sourceBundleChromosomes: bundleChromosomes,
            sourceAnnotationTracks: tracks,
            sourceVariantTracks: variants,
            outsideSourceTracks: outside,
            isConcatenated: joined,
            commandContext: SequenceExtractionBundleCommandContext(
                workflowName: "fixture", toolName: "fixture", argv: ["fixture"],
                explicitOptions: [:], defaultOptions: [:], resolvedOptions: [:], inputURLs: []))
        let built = try await SequenceExtractionBundleBuilder(toolRunner: try makeStandInRunner())
            .buildBundleNamingLeftOutTracks(request: request)
        return (built.url, built.leftOutAnnotationTracks)
    }

    /// The `left_out_tracks` the new bundle's record holds, or nil when the record writes no such key.
    func recordedLeftOutTracks(in bundleURL: URL) throws -> ParameterValue? {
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

        XCTAssertEqual(run.leftOut.map(\.id), [Self.unwritableTrackID], "the track that failed to copy is named")
        XCTAssertNotNil(run.leftOut.first?.copyFailure, "with the reason the copy failed with")
        XCTAssertEqual(
            try BundleManifest.load(from: run.url).annotations.map(\.name), ["genes a"],
            "the healthy track is still copied and the failed one is not in the bundle")
        XCTAssertEqual(
            try recordedLeftOutTracks(in: run.url), .array([.string("genes b")]), "the record names the missing track")
        let words = SequenceExtractionPipeline.BuildOutcome(bundleURL: run.url, leftOutTracks: run.leftOut).completionMessage
        XCTAssertTrue(words.contains("genes b"), "the run's closing words name the track. \(words)")
        XCTAssertTrue(words.hasSuffix("). Extract again."), "the words give the reason and say to extract again. \(words)")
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

    // MARK: - Variant tracks (EXTRACT-VARIANT-COPY-FAIL-LOG-ONLY)

    /// The variant track whose copy throws is returned by name, the variant track beside it is still copied, and the
    /// record and the run's closing words name the one that is not in the bundle.
    func testAVariantTrackWhoseCopyFailsIsNamedAsLeftOutAndTheOtherTrackIsKept() async throws {
        let healthy = try makeSourceVariantDatabase(name: "calls-a")
        let failing = try makeSourceVariantDatabase(name: "calls-b")

        let run = try await extractWholeContig(keepingVariants: [
            .init(id: "track-va", name: "calls a", databaseURL: healthy, variantType: .snp),
            .init(id: Self.unwritableTrackID, name: "calls b", databaseURL: failing, variantType: .snp),
        ])

        XCTAssertEqual(run.leftOut.map(\.id), [Self.unwritableTrackID], "the variant track that failed to copy is named")
        XCTAssertEqual(run.leftOut.first?.isVariantTrack, true, "as a variant track")
        XCTAssertNotNil(run.leftOut.first?.copyFailure, "with the reason the copy failed with")
        XCTAssertEqual(
            try BundleManifest.load(from: run.url).variants.map(\.name), ["calls a"],
            "the healthy variant track is still copied and the failed one is not in the bundle")
        XCTAssertEqual(
            try recordedLeftOutTracks(in: run.url), .array([.string("calls b")]), "the record names the missing track")
        let words = SequenceExtractionPipeline.BuildOutcome(bundleURL: run.url, leftOutTracks: run.leftOut).completionMessage
        XCTAssertTrue(words.contains("calls b"), "the run's closing words name the track. \(words)")
        XCTAssertTrue(words.hasSuffix("). Extract again."), "the words give the reason and say to extract again. \(words)")
    }

    /// An annotation track the build could not open, an annotation track whose copy failed, a variant database that
    /// cannot be opened and a variant track whose copy failed are each named once, and the record keeps the names in
    /// the order the run found them, the annotation tracks first and the variant tracks after.
    func testEveryLeftOutTrackIsNamedOnceInTheOrderTheRunFoundIt() async throws {
        let healthyGenes = try makeSourceDatabase(name: "genes-a", gene: "geneA", start: 0, end: 12)
        let failingGenes = try makeSourceDatabase(name: "genes-b", gene: "geneB", start: 12, end: 24)
        let healthyCalls = try makeSourceVariantDatabase(name: "calls-a")
        let failingCalls = try makeSourceVariantDatabase(name: "calls-b")

        let run = try await extractWholeContig(
            keeping: [
                .init(id: "track-m", name: "genes m", databaseURL: root.appendingPathComponent("gone.db"), annotationType: .gene),
                .init(id: "track-a", name: "genes a", databaseURL: healthyGenes, annotationType: .gene),
                .init(id: Self.unwritableTrackID, name: "genes b", databaseURL: failingGenes, annotationType: .gene),
            ],
            keepingVariants: [
                .init(id: "track-vm", name: "calls m", databaseURL: root.appendingPathComponent("gone-calls.db"), variantType: .snp),
                .init(id: "track-va", name: "calls a", databaseURL: healthyCalls, variantType: .snp),
                .init(id: Self.unwritableTrackID + "-calls", name: "calls b", databaseURL: failingCalls, variantType: .snp),
            ])

        XCTAssertEqual(run.leftOut.map(\.name), ["genes m", "genes b", "calls m", "calls b"], "each track is named once")
        let manifest = try BundleManifest.load(from: run.url)
        XCTAssertEqual(manifest.annotations.map(\.name), ["genes a"])
        XCTAssertEqual(manifest.variants.map(\.name), ["calls a"])
        XCTAssertEqual(
            try recordedLeftOutTracks(in: run.url),
            .array([.string("genes m"), .string("genes b"), .string("calls m"), .string("calls b")]))
    }

    /// EXTRACT-VARIANT-ZERO-CALL-ALIAS moved this pin. `calls z` names its contig `chr2` with a `##contig` length of 60,
    /// the length of `chr1`, and the viewer shows its calls on `chr1` by that length. The extraction dropped the track with
    /// no word, since both calls lie in the first half of the contig. It keeps both calls now, as the viewer shows them.
    func testAVariantTrackWhoseContigOnlyItsLengthPlacesIsKept() async throws {
        let healthy = try makeSourceVariantDatabase(name: "calls-a")
        let renamed = try makeSourceVariantDatabase(name: "calls-z", contig: "chr2")

        let run = try await extractWholeContig(keepingVariants: [
            .init(id: "track-va", name: "calls a", databaseURL: healthy, variantType: .snp),
            .init(id: "track-vz", name: "calls z", databaseURL: renamed, variantType: .snp),
        ])

        XCTAssertEqual(run.leftOut, [], "no track is left out")
        let manifest = try BundleManifest.load(from: run.url)
        XCTAssertEqual(manifest.variants.map(\.name), ["calls a", "calls z"], "the track the viewer shows on chr1 is kept")
        XCTAssertEqual(manifest.variants.map(\.variantCount), [2, 2], "with both of its calls")
        XCTAssertNil(try recordedLeftOutTracks(in: run.url), "the record writes no left-out key")
    }

    /// A variant track whose calls lie on another chromosome of the source bundle has no call in the region, which the
    /// viewer shows too, so it is skipped on purpose. It is not a failure and nothing names it.
    func testAVariantTrackWithNoCallOnTheExtractedChromosomeIsNotNamed() async throws {
        let healthy = try makeSourceVariantDatabase(name: "calls-a")
        let elsewhere = try makeSourceVariantDatabase(name: "calls-z", contig: "chr2")
        let chr2 = ChromosomeInfo(name: "chr2", length: 80, offset: 74, lineBases: 80, lineWidth: 81)

        let run = try await extractWholeContig(
            keepingVariants: [
                .init(id: "track-va", name: "calls a", databaseURL: healthy, variantType: .snp),
                .init(id: "track-vz", name: "calls z", databaseURL: elsewhere, variantType: .snp),
            ],
            bundleChromosomes: [Self.chromosome, chr2])

        XCTAssertEqual(run.leftOut, [], "a variant track that keeps no call in the region is not a track that failed")
        XCTAssertEqual(try BundleManifest.load(from: run.url).variants.map(\.name), ["calls a"])
        XCTAssertNil(try recordedLeftOutTracks(in: run.url), "the record writes no left-out key")
    }

    // MARK: - The kind of a track and a database a newer version made (backlog-zero NEWERDB, rows 2 and 3)

    /// The words the run ends on, as `extract sequence --bundle` says them.
    func closingWords(of run: (url: URL, leftOut: [AnnotationDatabase.LeftOutTrack])) -> String {
        SequenceExtractionPipeline.BuildOutcome(bundleURL: run.url, leftOutTracks: run.leftOut).completionMessage
    }

    /// VARIANT-TRACK-LEFTOUT-WORDS-SAY-ANNOTATION. A variant track whose copy failed was called an annotation track, its
    /// annotation database was said to be missing, and the remedy was to import those annotations again, which does not
    /// bring the variants back. It is a variant track with a variant remedy.
    func testAVariantTrackWhoseCopyFailsIsCalledAVariantTrack() async throws {
        let healthy = try makeSourceVariantDatabase(name: "calls-a")
        let failing = try makeSourceVariantDatabase(name: "calls-b")

        let run = try await extractWholeContig(keepingVariants: [
            .init(id: "track-va", name: "calls a", databaseURL: healthy, variantType: .snp),
            .init(id: Self.unwritableTrackID, name: "calls b", databaseURL: failing, variantType: .snp),
        ])

        let words = closingWords(of: run)
        XCTAssertTrue(
            words.hasPrefix(
                "Bundle ready. 1 variant track is not in this bundle, because its variant database could not be copied into "
                    + "this bundle: calls b ("),
            words)
        XCTAssertFalse(words.contains("annotation"), "a variant track is called a variant track. \(words)")
    }

    /// EXTRACT-COPY-FAIL-WORDS-SAY-UNREADABLE. The copy opens a variant database through the reader, which refuses one a
    /// newer version of Lungfish made, and the track came back with no reason, so the words said it was unreadable. They
    /// say to update Lungfish.
    func testAVariantDatabaseMadeByANewerVersionSaysToUpdateLungfish() async throws {
        let healthy = try makeSourceVariantDatabase(name: "calls-a")
        let newer = try makeSourceVariantDatabase(name: "calls-n")
        try setSchemaVersion(4, of: newer)

        let run = try await extractWholeContig(keepingVariants: [
            .init(id: "track-va", name: "calls a", databaseURL: healthy, variantType: .snp),
            .init(id: "track-vn", name: "calls n", databaseURL: newer, variantType: .snp),
        ])

        XCTAssertEqual(
            closingWords(of: run),
            "Bundle ready. 1 variant track is not in this bundle, because its variant database was made by a newer version of "
                + "Lungfish: calls n. Update Lungfish and open the bundle again. Then extract again."
        )
        XCTAssertEqual(try BundleManifest.load(from: run.url).variants.map(\.name), ["calls a"])
    }

    /// An annotation database a newer version made is found when the build opens the source tracks, before any copy, so it
    /// already says to update Lungfish. This pin passes at the base.
    func testAnAnnotationDatabaseMadeByANewerVersionAlreadySaysToUpdateLungfish() async throws {
        let healthy = try makeSourceDatabase(name: "genes-a", gene: "geneA", start: 0, end: 12)
        let newer = try makeSourceDatabase(name: "genes-n", gene: "geneN", start: 12, end: 24)
        try setSchemaVersion(99, of: newer)

        let run = try await extractWholeContig(keeping: [
            .init(id: "track-a", name: "genes a", databaseURL: healthy, annotationType: .gene),
            .init(id: "track-n", name: "genes n", databaseURL: newer, annotationType: .gene),
        ])

        XCTAssertEqual(
            closingWords(of: run),
            "Bundle ready. 1 annotation track is not in this bundle, because its annotation database was made by a newer "
                + "version of Lungfish: genes n. Update Lungfish and open the bundle again. Then extract again."
        )
    }

    /// Gives the database at `url` the `schema_version` of a newer version of Lungfish, which the reader refuses.
    func setSchemaVersion(_ version: Int, of url: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(
            sqlite3_exec(db, "UPDATE db_metadata SET value = '\(version)' WHERE key = 'schema_version'", nil, nil, nil),
            SQLITE_OK
        )
    }
}
