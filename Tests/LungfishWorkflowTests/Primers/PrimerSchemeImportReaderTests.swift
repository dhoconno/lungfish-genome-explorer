// PrimerSchemeImportReaderTests.swift - An imported BED goes through the downsampler's reader and may bring its reference
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// F10 brief item 8: custom schemes are first-class. An imported BED is read by the same reader as the built-in schemes
/// (4 to 8 columns, spec names or the older rule, PROBE rows skipped, several contigs) and refused with words that name
/// the file and the line, so a scheme the project lists always runs. An optional reference FASTA is kept in the bundle
/// as reference.fasta with the manifest's reference_fasta fields.
final class PrimerSchemeImportReaderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "primer-import-reader")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    static let catalogueBED = """
        # artic-bed-version v3.0
        MT903345\t52\t80\t2o0fvmwf_1_LEFT_1\t1\t+\tACGTACGTACGTACGTACGTACGTACGT\tpw=1.0
        MT903345\t300\t320\t2o0fvmwf_1_PROBE_1\t1\t+\tACGTACGTACGTACGTACGT\t
        MT903345\t2470\t2496\t359ba5b8_1_RIGHT_1\t1\t-\tACGTACGTACGTACGTACGTACGTAC\tpw=1.0
        OTHER.1\t10\t30\tsegB_1_LEFT_1\t1\t+\tACGTACGTACGTACGTACGT\tpw=1.0
        OTHER.1\t480\t500\tsegB_1_RIGHT_1\t1\t-\tACGTACGTACGTACGTACGT\tpw=1.0

        """

    private func request(bed: URL, output: String) -> PrimerSchemeImportRequest {
        PrimerSchemeImportRequest(
            bedURL: bed, fastaURL: nil, attachments: [], outputURL: folder.appendingPathComponent(output),
            projectURL: nil, displayName: nil, canonicalAccession: nil, equivalentAccessions: [], argv: ["test"],
            workflowName: "test import", toolVersion: "1"
        )
    }

    func testAMalformedBEDIsRefusedNamingTheFileAndTheLine() throws {
        let bed = folder.appendingPathComponent("lab.bed")
        try "MN908947.3\t0\t24\tamp_1_LEFT_1\t1\t+\nMN908947.3\t400\t424\n".write(to: bed, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try PrimerSchemeImportService.importBundle(request: request(bed: bed, output: "Lab.lungfishprimers"))) {
            XCTAssertEqual($0.localizedDescription, "Line 2 of lab.bed has 3 columns. A primer BED line has 4 to 8.")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Lab.lungfishprimers").path),
                       "a refused import writes no bundle")
    }

    func testAnAmpliconWithOnePrimerIsRefusedWithTheReadersWords() throws {
        let bed = folder.appendingPathComponent("half.bed")
        try "MN908947.3\t0\t24\tamp_1_LEFT_1\t1\t+\n".write(to: bed, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try PrimerSchemeImportService.importBundle(request: request(bed: bed, output: "Half.lungfishprimers"))) {
            XCTAssertEqual($0.localizedDescription,
                           "Amplicon amp_1 in half.bed needs both a LEFT and a RIGHT primer. Add the missing primer or remove the one it has.")
        }
    }

    func testAReferenceIsKeptUnchangedWithItsManifestFields() throws {
        let bed = folder.appendingPathComponent("catalogue.bed")
        try Self.catalogueBED.write(to: bed, atomically: true, encoding: .utf8)
        let reference = folder.appendingPathComponent("ref.fasta")
        let fasta = ">MT903345 mpox\n\(String(repeating: "ACGT", count: 700))\n>OTHER.1\n\(String(repeating: "GA", count: 300))\n"
        try fasta.write(to: reference, atomically: true, encoding: .utf8)
        var withReference = request(bed: bed, output: "WithRef.lungfishprimers")
        withReference = PrimerSchemeImportRequest(
            bedURL: bed, fastaURL: nil, attachments: [], outputURL: withReference.outputURL, projectURL: nil,
            displayName: nil, canonicalAccession: nil, equivalentAccessions: [], argv: ["test"], workflowName: "test import",
            toolVersion: "1", referenceURL: reference)
        let result = try PrimerSchemeImportService.importBundle(request: withReference)
        let bundle = try PrimerSchemeBundle.load(from: result.bundleURL)
        let kept = try XCTUnwrap(bundle.referenceURL)
        XCTAssertEqual(try Data(contentsOf: kept), Data(fasta.utf8))
        let described = try XCTUnwrap(bundle.manifest.referenceFasta)
        XCTAssertEqual(described.path, "reference.fasta")
        XCTAssertEqual(described.contigs, [.init(name: "MT903345", length: 2800), .init(name: "OTHER.1", length: 600)])
        XCTAssertEqual(described.sha256.count, 64)
        XCTAssertEqual(try AmpliconPrimerSchemeResolver.inputs(scheme: bundle, reference: nil).reference, kept,
                       "Downsample per Amplicon uses the kept reference")
    }

    func testABEDContigTheReferenceLacksIsRefused() throws {
        let bed = folder.appendingPathComponent("catalogue.bed")
        try Self.catalogueBED.write(to: bed, atomically: true, encoding: .utf8)
        let reference = folder.appendingPathComponent("ref.fasta")
        try ">MT903345\nACGT\n".write(to: reference, atomically: true, encoding: .utf8)
        let refused = PrimerSchemeImportRequest(
            bedURL: bed, fastaURL: nil, attachments: [], outputURL: folder.appendingPathComponent("Half.lungfishprimers"),
            projectURL: nil, displayName: nil, canonicalAccession: nil, equivalentAccessions: [], argv: ["test"],
            workflowName: "test import", toolVersion: "1", referenceURL: reference)
        XCTAssertThrowsError(try PrimerSchemeImportService.importBundle(request: refused)) {
            XCTAssertEqual($0.localizedDescription, "catalogue.bed names contig OTHER.1, which ref.fasta does not hold.")
        }
    }

    func testAnEightColumnCatalogueBEDWithAProbeAndTwoContigsImports() throws {
        let bed = folder.appendingPathComponent("catalogue.bed")
        try Self.catalogueBED.write(to: bed, atomically: true, encoding: .utf8)
        let result = try PrimerSchemeImportService.importBundle(request: request(bed: bed, output: "Catalogue.lungfishprimers"))
        let bundle = try PrimerSchemeBundle.load(from: result.bundleURL)
        XCTAssertEqual(try Data(contentsOf: bundle.bedURL), try Data(contentsOf: bed), "the BED is kept as given")
    }
}
