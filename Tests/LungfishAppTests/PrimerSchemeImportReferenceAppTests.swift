// PrimerSchemeImportReferenceAppTests.swift - Import Primer Scheme keeps a reference and refuses a BED LGE cannot run
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

/// F10 brief item 8: the Import Primer Scheme wizard takes an optional reference FASTA and keeps it in the project
/// bundle, so the downsampling pickers list the scheme under In This Project and need no reference. A BED the
/// downsampler's reader refuses is refused by the wizard, naming the file and the line.
@MainActor
final class PrimerSchemeImportReferenceAppTests: XCTestCase {
    private var project: URL!

    override func setUpWithError() throws {
        project = try TestTempDirectory.make(prefix: "wizard-reference")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(project)
    }

    private func write(_ name: String, _ lines: [String]) throws -> URL {
        let url = project.appendingPathComponent(name)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testTheWizardKeepsAReferenceAndThePickersNeedNone() throws {
        let bed = try write("lab8.bed", [
            "MN908947.3\t0\t24\tlabA_1_LEFT_1\t1\t+\tACGTACGTACGTACGTACGTACGT\tpw=1.0",
            "MN908947.3\t400\t424\tlabB_1_RIGHT_1\t1\t-\tACGTACGTACGTACGTACGTACGT\tpw=1.0",
        ])
        let reference = try write("ref.fasta", [">MN908947.3", String(repeating: "ACGT", count: 250)])
        let result = try PrimerSchemeImportViewModel().performImport(
            bedURL: bed, fastaURL: nil, referenceURL: reference, attachments: [], name: "Lab8", displayName: "Lab 8",
            canonicalAccession: "", equivalentAccessions: [], projectURL: project
        )
        let bundle = try PrimerSchemeBundle.load(from: result.bundleURL)
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(bundle.referenceURL)), try Data(contentsOf: reference))
        XCTAssertEqual(bundle.manifest.referenceFasta?.contigs, [.init(name: "MN908947.3", length: 1000)])

        let listed = try XCTUnwrap(PrimerSchemesFolder.listBundles(in: project).first, "the project lists the scheme")
        let controls = FASTQImportAmpliconDownsampleControls(builtIn: [], project: [listed])
        XCTAssertTrue(controls.schemePopup.itemTitles.contains("In This Project"))
        controls.checkbox.performClick(nil)
        controls.selectScheme(at: listed.url)
        XCTAssertTrue(controls.isValid, controls.statusLabel.stringValue)
        XCTAssertEqual(controls.referenceLabel.stringValue, "Reference: from the scheme")
        XCTAssertEqual(controls.primerInput?.scheme, listed.url.path)
    }

    func testTheWizardRefusesABEDTheDownsamplerCannotReadNamingTheFileAndTheLine() throws {
        let bed = try write("lab.bed", ["MN908947.3\t0\t24\tlabA_1_LEFT_1\t1\t+", "MN908947.3\t400"])
        XCTAssertThrowsError(try PrimerSchemeImportViewModel().performImport(
            bedURL: bed, fastaURL: nil, attachments: [], name: "Lab", displayName: "", canonicalAccession: "MN908947.3",
            equivalentAccessions: [], projectURL: project
        )) { error in
            XCTAssertEqual(error.localizedDescription, "Line 2 of lab.bed has 2 columns. A primer BED line has 4 to 8.")
        }
        XCTAssertTrue(PrimerSchemesFolder.listBundles(in: project).isEmpty)
    }
}
