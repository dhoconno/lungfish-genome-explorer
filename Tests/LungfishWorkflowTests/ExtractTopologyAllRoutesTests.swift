// ExtractTopologyAllRoutesTests.swift - A feature across the origin of a circular record, on the extractor and builders
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX (S1). On a circular record a feature that crosses the origin was taken as the
// linear box from its lowest to its highest coordinate, or refused, on every route but Copy as FASTA. These are the
// extractor and bundle-builder cases. The record is 5,000 bases from a fixed generator, and every expected base string
// was read from the same record written as FASTA, with `python3 -I build/lane/topo_fasta.py` (lane C-TOPO report).

import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

final class ExtractTopologyAllRoutesTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "extract-topology-all-routes")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The 5,000 bases of `topo`: x = (x * 1103515245 + 12345) mod 2^31 from 37, each base "ACGT"[(x >> 16) & 3].
    static let bases: String = {
        var x: UInt64 = 37
        let letters = Array("ACGT")
        return String((0..<5000).map { _ -> Character in
            x = (x &* 1_103_515_245 &+ 12_345) % 2_147_483_648
            return letters[Int((x >> 16) & 3)]
        })
    }()

    /// Bases 4,990 to 5,000 and then 1 to 10, read from the FASTA by `python3 -I`.
    static let acrossTheOrigin = "GTTAGCGCGCCCAACGTGTGA"

    /// The record as GenBank text, circular, with the gene `join(4990..5000,1..10)`.
    static func genBankText(topology: String = "circular") -> String {
        var origin = ""
        let letters = Array(bases.lowercased())
        for lineStart in stride(from: 0, to: letters.count, by: 60) {
            let line = letters[lineStart..<min(lineStart + 60, letters.count)]
            let groups = stride(from: 0, to: line.count, by: 10).map { offset in
                String(line.dropFirst(offset).prefix(10))
            }
            origin += String(repeating: " ", count: 9 - String(lineStart + 1).count) + "\(lineStart + 1) "
                + groups.joined(separator: " ") + "\n"
        }
        return """
        LOCUS       topo                    5000 bp    DNA     \(topology)   SYN 06-DEC-2026
        DEFINITION  Lane C-TOPO test record.
        ACCESSION   topo
        VERSION     topo.1
        FEATURES             Location/Qualifiers
             source          1..5000
             gene            join(4990..5000,1..10)
                             /gene="geneA"
        ORIGIN
        \(origin)//

        """
    }

    /// The gene as the GenBank reader gives it, with its location text kept.
    func readGene() async throws -> SequenceAnnotation {
        let url = root.appendingPathComponent("topo.gb")
        try Self.genBankText().write(to: url, atomically: true, encoding: .utf8)
        let records = try await GenBankReader(url: url).readAllRecoveringAnnotations().records
        return try XCTUnwrap(records.first?.annotations.first { $0.type == .gene })
    }

    static var provider: SequenceExtractor.SequenceProvider {
        { _, start, end in
            let clampedStart = max(0, start), clampedEnd = min(bases.count, end)
            guard clampedStart < clampedEnd else { return nil }
            return String(Array(bases)[clampedStart..<clampedEnd])
        }
    }

    // MARK: - The extractor

    /// The lane's red test. With Concatenate Exons off the gene gives bases 4,990 to 5,000 and then 1 to 10, and the
    /// header region that the record and the bundle's description keep ends `:4990-10`.
    func testAGeneAcrossTheOriginOfACircularRecordExtractsTheLast11ThenTheFirst10Bases() async throws {
        let gene = try await readGene()
        let request = ExtractionRequest.defaultAnnotationRequest(for: gene, isCircular: true)
        XCTAssertFalse(request.concatenateExons, "a gene is not joined, so Concatenate Exons is off")

        let result = try SequenceExtractor.extract(request: request, sequenceProvider: Self.provider, chromosomeLength: 5000)

        XCTAssertEqual(result.nucleotideSequence, Self.acrossTheOrigin)
        XCTAssertEqual(result.headerRegion, "topo:4990-10", "the span runs from 4,990 across the origin to 10")
        XCTAssertTrue(result.fastaHeader.contains("topo:4990-5000 and topo:1-10 across the origin"), result.fastaHeader)
    }

    /// A region of a circular record takes a 5' flank from the record's end, across the origin.
    func testARegionAtTheStartOfACircularRecordTakesItsFlankFromTheEnd() throws {
        let request = ExtractionRequest(
            source: .region(chromosome: "topo", start: 0, end: 10), flank5Prime: 5, isCircular: true
        )
        let result = try SequenceExtractor.extract(request: request, sequenceProvider: Self.provider, chromosomeLength: 5000)
        XCTAssertEqual(result.nucleotideSequence, "GCGCCCAACGTGTGA")
        XCTAssertEqual(result.headerRegion, "topo:4996-10")
    }

    /// A region at the end of a circular record takes a 3' flank from its start, and a linear record stops at its end.
    func testARegionAtTheEndTakesItsFlankFromTheStartOnlyOnACircularRecord() throws {
        let circular = try SequenceExtractor.extract(
            request: ExtractionRequest(source: .region(chromosome: "topo", start: 4990, end: 5000), flank3Prime: 5, isCircular: true),
            sequenceProvider: Self.provider, chromosomeLength: 5000
        )
        XCTAssertEqual(circular.nucleotideSequence, "TTAGCGCGCCCAACG")
        let linear = try SequenceExtractor.extract(
            request: ExtractionRequest(source: .region(chromosome: "topo", start: 4990, end: 5000), flank3Prime: 5),
            sequenceProvider: Self.provider, chromosomeLength: 5000
        )
        XCTAssertEqual(linear.nucleotideSequence, "TTAGCGCGCC")
        XCTAssertEqual(linear.headerRegion, "topo:4991-5000")
    }

    // MARK: - The bundle builder's tracks

    /// The extracted bundle of the gene across the origin keeps the source features of both pieces, at the new
    /// sequence's coordinates: the gene whole, a feature on the high piece and a feature on the low piece.
    func testABundleAcrossTheOriginKeepsTheFeaturesOfBothPieces() async throws {
        let bedURL = root.appendingPathComponent("genes.bed")
        let rows = [
            ["topo", "0", "5000", "geneA", "0", "+", "0", "5000", "0", "2", "10,11,", "0,4989,", "gene", "ID=geneA"],
            ["topo", "2", "6", "low", "0", "+", "2", "6", "0", "1", "4,", "0,", "misc_feature", "ID=low"],
            ["topo", "4995", "4998", "high", "0", "+", "4995", "4998", "0", "1", "3,", "0,", "misc_feature", "ID=high"],
            ["topo", "100", "200", "outside", "0", "+", "100", "200", "0", "1", "100,", "0,", "misc_feature", "ID=outside"],
        ]
        try rows.map { $0.joined(separator: "\t") }.joined(separator: "\n").appending("\n")
            .write(to: bedURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("genes.db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: databaseURL)

        let output = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let request = SequenceExtractionBundleBuildRequest(
            result: LungfishCore.ExtractionResult(
                fastaHeader: "geneA [topo:4990-5000 and topo:1-10 across the origin, 1-based]",
                nucleotideSequence: Self.acrossTheOrigin, proteinSequence: nil, sourceName: "geneA", chromosome: "topo",
                effectiveStart: 4989, effectiveEnd: 10, isReverseComplement: false),
            outputDirectory: output,
            sourceBundleName: "Topo",
            desiredBundleName: "geneA",
            sourceBundleChromosomes: [ChromosomeInfo(name: "topo", length: 5000, offset: 6, lineBases: 5000, lineWidth: 5001)],
            sourceAnnotationTracks: [SequenceExtractionSourceAnnotationTrack(
                id: "genes", name: "genes", databaseURL: databaseURL, annotationType: .gene)],
            isConcatenated: false,
            commandContext: SequenceExtractionBundleCommandContext(
                workflowName: "fixture", toolName: "fixture", argv: ["fixture"],
                explicitOptions: [:], defaultOptions: [:], resolvedOptions: [:], inputURLs: []))
        let built = try await SequenceExtractionBundleBuilder(toolRunner: try makeStandInRunner())
            .buildBundleNamingLeftOutTracks(request: request)

        let manifest = try BundleManifest.load(from: built.url)
        let track = try XCTUnwrap(manifest.annotations.first, "the bundle keeps the track")
        let database = try AnnotationDatabase(url: built.url.appendingPathComponent(try XCTUnwrap(track.databasePath)))
        let kept = database.queryByRegion(chromosome: database.allChromosomes().first ?? "", start: 0, end: 21, limit: 100)
        let spans = Dictionary(kept.map { ($0.name, [$0.start, $0.end]) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(spans, ["geneA": [0, 21], "high": [6, 9], "low": [13, 17]], "\(kept)")
        XCTAssertEqual(kept.filter { $0.name == "geneA" }.count, 1, "the gene is one feature, not one a piece")
    }

    /// A runner whose managed bgzip gzips its last argument and whose samtools writes a `.fai` for `faidx`, as
    /// `SequenceExtractionTrackCopyFailureTests` uses, so no real tool is needed.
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
}
