// LinkedAlignmentSourcePathTests.swift - The app's primer trim and variant calling routes read a BAM linked outside the bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

/// ALIGNMENT-SOURCEPATH-JOIN-SITES: a track whose `sourcePath` is an absolute path outside the bundle folder was joined
/// onto the bundle folder, so the Inspector, the Primer Trim and Call Variants dialogs and the UI test primer trim
/// looked for `<bundle>/<absolute path>`, a file that is not there. Each now takes the file from the bundle's resolver.
@MainActor
final class LinkedAlignmentSourcePathTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("linked-alignment-source-path-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private struct Fixture {
        let bundleURL: URL
        let bundle: ReferenceBundle
        let linkedBAM: URL
    }

    /// A bundle with one BAM track linked by its absolute path to `outside/sample.sorted.bam`, beside the bundle folder,
    /// with its index and a Lungfish primer trim sidecar next to it. The bundle folder holds no BAM of its own.
    private func makeFixture() throws -> Fixture {
        let outside = tempDir.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let linkedBAM = outside.appendingPathComponent("sample.sorted.bam")
        try Data("BAM-bytes".utf8).write(to: linkedBAM)
        try Data("BAI-bytes".utf8).write(to: URL(fileURLWithPath: linkedBAM.path + ".bai"))
        let provenance = BAMPrimerTrimProvenance(
            operation: "primer-trim",
            primerScheme: .init(
                bundleName: "QIASeqDIRECT-SARS2", bundleSource: "built-in", bundleVersion: "1.0.0",
                canonicalAccession: "MN908947.3"
            ),
            sourceBAMRelativePath: "alignments/untrimmed.bam",
            ivarVersion: "1.4.2",
            ivarTrimArgs: ["trim", "-b", "primers.bed"],
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(provenance).write(to: PrimerTrimProvenanceLoader.sidecarURL(forBAMAt: linkedBAM))

        let bundleURL = tempDir.appendingPathComponent("Linked.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let manifest = BundleManifest(
            name: "Linked",
            identifier: "bundle.linked-\(UUID().uuidString)",
            source: SourceInfo(organism: "Virus", assembly: "TestAssembly", database: "Test"),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln-1", name: "Linked sample", format: .bam,
                    sourcePath: linkedBAM.path, indexPath: linkedBAM.path + ".bai"
                ),
            ]
        )
        try manifest.save(to: bundleURL)
        return Fixture(bundleURL: bundleURL, bundle: ReferenceBundle(url: bundleURL, manifest: manifest), linkedBAM: linkedBAM)
    }

    private func makeScheme() throws -> PrimerSchemeBundle {
        let schemeURL = tempDir.appendingPathComponent("sample.lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: schemeURL, withIntermediateDirectories: true)
        let manifestJSON = """
        {
          "schema_version": 1,
          "name": "sample",
          "display_name": "Sample Scheme",
          "reference_accessions": [{ "accession": "MN908947.3", "canonical": true }],
          "primer_count": 1,
          "amplicon_count": 1,
          "source": "test-fixture",
          "version": "0.1.0",
          "created": "2026-04-24T00:00:00Z"
        }
        """
        try manifestJSON.write(to: schemeURL.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try "MN908947.3\t0\t24\tp1_L\t60\t+\n".write(
            to: schemeURL.appendingPathComponent("primers.bed"), atomically: true, encoding: .utf8
        )
        try "# stub\n".write(to: schemeURL.appendingPathComponent("PROVENANCE.md"), atomically: true, encoding: .utf8)
        return try PrimerSchemeBundle.load(from: schemeURL)
    }

    func testCallVariantsDialogFindsThePrimerTrimRecordOfALinkedBAM() throws {
        let fixture = try makeFixture()
        let state = BAMVariantCallingDialogState(bundle: fixture.bundle, sidebarItems: [])

        XCTAssertEqual(state.autoConfirmedPrimerTrim?.primerScheme.bundleName, "QIASeqDIRECT-SARS2",
                       "the sidecar beside the linked BAM should be read")
        XCTAssertTrue(state.ivarPrimerTrimConfirmed)
    }

    func testPrimerTrimDialogRequestNamesTheLinkedBAM() throws {
        let fixture = try makeFixture()
        let scheme = try makeScheme()
        let state = BAMPrimerTrimDialogState(
            bundle: fixture.bundle, availability: .available, builtInSchemes: [scheme], projectSchemes: []
        )
        state.alignmentTrackID = "aln-1"
        state.selectScheme(id: scheme.manifest.name)

        let request = try XCTUnwrap(state.prepareForRun())
        XCTAssertEqual(request.sourceBAMURL.standardizedFileURL.path, fixture.linkedBAM.standardizedFileURL.path)
    }

    /// W2-1-BIO SF1: when the BAM vanishes while the dialog is open (or its drive is unmounted), `prepareForRun` used to
    /// answer nil, and the launcher's "Primer Trim Not Ready" alert then said "Ready to trim using <scheme>." The request
    /// is built as before and the CLI says which file is missing.
    func testPrimerTrimDialogStillBuildsARequestWhenTheLinkedBAMIsGone() throws {
        let fixture = try makeFixture()
        let scheme = try makeScheme()
        let state = BAMPrimerTrimDialogState(
            bundle: fixture.bundle, availability: .available, builtInSchemes: [scheme], projectSchemes: []
        )
        state.alignmentTrackID = "aln-1"
        state.selectScheme(id: scheme.manifest.name)
        try FileManager.default.removeItem(at: fixture.linkedBAM)

        XCTAssertNotNil(
            state.prepareForRun(),
            "the CLI says the file is missing; the dialog does not stop with an alert that says ready"
        )
    }

    func testInspectorFindsThePrimerTrimRecordOfALinkedBAM() throws {
        let fixture = try makeFixture()
        let viewModel = ReadStyleSectionViewModel()

        viewModel.loadStatistics(from: fixture.bundle)

        XCTAssertEqual(viewModel.primerTrimProvenance?.primerScheme.bundleName, "QIASeqDIRECT-SARS2",
                       "the sidecar beside the linked BAM should be read")
    }

    func testUITestPrimerTrimBackendCopiesTheLinkedBAM() throws {
        let fixture = try makeFixture()
        let scheme = try makeScheme()

        let result = try AppUITestPrimerTrimBackend.writeResult(
            bundleURL: fixture.bundleURL, alignmentTrackID: "aln-1", scheme: scheme,
            outputTrackName: "Trimmed", cliArguments: ["bam", "primer-trim"],
            minReadLength: 30, minQuality: 20, slidingWindow: 4, primerOffset: 0
        )

        XCTAssertEqual(try Data(contentsOf: result.bamURL), Data("BAM-bytes".utf8))
        XCTAssertEqual(try Data(contentsOf: result.indexURL), Data("BAI-bytes".utf8))
    }
}
