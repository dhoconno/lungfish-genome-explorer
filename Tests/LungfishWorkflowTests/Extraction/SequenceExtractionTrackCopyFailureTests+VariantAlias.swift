// SequenceExtractionTrackCopyFailureTests+VariantAlias.swift - An extracted bundle keeps the calls the viewer shows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-VARIANT-ZERO-CALL-ALIAS (BIO S1, ruling BIO-UNDER-RATED item 5). The viewer places a VCF chromosome named otherwise
// than the reference, such as MN908947.3 on an NC_045512.2 bundle, by its `##contig` length within 10 bp. The extraction placed
// it by name and then by its furthest call within 20% of the length, so a track whose calls all lay in the first half of the
// sequence copied none, and the track was dropped with no word. The extraction now places chromosomes as the viewer does, and
// a track whose calls lie only on chromosomes that match no chromosome of the bundle is named with the reason.
//
// The smallest input, counted by hand from the VCF lines below and not by LGE: the 60 bases of `sequence` as NC_045512.2, and
// four calls on MN908947.3 (`##contig` length 60) at 1-based 5 (T>A), 12 (G>T), 20 (C>G) and 27 (G>C), all in the first half.
// The region 10-24 (1-based, both ends in) holds the calls at 12 and 20 and no other, so the extracted bundle keeps 2 calls,
// at 0-based 2 and 10 of the region (11 - 9 and 19 - 9).

import LungfishCore
import LungfishIO
import XCTest
@testable import LungfishWorkflow

extension SequenceExtractionTrackCopyFailureTests {
    /// The 60 bases of `sequence` under the RefSeq name of SARS-CoV-2.
    static let refSeqChromosome = ChromosomeInfo(name: "NC_045512.2", length: 60, offset: 13, lineBases: 60, lineWidth: 61)

    /// A source variant database of four calls on `contig`, at 1-based 5, 12, 20 and 27, for one sample, with a `##contig`
    /// line of `contigLength` when it is given. The reference bases are those of `sequence`.
    func makeFirstHalfVariantDatabase(name: String, contig: String, contigLength: Int?) throws -> URL {
        let vcfURL = root.appendingPathComponent("\(name).vcf")
        try (["##fileformat=VCFv4.2"] + (contigLength.map { ["##contig=<ID=\(contig),length=\($0)>"] } ?? []) + [
            "##FORMAT=<ID=GT,Number=1,Type=String,Description=\"Genotype\">",
            "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1",
            "\(contig)\t5\t.\tT\tA\t50\tPASS\t.\tGT\t0/1",
            "\(contig)\t12\t.\tG\tT\t50\tPASS\t.\tGT\t1/1",
            "\(contig)\t20\t.\tC\tG\t50\tPASS\t.\tGT\t0/1",
            "\(contig)\t27\t.\tG\tC\t50\tPASS\t.\tGT\t1/1",
        ]).joined(separator: "\n").appending("\n").write(to: vcfURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("\(name).db")
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: databaseURL)
        return databaseURL
    }

    /// Builds the region bundle of the 1-based `from` to `to`, both ends in, of `chromosome`, on the builder's own track path,
    /// with the source `variants` and a source bundle of `bundleChromosomes`.
    func extractRegion(
        from: Int, to: Int, of chromosome: ChromosomeInfo, bundleChromosomes: [ChromosomeInfo],
        keepingVariants variants: [SequenceExtractionSourceVariantTrack]
    ) async throws -> (url: URL, leftOut: [AnnotationDatabase.LeftOutTrack]) {
        let output = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let bases = String(Array(Self.sequence)[(from - 1)..<to])
        let label = "\(chromosome.name):\(from)-\(to)"
        let request = SequenceExtractionBundleBuildRequest(
            result: LungfishCore.ExtractionResult(
                fastaHeader: label, nucleotideSequence: bases, proteinSequence: nil, sourceName: label,
                chromosome: chromosome.name, effectiveStart: from - 1, effectiveEnd: to, isReverseComplement: false),
            outputDirectory: output,
            sourceBundleName: "Source Ref",
            desiredBundleName: "Region",
            sourceBundleChromosomes: bundleChromosomes,
            sourceAnnotationTracks: [],
            sourceVariantTracks: variants,
            outsideSourceTracks: [],
            isConcatenated: false,
            commandContext: SequenceExtractionBundleCommandContext(
                workflowName: "fixture", toolName: "fixture", argv: ["fixture"],
                explicitOptions: [:], defaultOptions: [:], resolvedOptions: [:], inputURLs: []))
        let built = try await SequenceExtractionBundleBuilder(toolRunner: try makeStandInRunner())
            .buildBundleNamingLeftOutTracks(request: request)
        return (built.url, built.leftOutAnnotationTracks)
    }

