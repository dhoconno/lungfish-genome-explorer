// AffectedResultsGenotypesExportFilterRowsTests.swift - The Variants filter rows on a Genotypes export (lane AFF4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF4 item 4 of session bio-s1-2026-12-11 (AFFECTED-VARIANT-FILTER-ROWS-GENOTYPES-EXPORT-NO-ROW, review AFF3 B1).
/// A Genotypes export writes the Variants chips as `tokens=` and the Variants bar as `text=`
/// (`AnnotationTableDrawerView+ExportCapture.swift:369-373`). Its All Matching rows come from the Variants query that
/// composes the chips (`:177-229`, `:253`), and its Selected rows from the genotypes of the Calls rows the table shows
/// (`AnnotationTableDrawerView+Genotypes.swift:134-139`), so a Genotypes export under the ClinVar chip, the High impact
/// chip or from a bundle of 25 GB or more held the same wrong rows as a Variants export, and showed no row.
final class AffectedResultsGenotypesExportFilterRowsTests: XCTestCase {
    private let joinedID = "VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT"
    private let rawID = "VARIANT-CALLED-HIGH-IMPACT-RAW-INFO"
    private let largeID = "VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR"
    private let clndnID = "VARIANT-CLINVAR-CLNDN-MATCH"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aff4-gts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// A Genotypes export record of `bundle`, with the query a Genotypes export writes.
    private func export(
        tokens: String = "", text: String = "", bundle: String = "/p/b.lungfishref", tab: String = "genotypes",
        app: String = "Lungfish 2026.11.27 (18228)"
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish bundle export-annotation-table"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = ["lungfish-cli", "bundle", "export-annotation-table", bundle, "--tab", tab]
        let query = ["columnFilters=", "genotypeColumnFilters=", "sort=database-default:ascending", "text=\(text)",
                     "types=SNP", "tokens=\(tokens)", "resolvedRegion=genome"]
        envelope.options = ProvenanceOptions(
            explicit: ["tab": .string(tab), "outputFormat": .string("tsv"), "scope": .string("allMatching")],
            resolvedDefaults: ["query": .array(query.map(ParameterValue.string)), "rowCount": .integer(0)]
        )
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    /// A bundle with one variant track whose database file has `bytes` bytes, written sparse.
    private func bundle(databaseBytes bytes: UInt64) throws -> String {
        let bundle = root.appendingPathComponent("Large.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("variants"), withIntermediateDirectories: true)
        let path = "variants/calls.db"
        XCTAssertTrue(FileManager.default.createFile(atPath: bundle.appendingPathComponent(path).path, contents: nil))
        let handle = try FileHandle(forWritingTo: bundle.appendingPathComponent(path))
        try handle.truncate(atOffset: bytes)
        try handle.close()
        try BundleManifest(
            formatVersion: "1.0", name: "Large", identifier: "org.lungfish.tests.Large",
            source: SourceInfo(organism: "Homo sapiens", assembly: "GRCh38"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 60,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 60, offset: 6, lineBases: 60, lineWidth: 61)]
            ),
            variants: [VariantTrackInfo(
                id: "calls", name: "calls", path: path, indexPath: path, databasePath: path, variantType: .snp, variantCount: 4
            )]
        ).save(to: bundle)
        return bundle.path
    }

    func testAGenotypesExportUnderTheClinvarChipShowsTheClinvarRows() {
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic")), [clndnID, joinedID], "the chip")
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic,passOnly")), [clndnID, joinedID], "the Clinical profile")
        XCTAssertEqual(shown(export(text: "CLNSIG~athogenic")), [clndnID, joinedID], "a typed athogenic rule")
        XCTAssertEqual(shown(export(text: "CLNSIG~Pathogenic")), [clndnID], "a typed value compared as typed")
        // 17185 is a candidate before e240a0eb5 (17186), so lane AFF4B's chip row holds it (the chip kept Conflicting).
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic", app: "Lungfish 2026.11.24 (17185)")),
                       [clndnID, "VARIANT-CLINVAR-CHIP-COUNTS-CONFLICTING"])
    }

    func testAGenotypesExportUnderTheHighImpactChipShowsItsRow() {
        XCTAssertEqual(shown(export(tokens: "highImpactBiological")), [rawID])
        XCTAssertEqual(shown(export(tokens: "highImpact")), [], "the strict High impact chip")
    }

    func testAGenotypesExportOfABundleOf25GBOrMoreShowsItsRow() throws {
        XCTAssertEqual(shown(export(tokens: "passOnly", bundle: try bundle(databaseBytes: 25_000_000_000))), [largeID])
        XCTAssertEqual(shown(export(tokens: "passOnly", bundle: try bundle(databaseBytes: 24_999_999_999))), [])
    }

    /// The Annotations tab and a Genotypes export with no filter hold none of these rows.
    func testAnAnnotationsExportOrAnUnfilteredGenotypesExportShowsNone() {
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic", tab: "annotations")), [])
        XCTAssertEqual(shown(export(tokens: "passOnly")), [])
        XCTAssertEqual(shown(export()), [])
    }
}
