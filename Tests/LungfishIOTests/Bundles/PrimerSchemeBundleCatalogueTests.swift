// PrimerSchemeBundleCatalogueTests.swift - A catalogue bundle names its reference by the FASTA it holds
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO

/// F10 brief item 2. A bundle from the PrimalScheme catalogue holds `reference.fasta` and describes it in the manifest's
/// `reference_fasta` (path, SHA-256, contigs and lengths), with its upstream record in `catalogue`. Its contigs are not
/// always NCBI accessions (`KJ642613.1_masked`, `PP_006XHKB.1`) and there may be several, so `reference_accessions` is
/// optional when `reference_fasta` is given. A bundle that gives neither is still refused.
final class PrimerSchemeBundleCatalogueTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrimerSchemeBundleCatalogueTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func makeBundle(manifest: String, reference: String?) throws -> URL {
        let bundle = folder.appendingPathComponent("flu.lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try manifest.write(to: bundle.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try "PB2\t10\t30\tflu_1_LEFT_1\t1\t+\tACGT\nPB2\t500\t520\tflu_1_RIGHT_1\t1\t-\tACGT\n"
            .write(to: bundle.appendingPathComponent("primers.bed"), atomically: true, encoding: .utf8)
        try "# Flu\n".write(to: bundle.appendingPathComponent("PROVENANCE.md"), atomically: true, encoding: .utf8)
        if let reference {
            try reference.write(to: bundle.appendingPathComponent("reference.fasta"), atomically: true, encoding: .utf8)
        }
        return bundle
    }

    func testACatalogueBundleWithNoAccessionsLoadsAndNamesItsFirstContig() throws {
        let url = try makeBundle(manifest: """
            {"schema_version": 2, "name": "artic-flu-a-1200-v1.0.0", "display_name": "artic-flu-a 1200 bp v1.0.0",
             "organism": "Influenza A virus", "primer_count": 2, "amplicon_count": 1, "amplicon_size": 1200,
             "reference_fasta": {"path": "reference.fasta", "sha256": "abc",
                                 "contigs": [{"name": "PB2", "length": 2341}, {"name": "PB1", "length": 2341}]},
             "catalogue": {"registry": "quick-lab/primerschemes", "commit": "3e35883415426e82b7794b7352c154ad908c5133",
                           "id": "artic-flu-a/1200/v1.0.0", "status": "draft", "license": "CC-BY-SA-4.0",
                           "authors": ["artic network"], "citations": [], "primer_bed_md5": "x",
                           "reference_fasta_md5": "y", "unmodified": true}}
            """, reference: ">PB2\nACGT\n>PB1\nACGT\n")
        let bundle = try PrimerSchemeBundle.load(from: url)
        XCTAssertEqual(bundle.manifest.canonicalAccession, "PB2", "a bundle with no accessions names its first contig")
        XCTAssertEqual(bundle.manifest.referenceAccessions, [])
    }

    func testABundleWithNeitherAccessionsNorAReferenceIsRefused() throws {
        let url = try makeBundle(manifest: """
            {"schema_version": 2, "name": "bare", "display_name": "bare", "primer_count": 2, "amplicon_count": 1}
            """, reference: nil)
        XCTAssertThrowsError(try PrimerSchemeBundle.load(from: url))
    }
}
