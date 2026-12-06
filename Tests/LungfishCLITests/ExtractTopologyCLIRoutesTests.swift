// ExtractTopologyCLIRoutesTests.swift - extract sequence takes the record's topology on every route
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX (S1), the CLI cases. `extract sequence --bundle` read no topology, so a feature
// across the origin of a circular bundle stopped with no single span and a region's flank stopped at the origin. The
// expected bases were read from the same 5,000-base record written as FASTA, with `python3 -I` (lane C-TOPO report).

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI
import LungfishCore
import LungfishIO
import LungfishWorkflow

final class ExtractTopologyCLIRoutesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("extract-topology-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The 5,000 bases of `topo`: x = (x * 1103515245 + 12345) mod 2^31 from 37, each base "ACGT"[(x >> 16) & 3].
    private static let bases: String = {
        var x: UInt64 = 37
        let letters = Array("ACGT")
        return String((0..<5000).map { _ -> Character in
            x = (x &* 1_103_515_245 &+ 12_345) % 2_147_483_648
            return letters[Int((x >> 16) & 3)]
        })
    }()

    /// Bases 4,990 to 5,000 and then 1 to 10.
    private static let acrossTheOrigin = "GTTAGCGCGCCCAACGTGTGA"
    /// Bases 4,996 to 5,000 and then 1 to 10, the region 1 to 10 with a 5' flank of 5.
    private static let flankAcrossTheOrigin = "GCGCCCAACGTGTGA"

    /// A downloaded bundle of the record, whose Record group keeps the LOCUS topology, as `GenBankDownloadBundleBuilder`
    /// writes it. The genome is a plain FASTA with its index, so reading it needs no tool.
    private func makeBundle(topology: String? = "circular") throws -> URL {
        let bundle = root.appendingPathComponent("Topo.lungfishref", isDirectory: true)
        let genome = bundle.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genome, withIntermediateDirectories: true)
        try ">topo\n\(Self.bases)\n".write(to: genome.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8)
        try "topo\t5000\t6\t5000\t5001\n".write(to: genome.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        try BundleManifest(
            formatVersion: "1.0", name: "Topo", identifier: "org.lungfish.tests.topology",
            source: SourceInfo(organism: "Test organism", assembly: "topo"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 5000,
                chromosomes: [ChromosomeInfo(name: "topo", length: 5000, offset: 6, lineBases: 5000, lineWidth: 5001)]
            ),
            metadata: topology.map { [MetadataGroup(name: "Record", items: [MetadataItem(label: "Topology", value: $0)])] },
            recordStore: nil
        ).save(to: bundle)
        return bundle
    }

    /// The extraction `extract sequence --bundle` runs for `arguments`, before it builds the bundle.
    private func bundleExtraction(_ arguments: [String]) async throws -> LungfishCore.ExtractionResult {
        let command = try ExtractSequenceSubcommand.parse(arguments)
        let source = try await ReferenceBundle(url: URL(fileURLWithPath: command.input, isDirectory: true))
        return try command.extractionResult(request: try command.extractionRequest(region: command.region), from: source)
    }

    private var output: String { root.appendingPathComponent("Out.lungfishref", isDirectory: true).path }

    // MARK: - extract sequence --bundle

    func testAFeatureAcrossTheOriginOfACircularBundleGivesTheLast11ThenTheFirst10Bases() async throws {
        let bundle = try makeBundle()
        let result = try await bundleExtraction([
            bundle.path, "topo:4990-5000,1-10", "--bundle", "--feature-name", "geneA", "--feature-type", "gene", "-o", output,
        ])
        XCTAssertEqual(result.nucleotideSequence, Self.acrossTheOrigin)
        XCTAssertEqual(result.headerRegion, "topo:4990-10")
    }

    /// The New Bundle route of the app's sheet records this argv and runs it, so its bases are the CLI's.
    func testTheArgvTheAppsNewBundleRecordsGivesTheFeatureAcrossTheOrigin() async throws {
        let bundle = try makeBundle()
        let gene = SequenceAnnotation(
            type: .gene, name: "geneA", chromosome: "topo",
            intervals: [AnnotationInterval(start: 4989, end: 5000), AnnotationInterval(start: 0, end: 10)], strand: .forward,
            qualifiers: [SequenceAnnotation.rawGenBankLocationQualifierKey: AnnotationQualifier("join(4990..5000,1..10)")]
        )
        let argv = SequenceExtractionPipeline.cliArguments(
            source: .annotation(gene), flank5Prime: 0, flank3Prime: 0, reverseComplement: false, concatenateExons: false,
            sourceBundleURL: bundle, bundleName: "geneA", sampleFilter: nil, outputBundleURL: URL(fileURLWithPath: output)
        )
        XCTAssertEqual(Array(argv.prefix(2)), ["extract", "sequence"])
        let result = try await bundleExtraction(Array(argv.dropFirst(2)))
        XCTAssertEqual(result.nucleotideSequence, Self.acrossTheOrigin)
    }

    func testARegionOfACircularBundleTakesItsFlankAcrossTheOrigin() async throws {
        let circular = try await bundleExtraction([try makeBundle().path, "topo:1-10", "--bundle", "--flank-5", "5", "-o", output])
        XCTAssertEqual(circular.nucleotideSequence, Self.flankAcrossTheOrigin)
    }

    func testABundleThatKeepsNoTopologyIsLinear() async throws {
        let linear = try await bundleExtraction([
            try makeBundle(topology: nil).path, "topo:1-10", "--bundle", "--flank-5", "5", "-o", output,
        ])
        XCTAssertEqual(linear.nucleotideSequence, String(Self.bases.prefix(10)), "a flank stops at a linear record's start")
    }

    /// R-BIO item 2: three ascending parts that reach both ends of a circular bundle's record keep no order across the
    /// origin, so the run refuses them with words that name the feature, and exits 3 on them.
    func testThreeAscendingPartsAtBothEndsOfACircularBundleAreRefusedWithWords() async throws {
        let bundle = try makeBundle()
        do {
            _ = try await bundleExtraction([
                bundle.path, "topo:1-10,100-200,4990-5000", "--bundle", "--feature-name", "geneB", "--feature-type", "gene",
                "-o", output,
            ])
            XCTFail("the order of the parts across the origin is not stored")
        } catch let error as LungfishCore.ExtractionError {
            let words = ExtractSequenceSubcommand.refusalWords(error) ?? "no refusal words for \(error)"
            XCTAssertTrue(words.contains("geneB"), words)
            XCTAssertTrue(words.contains("order of its parts across the origin is not stored"), words)
        }
    }

    // MARK: - A FASTA with its GenBank source document

    /// The route of a viewer that shows a GenBank file and no bundle: the FASTA it staged and the document it shows,
    /// whose LOCUS line says circular.
    func testAFASTAWrittenFromACircularGenBankDocumentTakesTheDocumentsTopology() async throws {
        let fasta = root.appendingPathComponent("topo.fasta")
        try ">topo\n\(Self.bases)\n".write(to: fasta, atomically: true, encoding: .utf8)
        let document = root.appendingPathComponent("topo.gb")
        try """
        LOCUS       topo                    5000 bp    DNA     circular   SYN 06-DEC-2026
        ORIGIN
        //

        """.write(to: document, atomically: true, encoding: .utf8)
        let sequences = try await FASTAReader(url: fasta).readAll()

        let feature = try ExtractSequenceSubcommand.parse([
            fasta.path, "topo:4990-5000,1-10", "--feature-name", "geneA", "--feature-type", "gene",
            "--source-document", document.path, "-o", output,
        ])
        let (request, sequence) = try feature.fastaRequest(in: sequences)
        let result = try SequenceExtractor.extract(
            request: request, sequenceProvider: ExtractSequenceSubcommand.clampedProvider(sequence), chromosomeLength: 5000
        )
        XCTAssertEqual(result.nucleotideSequence, Self.acrossTheOrigin)

        let region = try ExtractSequenceSubcommand.parse([
            fasta.path, "topo:1-10", "--flank-5", "5", "--source-document", document.path, "-o", output,
        ])
        let (regionRequest, _) = try region.fastaRequest(in: sequences)
        let regionResult = try SequenceExtractor.extract(
            request: regionRequest, sequenceProvider: ExtractSequenceSubcommand.clampedProvider(sequence), chromosomeLength: 5000
        )
        XCTAssertEqual(regionResult.nucleotideSequence, Self.flankAcrossTheOrigin)
    }

    // MARK: - The region refusal

    /// A FASTA keeps no topology, and a region never wraps, so a start after the end says how to ask for the two pieces.
    func testARegionWhoseStartIsAfterItsEndSaysARegionCannotWrapAcrossTheOrigin() async throws {
        let fasta = root.appendingPathComponent("topo.fasta")
        try ">topo\n\(Self.bases)\n".write(to: fasta, atomically: true, encoding: .utf8)
        let command = try ExtractSequenceSubcommand.parse([fasta.path, "topo:4990-10", "--quiet"])
        do {
            try await command.run()
            XCTFail("a region whose start is after its end is refused")
        } catch {
            let words = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(words.contains("cannot wrap across the origin"), words)
            XCTAssertTrue(words.contains("topo:4990-5000 and topo:1-10"), words)
        }
    }
}
