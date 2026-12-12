// AnnotationEndPastSequenceTests.swift - A GFF3 or BED feature whose end runs past its sequence's length
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED (S1, ruling R-BIO item 3). A GFF3 line or a BED line whose end ran past
// the length of its sequence was cut at the length with no words. On a circular record GFF3 writes a feature across the
// origin that way (end = position + length on an `Is_circular` landmark), so every extraction route gave the bases up to
// the origin only. The builder now stores such a feature on a circular record as two parts, `start..len` and
// `1..end-len`, which the topology reader of lane C-TOPO reads as crossing the origin, and on a linear record keeps the
// cut and adds a bundle warning that names the feature. The record is lane C-TOPO's 5,000 bases
// (`ExtractTopologyAllRoutesTests.bases`), and samtools is a stand-in that writes the index.

import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

@MainActor
final class AnnotationEndPastSequenceTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "annotation-end-past-sequence")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A gene of 4,990 to 5,010 and a CDS of two lines, 4,990 to 5,000 and 5,001 to 5,010, both past the end of the
    /// 5,000 bases, and a gene and a CDS of two lines inside them.
    static let gff3 = """
    ##gff-version 3
    topo\ttest\tgene\t4990\t5010\t.\t+\t.\tID=geneA;Name=geneA
    topo\ttest\tCDS\t4990\t5000\t.\t+\t0\tID=cdsA;Name=cdsA
    topo\ttest\tCDS\t5001\t5010\t.\t+\t1\tID=cdsA;Name=cdsA
    topo\ttest\tgene\t100\t200\t.\t-\t.\tID=geneIn;Name=geneIn
    topo\ttest\tCDS\t300\t320\t.\t+\t0\tID=cdsIn;Name=cdsIn
    topo\ttest\tCDS\t400\t420\t.\t+\t0\tID=cdsIn;Name=cdsIn

    """

    /// The same gene as a BED line (0-based start), and a gene inside the record.
    static let bed = "topo\t4989\t5010\tgeneB\t0\t+\ntopo\t99\t200\tgeneIn\t0\t-\n"

    /// Builds the 5,000 bases with one annotation file, as a downloaded GenBank record of one circular record keeps its
    /// topology (the manifest's Record group, which the C-TOPO reader reads), or with no topology, as a FASTA import.
    func build(_ fileName: String, _ text: String, circular: Bool) async throws -> URL {
        let folder = root.appendingPathComponent("\(circular ? "circular" : "linear")-\(fileName)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fasta = folder.appendingPathComponent("topo.fa")
        try ">topo\n\(ExtractTopologyAllRoutesTests.bases)\n".write(to: fasta, atomically: true, encoding: .utf8)
        let annotation = folder.appendingPathComponent(fileName)
        try text.write(to: annotation, atomically: true, encoding: .utf8)
        let home = folder.appendingPathComponent("home", isDirectory: true)
        let bin = home.appendingPathComponent(".lungfish/conda/envs/samtools/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let samtools = bin.appendingPathComponent("samtools")
        try """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "samtools 1.23"; exit 0; fi
        if [ "$1" = "faidx" ]; then printf "topo\\t5000\\t6\\t5000\\t5001\\n" > "$2.fai"; exit 0; fi
        exit 2
        """.write(to: samtools, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: samtools.path)

        let record = MetadataGroup(name: "Record", items: [MetadataItem(label: "Topology", value: "circular")])
        return try await NativeBundleBuilder(
            toolRunner: NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview)
        ).build(configuration: BuildConfiguration(
            name: "Topo",
            identifier: "org.lungfish.tests.end-past-sequence",
            fastaURL: fasta,
            annotationFiles: [AnnotationInput(url: annotation, name: "Features")],
            outputDirectory: folder,
            source: SourceInfo(organism: "Test organism", assembly: "topo"),
            compressFASTA: false,
            metadata: circular ? [record] : nil
        ))
    }

    func record(_ name: String, in bundle: URL) throws -> AnnotationDatabaseRecord {
        let manifest = try BundleManifest.load(from: bundle)
        let path = try XCTUnwrap(manifest.annotations.first?.databasePath)
        let database = try AnnotationDatabase(url: bundle.appendingPathComponent(path))
        return try XCTUnwrap(database.query(nameFilter: name).first { $0.name == name }, "no row named \(name)")
    }

    /// The feature's bases as every extraction route takes them: its stored parts, and the record's topology from the one
    /// reader (`BundleManifest.isCircularRecord`).
    func extract(_ name: String, in bundle: URL) throws -> LungfishCore.ExtractionResult {
        let manifest = try BundleManifest.load(from: bundle)
        return try SequenceExtractor.extract(
            request: .defaultAnnotationRequest(
                for: try record(name, in: bundle).toAnnotation(),
                isCircular: manifest.isCircularRecord(named: "topo", inBundleAt: bundle)
            ),
            sequenceProvider: ExtractTopologyAllRoutesTests.provider,
            chromosomeLength: 5000
        )
    }

    // MARK: - A circular record

    /// R-BIO item 3's red test. On a circular record of 5,000 bases the GFF3 gene 4990..5010 gives the last 11 bases and
    /// then the first 10, and a CDS of two lines past the end follows the same rule. Nothing was cut, so nothing warns.
    func testAGFF3GeneEndingPastACircularRecordsLengthExtractsTheLast11ThenTheFirst10Bases() async throws {
        let bundle = try await build("features.gff3", Self.gff3, circular: true)
        let gene = try extract("geneA", in: bundle)
        XCTAssertEqual(gene.nucleotideSequence, ExtractTopologyAllRoutesTests.acrossTheOrigin)
        XCTAssertEqual(gene.headerRegion, "topo:4990-10")
        let stored = try record("geneA", in: bundle)
        XCTAssertEqual([stored.start, stored.end], [0, 5000])
        XCTAssertEqual([stored.blockSizes, stored.blockStarts], ["10,11", "0,4989"], "two parts, 1..10 and 4990..5000")

        let cds = try extract("cdsA", in: bundle)
        XCTAssertEqual(cds.nucleotideSequence, ExtractTopologyAllRoutesTests.acrossTheOrigin)
        XCTAssertEqual(cds.proteinSequence, "VSAPNV*")
        XCTAssertEqual(try BundleManifest.load(from: bundle).warnings, [])
    }

    /// The same for a BED line, which goes through the BED clip.
    func testABEDGeneEndingPastACircularRecordsLengthExtractsTheLast11ThenTheFirst10Bases() async throws {
        let bundle = try await build("features.bed", Self.bed, circular: true)
        let gene = try extract("geneB", in: bundle)
        XCTAssertEqual(gene.nucleotideSequence, ExtractTopologyAllRoutesTests.acrossTheOrigin)
        XCTAssertEqual(gene.headerRegion, "topo:4990-10")
        XCTAssertEqual(try BundleManifest.load(from: bundle).warnings, [])
    }

    // MARK: - A linear record

    /// On a linear record, or one of unknown topology, the feature keeps the cut, and the bundle says so in a warning that
    /// names the feature, says its end ran past the sequence, and says what to check.
    func testOnALinearRecordAnEndPastTheLengthIsCutAndTheBundleSaysSo() async throws {
        for (fileName, text, name) in [("features.gff3", Self.gff3, "geneA"), ("features.bed", Self.bed, "geneB")] {
            let bundle = try await build(fileName, text, circular: false)
            let gene = try extract(name, in: bundle)
            XCTAssertEqual(gene.nucleotideSequence, "GTTAGCGCGCC", "\(fileName): bases 4,990 to 5,000")
            XCTAssertEqual(gene.headerRegion, "topo:4990-5000")
            let warning = try XCTUnwrap(
                try BundleManifest.load(from: bundle).warnings.first { $0.message.contains("\"\(name)\"") },
                "\(fileName): no warning names \(name)"
            )
            XCTAssertTrue(warning.message.contains("ends at base 5010, past the end of the sequence at base 5000"), warning.message)
            XCTAssertTrue(warning.message.contains("Check that the annotation file was made for this sequence"), warning.message)
            XCTAssertEqual(warning.recordIdentifier, "topo")
        }
    }

    /// A file of many such features names the first five and counts the rest, so a file made for another assembly does not
    /// bury the bundle in warnings.
    func testManyFeaturesPastTheEndNameFiveAndCountTheRest() async throws {
        let lines = (1...7).map { "topo\t4990\t\(5000 + $0)\tpast\($0)\t0\t+" }.joined(separator: "\n") + "\n"
        let bundle = try await build("many.bed", lines, circular: false)
        let warnings = try BundleManifest.load(from: bundle).warnings
        XCTAssertEqual(warnings.count, 6, warnings.map(\.message).joined(separator: "\n"))
        guard warnings.count == 6 else { return }
        XCTAssertTrue(warnings[0].message.contains("\"past1\""), warnings[0].message)
        XCTAssertTrue(warnings[5].message.hasPrefix("2 more features end past the end of their sequence"), warnings[5].message)
    }

    // MARK: - Parts across the origin

    /// Parts that stay and parts that move across the origin must meet there, since the stored parts keep no order across it. An
    /// intron across the origin has no such reading, so the parts are not moved and the feature keeps the cut and the warning.
    func testPartsThatDoNotMeetAtTheOriginAreNotMovedAcrossIt() {
        XCTAssertNil(AnnotationDatabase.partsAcrossOrigin([(start: 4899, end: 4950), (start: 5010, end: 5020)], length: 5000))
        XCTAssertNil(AnnotationDatabase.partsAcrossOrigin([(start: 4000, end: 4500), (start: 5000, end: 5010)], length: 5000))
        let met = AnnotationDatabase.partsAcrossOrigin([(start: 4989, end: 5000), (start: 5000, end: 5010)], length: 5000)
        XCTAssertEqual(met?.map { [$0.start, $0.end] }, [[0, 10], [4989, 5000]])
    }

    /// Three parts across the origin are stored ascending, 1..10, 4,900..4,950 and 4,990..5,000, and the row keeps their
    /// order as its location text (lane GFF3ORIGIN), so the one reader takes them 5' to 3' where it refused them before
    /// (R-BIO item 2 refuses ascending parts with no order). Bases 4,900..4,950, 4,990..5,000 and 1..10 and their protein
    /// were counted by hand from the wrapped bases.
    func testAMergedFeatureOfThreePartsAcrossTheOriginIsStoredInItsOrderAndExtracted() async throws {
        let text = "##gff-version 3\ntopo\ttest\tCDS\t4900\t4950\t.\t+\t0\tID=cds3;Name=cds3\ntopo\ttest\tCDS\t4990\t5010\t.\t+\t0\tID=cds3;Name=cds3\n"
        let bundle = try await build("three.gff3", text, circular: true)
        let stored = try record("cds3", in: bundle)
        XCTAssertEqual([stored.blockSizes, stored.blockStarts], ["10,51,11", "0,4899,4989"])
        let cds = try extract("cds3", in: bundle)
        XCTAssertEqual(cds.nucleotideSequence, "AGTCTTCAATTCTCCGTCGAATAGTCCGCCCGACTAGGTCAGGTCAAAGGGGTTAGCGCGCCCAACGTGTGA")
        XCTAssertEqual(cds.proteinSequence, "SLQFSVE*SARLGQVKGVSAPNV*")
    }

    /// A transcript across the origin takes its blocks from its exons, moved with it, and the whole reads as crossing.
    func testAnMRNAEndingPastACircularRecordsLengthTakesItsExonsAcrossTheOrigin() async throws {
        let text = "##gff-version 3\ntopo\ttest\tmRNA\t4990\t5010\t.\t+\t.\tID=tx1;Name=tx1\n"
            + "topo\ttest\texon\t4990\t5000\t.\t+\t.\tID=ex1;Parent=tx1\ntopo\ttest\texon\t5001\t5010\t.\t+\t.\tID=ex2;Parent=tx1\n"
        let bundle = try await build("mrna.gff3", text, circular: true)
        let stored = try record("tx1", in: bundle)
        XCTAssertEqual([stored.start, stored.end], [0, 5000])
        XCTAssertEqual([stored.blockSizes, stored.blockStarts], ["10,11", "0,4989"])
        XCTAssertEqual(try extract("tx1", in: bundle).nucleotideSequence, ExtractTopologyAllRoutesTests.acrossTheOrigin)
        XCTAssertEqual(try BundleManifest.load(from: bundle).warnings, [])
    }

    // MARK: - Features inside the record

    /// A feature that ends inside the record is stored as before, whatever the record's topology.
    func testFeaturesInsideTheRecordAreStoredTheSameOnACircularAndALinearRecord() async throws {
        for (fileName, text, names) in [("features.gff3", Self.gff3, ["geneIn", "cdsIn"]), ("features.bed", Self.bed, ["geneIn"])] {
            let circular = try await build(fileName, text, circular: true)
            let linear = try await build(fileName, text, circular: false)
            for name in names {
                let a = try record(name, in: circular), b = try record(name, in: linear)
                XCTAssertEqual(
                    [String(a.start), String(a.end), a.strand, a.blockSizes ?? "", a.blockStarts ?? "", a.attributes ?? ""],
                    [String(b.start), String(b.end), b.strand, b.blockSizes ?? "", b.blockStarts ?? "", b.attributes ?? ""],
                    "\(fileName) \(name)"
                )
            }
        }
    }
}
