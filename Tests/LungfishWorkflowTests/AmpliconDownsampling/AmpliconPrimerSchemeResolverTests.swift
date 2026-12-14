// AmpliconPrimerSchemeResolverTests.swift - A scheme bundle gives its BED and its reference, given or bundled
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// F9 (coordinator scope): one resolver turns `--primer-scheme`, the tool's scheme picker and the import sheet's picker
/// into a BED and a reference. A bundle's own `reference.fasta` is used when no reference is given, and nothing is
/// fetched.
final class AmpliconPrimerSchemeResolverTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-scheme-resolver")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// A `.lungfishprimers` bundle named `name` in `parent`, with two amplicons on MN908947.3 and, when asked, a
    /// `reference.fasta`.
    static func makeBundle(named name: String, in parent: URL, withReference: Bool) throws -> URL {
        let bundle = parent.appendingPathComponent("\(name).lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try """
        {"schema_version": 1, "name": "\(name)", "display_name": "\(name) display",
         "reference_accessions": [{"accession": "MN908947.3", "canonical": true}], "primer_count": 4, "amplicon_count": 2}
        """.write(to: bundle.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try """
        MN908947.3\t0\t24\tamp_1_LEFT_1\t1\t+
        MN908947.3\t400\t424\tamp_1_RIGHT_1\t1\t-
        MN908947.3\t350\t374\tamp_2_LEFT_1\t2\t+
        MN908947.3\t750\t774\tamp_2_RIGHT_1\t2\t-

        """.write(to: bundle.appendingPathComponent("primers.bed"), atomically: true, encoding: .utf8)
        try "# Test scheme\n".write(to: bundle.appendingPathComponent("PROVENANCE.md"), atomically: true, encoding: .utf8)
        if withReference {
            try ">MN908947.3\n\(String(repeating: "ACGT", count: 250))\n".write(
                to: bundle.appendingPathComponent(AmpliconPrimerSchemeResolver.referenceFilename), atomically: true, encoding: .utf8
            )
        }
        return bundle
    }

    func testABundlesOwnReferenceIsUsedWhenNoneIsGiven() throws {
        let bundle = try PrimerSchemeBundle.load(from: Self.makeBundle(named: "Lab-V1", in: folder, withReference: true))
        let inputs = try AmpliconPrimerSchemeResolver.inputs(scheme: bundle, reference: nil)
        XCTAssertEqual(inputs.bed.lastPathComponent, "primers.bed")
        XCTAssertEqual(inputs.reference, bundle.url.appendingPathComponent("reference.fasta"))
        XCTAssertEqual(inputs.bedLabel, "\(bundle.url.lastPathComponent)/primers.bed", "a refusal names the bundle")
        XCTAssertEqual(inputs.schemeName, "Lab-V1")
        XCTAssertNotNil(AmpliconPrimerSchemeResolver.bundledReference(of: bundle))
    }

    func testAGivenReferenceIsUsedOverTheBundlesOwn() throws {
        let bundle = try PrimerSchemeBundle.load(from: Self.makeBundle(named: "Lab-V1", in: folder, withReference: true))
        let given = folder.appendingPathComponent("other.fasta")
        XCTAssertEqual(try AmpliconPrimerSchemeResolver.inputs(scheme: bundle, reference: given).reference, given)
    }

    func testABundleWithNoReferenceNeedsOneGivenAndSaysSo() throws {
        let bundle = try PrimerSchemeBundle.load(from: Self.makeBundle(named: "Bare-V1", in: folder, withReference: false))
        XCTAssertNil(AmpliconPrimerSchemeResolver.bundledReference(of: bundle))
        XCTAssertThrowsError(try AmpliconPrimerSchemeResolver.inputs(scheme: bundle, reference: nil)) { error in
            XCTAssertEqual(error as? AmpliconPrimerSchemeResolver.Problem, .noReference(scheme: "Bare-V1"))
            XCTAssertEqual(error.localizedDescription,
                           "The primer scheme Bare-V1 holds no reference sequence. Give --reference with the FASTA its "
                               + "primers sit on.")
        }
    }

    func testANameFindsABuiltInBundleAndAPathFindsAFolder() throws {
        let builtIn = folder.appendingPathComponent("builtin", isDirectory: true)
        try FileManager.default.createDirectory(at: builtIn, withIntermediateDirectories: true)
        _ = try Self.makeBundle(named: "Kit-A", in: builtIn, withReference: false)
        _ = try Self.makeBundle(named: "Kit-B", in: builtIn, withReference: true)
        let schemes = AmpliconPrimerSchemeResolver.builtInSchemes(in: [builtIn])
        XCTAssertEqual(schemes.map(\.manifest.name), ["Kit-A", "Kit-B"])
        XCTAssertEqual(try AmpliconPrimerSchemeResolver.scheme(named: "Kit-B", builtIn: schemes).manifest.name, "Kit-B")

        let lab = try Self.makeBundle(named: "Lab-V1", in: folder, withReference: true)
        XCTAssertEqual(try AmpliconPrimerSchemeResolver.scheme(named: lab.path, builtIn: schemes).manifest.name, "Lab-V1")

        XCTAssertThrowsError(try AmpliconPrimerSchemeResolver.scheme(named: "Kit-C", builtIn: schemes)) { error in
            XCTAssertEqual(error.localizedDescription, "No primer scheme is named Kit-C. Built-in schemes are Kit-A, Kit-B.")
        }
        let plain = folder.appendingPathComponent("not-a-scheme", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        XCTAssertThrowsError(try AmpliconPrimerSchemeResolver.scheme(named: plain.path, builtIn: schemes)) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("\(plain.path) is not a primer scheme bundle."),
                          error.localizedDescription)
        }
    }

    func testABEDFileGivenAsASchemeIsPointedToPrimerBED() {
        for value in ["lab.bed", "/s/Lab.BED"] {
            XCTAssertThrowsError(try AmpliconPrimerSchemeResolver.scheme(named: value, builtIn: [])) { error in
                XCTAssertEqual(
                    error.localizedDescription,
                    "\(value) is not a primer scheme bundle. It is a BED file. Give it with --primer-bed, and the FASTA its primers sit on with --reference."
                )
            }
        }
    }

    /// REV-F9 SF2: every built-in scheme's BED reads through the primer BED route. The built-in QIAseq scheme names
    /// alternates `QIAseq_24-2_LEFT` with no partner, and at F9's head it was refused.
    func testEveryBuiltInSchemeParsesThroughThePrimerBEDRoute() throws {
        let schemes = AmpliconPrimerSchemeResolver.builtInSchemes()
        XCTAssertTrue(schemes.contains { $0.manifest.name == "QIASeqDIRECT-SARS2" })
        for scheme in schemes {
            let text = try String(contentsOf: scheme.bedURL, encoding: .utf8)
            XCTAssertNoThrow(try AmpliconPrimerScheme(bedText: text, fileName: "\(scheme.url.lastPathComponent)/primers.bed"),
                             scheme.manifest.name)
        }
    }

    /// A bundle in an earlier folder wins over one of the same name in a later folder, so Workflow resources can carry a
    /// bundle the app's resources also hold.
    func testTheFirstFolderWinsForOneName() throws {
        let first = folder.appendingPathComponent("first", isDirectory: true)
        let second = folder.appendingPathComponent("second", isDirectory: true)
        for parent in [first, second] { try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true) }
        _ = try Self.makeBundle(named: "Kit-A", in: first, withReference: true)
        _ = try Self.makeBundle(named: "Kit-A", in: second, withReference: false)
        let schemes = AmpliconPrimerSchemeResolver.builtInSchemes(in: [first, second])
        XCTAssertEqual(schemes.count, 1)
        XCTAssertNotNil(AmpliconPrimerSchemeResolver.bundledReference(of: try XCTUnwrap(schemes.first)))
    }
}