    /// Every call of the region on MN908947.3, whose `##contig` length matches the 60 bases of NC_045512.2, is in the bundle,
    /// as the viewer shows them, with no track named as left out. Before the fix the track copied 0 calls and was dropped.
    func testCallsOnAChromosomeTheVCFNamesOtherwiseAreKeptWhenItsContigLengthMatches() async throws {
        let calls = try makeFirstHalfVariantDatabase(name: "calls-mn", contig: "MN908947.3", contigLength: 60)

        let run = try await extractRegion(
            from: 10, to: 24, of: Self.refSeqChromosome, bundleChromosomes: [Self.refSeqChromosome],
            keepingVariants: [.init(id: "track-mn", name: "calls mn", databaseURL: calls, variantType: .snp)])

        XCTAssertEqual(run.leftOut, [], "no track is left out")
        let manifest = try BundleManifest.load(from: run.url)
        XCTAssertEqual(manifest.variants.map(\.name), ["calls mn"], "the track the viewer shows is in the bundle")
        XCTAssertEqual(manifest.variants.map(\.variantCount), [2], "the calls at 12 and 20 of the region 10-24")
        let path = try XCTUnwrap(manifest.variants.first?.databasePath)
        let database = try VariantDatabase(url: run.url.appendingPathComponent(path))
        let kept = database.allChromosomes().flatMap { database.query(chromosome: $0, start: 0, end: 1_000) }
        XCTAssertEqual(kept.map(\.position), [2, 10], "at the region's own coordinates")
        XCTAssertEqual(kept.map { "\($0.ref)>\($0.alt)" }, ["G>T", "C>G"])
        XCTAssertNil(try recordedLeftOutTracks(in: run.url), "the record writes no left-out key")
    }

    /// A track whose calls lie only on a chromosome that matches no chromosome of the bundle by name, by its `##contig`
    /// length or by its furthest call keeps no call, so the viewer shows none of them either. It is named with the reason,
    /// and the track beside it is kept.
    func testATrackWhoseChromosomeMatchesNoBundleChromosomeIsNamedWithTheReason() async throws {
        let placed = try makeFirstHalfVariantDatabase(name: "calls-a", contig: "NC_045512.2", contigLength: 60)
        let unplaced = try makeFirstHalfVariantDatabase(name: "calls-x", contig: "segment-x", contigLength: 900)

        let run = try await extractRegion(
            from: 10, to: 24, of: Self.refSeqChromosome, bundleChromosomes: [Self.refSeqChromosome],
            keepingVariants: [
                .init(id: "track-a", name: "calls a", databaseURL: placed, variantType: .snp),
                .init(id: "track-x", name: "calls x", databaseURL: unplaced, variantType: .snp),
            ])

        XCTAssertEqual(run.leftOut.map(\.name), ["calls x"], "the track that keeps no call is named")
        XCTAssertEqual(run.leftOut.first?.isVariantTrack, true, "as a variant track")
        XCTAssertEqual(try BundleManifest.load(from: run.url).variants.map(\.name), ["calls a"])
        XCTAssertEqual(try recordedLeftOutTracks(in: run.url), .array([.string("calls x")]), "the record names it")
        XCTAssertEqual(
            closingWords(of: run),
            "Bundle ready. 1 variant track is not in this bundle, because its variant database could not be copied into this "
                + "bundle: calls x (its calls are on segment-x, which matches no chromosome of the source bundle by name or by "
                + "length, so the viewer does not show them on NC_045512.2 either. Name its chromosomes as the bundle does, or "
                + "give each a ##contig line with its length, and import the VCF again). Extract again."
        )
    }

    /// A track is named only when it maps no call at all (EXTRACTVAR review, SF-1). This track holds one call on `chr2`, a
    /// chromosome of the bundle, and one on `segment-x`, which matches no chromosome of the bundle. The region of `chr1`
    /// holds none of its calls, and nothing of the track was left out, since its calls on `chr2` sit where the bundle
    /// shows them. Naming it would tell a person to import the VCF again for nothing. Counted by hand from the two VCF
    /// lines below, not by LGE. The track has 2 calls, none on `chr1`, so the bundle of `chr1` 10-24 has no variant track
    /// and no track is named.
    func testATrackWithCallsOnAnotherBundleChromosomeAndAnUnplacedOneIsNotNamed() async throws {
        let secondChromosome = ChromosomeInfo(name: "chr2", length: 80, offset: 73, lineBases: 80, lineWidth: 81)
        let vcfURL = root.appendingPathComponent("calls-mixed.vcf")
        try [
            "##fileformat=VCFv4.2",
            "##contig=<ID=chr2,length=80>",
            "##contig=<ID=segment-x,length=900>",
            "##FORMAT=<ID=GT,Number=1,Type=String,Description=\"Genotype\">",
            "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1",
            "chr2\t5\t.\tA\tG\t50\tPASS\t.\tGT\t0/1",
            "segment-x\t5\t.\tA\tG\t50\tPASS\t.\tGT\t0/1",
        ].joined(separator: "\n").appending("\n").write(to: vcfURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("calls-mixed.db")
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: databaseURL)

        let run = try await extractRegion(
            from: 10, to: 24, of: Self.chromosome, bundleChromosomes: [Self.chromosome, secondChromosome],
            keepingVariants: [.init(id: "track-mixed", name: "calls mixed", databaseURL: databaseURL, variantType: .snp)])

        XCTAssertEqual(run.leftOut, [], "a track with calls on another chromosome of the bundle is not named")
        XCTAssertEqual(try BundleManifest.load(from: run.url).variants.map(\.name), [], "it has no call in the region")
    }
}
