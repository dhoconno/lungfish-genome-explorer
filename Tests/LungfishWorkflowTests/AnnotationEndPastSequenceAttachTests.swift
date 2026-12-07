// AnnotationEndPastSequenceAttachTests.swift - A feature past its sequence's end on the attach route
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED, the attach route (C-CLIP review Backlog 2). `lungfish-cli sequence
// attach-track` and the app's Import Center attach a GFF3 or BED file to a bundle that exists. That route passed no
// topology, so a GFF3 feature whose end ran past a circular record's length was cut at the last base, and its BED branch
// passed no chromosome sizes, so a BED end past the record was stored uncut. It now follows lane C-CLIP's rule: two parts
// across the origin on a record the one topology reader (`BundleManifest.isCircularRecord`) reads as circular, and the
// cut plus one bundle warning that names the feature on any other. The record is lane C-TOPO's 5,000 bases.

import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

@MainActor
final class AnnotationEndPastSequenceAttachTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "annotation-end-past-attach")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A bundle of the 5,000 bases with no annotation track, with the Record group's circular topology as a GenBank
    /// download keeps it, or with none, as a FASTA import. Samtools is a stand-in that writes the index.
    func bundle(circular: Bool, _ label: String) async throws -> URL {
        let folder = root.appendingPathComponent("\(circular ? "circular" : "linear")-\(label)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fasta = folder.appendingPathComponent("topo.fa")
        try ">topo\n\(ExtractTopologyAllRoutesTests.bases)\n".write(to: fasta, atomically: true, encoding: .utf8)
        let bin = folder.appendingPathComponent("home/.lungfish/conda/envs/samtools/bin", isDirectory: true)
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
        return try await NativeBundleBuilder(toolRunner: NativeToolRunner(
            toolsDirectory: nil, homeDirectory: folder.appendingPathComponent("home", isDirectory: true), appIdentity: .preview
        )).build(configuration: BuildConfiguration(
            name: "Topo", identifier: "org.lungfish.tests.end-past-attach", fastaURL: fasta, annotationFiles: [],
            outputDirectory: folder, source: SourceInfo(organism: "Test organism", assembly: "topo"),
            compressFASTA: false, metadata: circular ? [record] : nil
        ))
    }

    /// Attaches `text` as `fileName` to a new bundle through the route `sequence attach-track` and the Import Center run.
    func attach(_ fileName: String, _ text: String, circular: Bool) async throws -> (URL, ReferenceBundleAnnotationImportResult) {
        let bundle = try await bundle(circular: circular, fileName)
        let source = bundle.deletingLastPathComponent().appendingPathComponent(fileName)
        try text.write(to: source, atomically: true, encoding: .utf8)
        let result = try await ReferenceBundleAnnotationImportService(toolName: "lungfish-tests", toolKind: "test")
            .attachAnnotationTrack(sourceURL: source, bundleURL: bundle)
        return (bundle, result)
    }

    func record(_ name: String, in bundle: URL) throws -> AnnotationDatabaseRecord {
        let manifest = try BundleManifest.load(from: bundle)
        let path = try XCTUnwrap(manifest.annotations.last?.databasePath)
        let database = try AnnotationDatabase(url: bundle.appendingPathComponent(path))
        return try XCTUnwrap(database.query(nameFilter: name).first { $0.name == name }, "no row named \(name)")
    }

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

    /// A GFF3 gene 4990..5010 and a CDS of two lines past the end, attached to a circular bundle, give the last 11 bases
    /// and then the first 10. Nothing was cut, so nothing warns.
    func testAGFF3AttachedToACircularBundleRunsAcrossTheOrigin() async throws {
        let (bundle, result) = try await attach("features.gff3", AnnotationEndPastSequenceTests.gff3, circular: true)
        let gene = try extract("geneA", in: bundle)
        XCTAssertEqual(gene.nucleotideSequence, ExtractTopologyAllRoutesTests.acrossTheOrigin)
        XCTAssertEqual(gene.headerRegion, "topo:4990-10")
        let stored = try record("geneA", in: bundle)
        XCTAssertEqual([stored.blockSizes, stored.blockStarts], ["10,11", "0,4989"], "two parts, 1..10 and 4990..5000")
        XCTAssertEqual(try extract("cdsA", in: bundle).proteinSequence, "VSAPNV*")
        XCTAssertEqual(try BundleManifest.load(from: bundle).warnings, [])
        XCTAssertEqual(result.warnings, [])
    }

    /// The same for a BED line, which the attach route now cuts or moves with the bundle's sizes before it imports.
    func testABEDAttachedToACircularBundleRunsAcrossTheOrigin() async throws {
        let (bundle, result) = try await attach("features.bed", AnnotationEndPastSequenceTests.bed, circular: true)
        let gene = try extract("geneB", in: bundle)
        XCTAssertEqual(gene.nucleotideSequence, ExtractTopologyAllRoutesTests.acrossTheOrigin)
        XCTAssertEqual(gene.headerRegion, "topo:4990-10")
        XCTAssertEqual(try BundleManifest.load(from: bundle).warnings, [])
        XCTAssertEqual(result.warnings, [])
    }

    // MARK: - A linear record

    /// On a bundle that does not record its sequence as circular, the feature keeps the cut, and the bundle keeps one
    /// warning that names it, which the Inspector shows. The attach result carries the same words once for the CLI.
    func testOnALinearBundleAnAttachedEndPastTheLengthIsCutAndNamedOnce() async throws {
        for (fileName, text, name) in [("features.gff3", AnnotationEndPastSequenceTests.gff3, "geneA"),
                                       ("features.bed", AnnotationEndPastSequenceTests.bed, "geneB")] {
            let (bundle, result) = try await attach(fileName, text, circular: false)
            let gene = try extract(name, in: bundle)
            XCTAssertEqual(gene.nucleotideSequence, "GTTAGCGCGCC", "\(fileName): bases 4,990 to 5,000")
            XCTAssertEqual(gene.headerRegion, "topo:4990-5000", fileName)
            let named = try BundleManifest.load(from: bundle).warnings.filter { $0.message.contains("\"\(name)\"") }
            XCTAssertEqual(named.count, 1, "\(fileName): one bundle warning names \(name)")
            XCTAssertEqual(named.first?.code, "feature_end_past_sequence", fileName)
            XCTAssertEqual(named.first?.recordIdentifier, "topo", fileName)
            XCTAssertTrue(named.first?.message.contains("ends at base 5010, past the end of the sequence at base 5000") == true,
                          named.first?.message ?? fileName)
            XCTAssertEqual(result.warnings.filter { $0.contains("\"\(name)\"") }.count, 1, "\(fileName): \(result.warnings)")
        }
    }

    // MARK: - Features inside the record

    /// A feature that ends inside the record attaches as before on both topologies, and a BED file whose lines all end
    /// inside is imported as it stands, the rows `createFromBED` makes of the file itself.
    func testFeaturesInsideTheRecordAttachAsBefore() async throws {
        let inside = "topo\t99\t200\tgeneIn\t0\t-\ntopo\t299\t420\tcdsIn\t0\t+\t299\t420\t0\t2\t21,21,\t0,100,\n"
        let (bed, _) = try await attach("inside.bed", inside, circular: true)
        let plain = root.appendingPathComponent("plain.bed")
        try inside.write(to: plain, atomically: true, encoding: .utf8)
        let plainDB = root.appendingPathComponent("plain.db")
        _ = try AnnotationDatabase.createFromBED(bedURL: plain, outputURL: plainDB)
        let base = try AnnotationDatabase(url: plainDB)
        for name in ["geneIn", "cdsIn"] {
            let a = try record(name, in: bed), b = try XCTUnwrap(base.query(nameFilter: name).first { $0.name == name })
            XCTAssertEqual(Self.fields(a), Self.fields(b), "BED \(name)")
        }
        for (fileName, text, names) in [("features.gff3", AnnotationEndPastSequenceTests.gff3, ["geneIn", "cdsIn"]),
                                        ("features.bed", AnnotationEndPastSequenceTests.bed, ["geneIn"])] {
            let (circular, _) = try await attach(fileName, text, circular: true)
            let (linear, _) = try await attach(fileName, text, circular: false)
            for name in names {
                XCTAssertEqual(Self.fields(try record(name, in: circular)), Self.fields(try record(name, in: linear)), "\(fileName) \(name)")
            }
        }
    }

    static func fields(_ row: AnnotationDatabaseRecord) -> [String] {
        [row.type, String(row.start), String(row.end), row.strand, row.blockSizes ?? "", row.blockStarts ?? "", row.attributes ?? ""]
    }

    /// A BED file with one line past the end is rewritten whole by the clip, and its lines that end inside still import as
    /// `createFromBED` makes them of the file itself (C-CLIP-ROUTES review SF-2).
    func testInsideLinesOfABEDFileWithOneLinePastTheEndStayByteEqual() async throws {
        let inside = "topo\t99\t200\tgeneIn\t0\t-\ntopo\t299\t420\tcdsIn\t0\t+\t299\t420\t0\t2\t21,21,\t0,100,\n"
        let plain = root.appendingPathComponent("plain-mixed.bed")
        try inside.write(to: plain, atomically: true, encoding: .utf8)
        let plainDB = root.appendingPathComponent("plain-mixed.db")
        _ = try AnnotationDatabase.createFromBED(bedURL: plain, outputURL: plainDB)
        let base = try AnnotationDatabase(url: plainDB)
        for circular in [true, false] {
            let (bundle, _) = try await attach("mixed.bed", inside + "topo\t4989\t5010\tgeneOut\t0\t+\n", circular: circular)
            for name in ["geneIn", "cdsIn"] {
                let a = try record(name, in: bundle), b = try XCTUnwrap(base.query(nameFilter: name).first { $0.name == name })
                XCTAssertEqual(Self.fields(a), Self.fields(b), "\(circular ? "circular" : "linear") \(name)")
            }
        }
    }

    // MARK: - The words

    /// The warning shows only where the reader did not take the sequence as circular, so it says that this bundle does
    /// not record it as circular, not that LGE reads circularity only from a GenBank record (C-CLIP review R5).
    func testTheWarningSaysThisBundleDoesNotRecordTheSequenceAsCircular() {
        let words = AnnotationDatabase.endPastSequenceWords(
            (name: "geneA", type: "gene", sequence: "topo", end: 5010, length: 5000, basesLeftOut: 10))
        XCTAssertTrue(words.contains("this bundle does not record the sequence as circular"), words)
        XCTAssertFalse(words.contains("only when its GenBank record says so"), words)
        XCTAssertTrue(words.contains("Check that the annotation file was made for this sequence"), words)
    }
}
