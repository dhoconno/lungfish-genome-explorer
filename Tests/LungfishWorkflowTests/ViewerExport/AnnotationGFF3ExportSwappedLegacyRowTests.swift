// AnnotationGFF3ExportSwappedLegacyRowTests.swift - A stored row that ends before it starts, through the GFF3 export
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GFF3-EXPORT-SWAPPED-LEGACY-ROW (probe, backlog-zero lane W3A-10). A track attached before the BED import refused a line
// that ends before it starts holds that row. `AnnotationDatabaseRecord.toAnnotation()` reads it clamped since 5af60d23f.
// The question is whether the export the app and `bundle export-gff3` share then writes a GFF3 line with start <= end.
//
// The ruling (review W3A-10, row 4): the export writes what the bundle holds. An empty interval is a zero-length site, which
// GFF3 writes as start = end, the site to the right of that base. Most GFF3 readers read start = end as one base, so a
// round trip through such a reader turns a site into one base.

import Foundation
import SQLite3
import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

final class AnnotationGFF3ExportSwappedLegacyRowTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("gff3-swapped-legacy-row-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A stored row of start 500 and end 400 goes through `loadBundleAnnotations` (`AnnotationGFF3Export.swift`, the
    /// records' `toAnnotation`) and `GFF3Writer.write` with the export's source, as `bundle export-gff3` runs them. Every
    /// feature line of the file has a start no greater than its end, as GFF3 requires.
    func testAStoredRowThatEndsBeforeItStartsExportsWithStartNoGreaterThanEnd() async throws {
        let bundle = try makeBundle(bed: "chr1\t10\t60\tgeneA\t0\t+\nchr1\t400\t500\tswapped\t0\t-\n")
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(bundle.appendingPathComponent("annotations/genes.db").path, &connection), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(connection, "UPDATE annotations SET start = 500, end = 400 WHERE name = 'swapped'", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_changes(connection), 1, "one row is swapped, as an import before the refusal stored it")
        sqlite3_close(connection)

        let loaded = try AnnotationGFF3Export.loadBundleAnnotations(bundleURL: bundle)
        let gff3 = root.appendingPathComponent("export.gff3")
        try await GFF3Writer.write(loaded.annotations, to: gff3, source: AnnotationGFF3Export.featureSource)

        let lines = try String(contentsOf: gff3, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        XCTAssertEqual(lines.count, 2, "both rows are written: \(lines)")
        for line in lines {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 5, let start = Int(fields[3]), let end = Int(fields[4]) else {
                XCTFail("not a GFF3 feature line: \(line)")
                continue
            }
            XCTAssertLessThanOrEqual(start, end, "start <= end in: \(line)")
        }
        XCTAssertTrue(lines.contains { $0.hasPrefix("chr1\t.\tgene\t500\t500\t.\t-\t.") }, "the swapped row is the zero-length site the bundle holds: \(lines)")
    }

    /// A BED row of start 500 and end 500 is an insertion site, which the import stores and reads as the empty interval
    /// 500..500. The export writes it as GFF3's zero-length site, start 500 and end 500, and a row that is not empty is
    /// written as before.
    func testAZeroLengthBEDRowExportsAsASite() async throws {
        let bundle = try makeBundle(bed: "chr1\t10\t60\tgeneA\t0\t+\nchr1\t500\t500\tsite\t0\t+\n")

        let loaded = try AnnotationGFF3Export.loadBundleAnnotations(bundleURL: bundle)
        let gff3 = root.appendingPathComponent("export.gff3")
        try await GFF3Writer.write(loaded.annotations, to: gff3, source: AnnotationGFF3Export.featureSource)

        let lines = try String(contentsOf: gff3, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        XCTAssertEqual(lines.count, 2, "both rows are written: \(lines)")
        XCTAssertTrue(lines.contains { $0.hasPrefix("chr1\t.\tgene\t500\t500\t.\t+\t.") && $0.contains("Name=site") }, "the site is written start = end: \(lines)")
        XCTAssertTrue(lines.contains { $0.hasPrefix("chr1\t.\tgene\t11\t60\t.\t+\t.") && $0.contains("Name=geneA") }, "geneA is written as before: \(lines)")
    }

    /// `source.lungfishref`: one chromosome `chr1` of 1,000 bases and a track `genes` built from the BED `bed`.
    private func makeBundle(bed bedText: String) throws -> URL {
        let bundle = root.appendingPathComponent("source.lungfishref", isDirectory: true)
        let genome = bundle.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genome, withIntermediateDirectories: true)
        let sequence = String(repeating: "ACGTACGTAC", count: 100)
        let header = ">chr1\n"
        try (header + sequence + "\n").write(to: genome.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8)
        try "chr1\t\(sequence.count)\t\(header.utf8.count)\t\(sequence.count)\t\(sequence.count + 1)\n"
            .write(to: genome.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        try BundleManifest(
            formatVersion: "1.0",
            name: "Source",
            identifier: "org.lungfish.tests.gff3-swapped-legacy-row",
            source: SourceInfo(organism: "Test organism", assembly: "test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(sequence.count),
                chromosomes: [ChromosomeInfo(
                    name: "chr1", length: Int64(sequence.count), offset: Int64(header.utf8.count),
                    lineBases: sequence.count, lineWidth: sequence.count + 1
                )]
            )
        ).save(to: bundle)
        let annotations = bundle.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: annotations, withIntermediateDirectories: true)
        let bed = annotations.appendingPathComponent("genes.bed")
        try bedText.write(to: bed, atomically: true, encoding: .utf8)
        let count = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: annotations.appendingPathComponent("genes.db"))
        try BundleManifest.load(from: bundle).addingAnnotationTrack(AnnotationTrackInfo(
            id: "genes", name: "Genes", path: "annotations/genes.bed", databasePath: "annotations/genes.db",
            annotationType: .gene, featureCount: count
        )).save(to: bundle)
        return bundle
    }
}
