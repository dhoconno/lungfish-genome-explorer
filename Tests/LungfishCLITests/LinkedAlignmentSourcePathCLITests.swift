// LinkedAlignmentSourcePathCLITests.swift - The CLI primer trim and variant calling routes read a BAM linked outside the bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishWorkflow
@testable import LungfishCLI

/// ALIGNMENT-SOURCEPATH-JOIN-SITES: `bam primer-trim` and `variants call` joined a track's `sourcePath` onto the bundle
/// folder, so a BAM linked by an absolute path outside the bundle was looked for at `<bundle>/<absolute path>`.
/// Primer trim stopped with "Source BAM missing on disk", and iVar did not see the primer trim record beside the BAM.
final class LinkedAlignmentSourcePathCLITests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("linked-alignment-source-path-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// A bundle on disk with one BAM track linked by its absolute path to `outside/sample.sorted.bam`, beside the bundle
    /// folder, with its index and a Lungfish primer trim sidecar next to it. The bundle folder holds no BAM.
    private func makeLinkedBundleOnDisk() throws -> (bundleURL: URL, linkedBAM: URL) {
        let outside = tempDir.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let linkedBAM = outside.appendingPathComponent("sample.sorted.bam")
        try Data("bam".utf8).write(to: linkedBAM)
        try Data("bai".utf8).write(to: URL(fileURLWithPath: linkedBAM.path + ".bai"))
        let provenance = BAMPrimerTrimProvenance(
            operation: "primer-trim",
            primerScheme: BAMPrimerTrimProvenance.PrimerSchemeRef(
                bundleName: "ARTIC v4.1", bundleSource: "bundled", bundleVersion: "4.1", canonicalAccession: "MN908947.3"
            ),
            sourceBAMRelativePath: "alignments/source.bam",
            ivarVersion: "1.4.4",
            ivarTrimArgs: ["-e"],
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(provenance).write(to: PrimerTrimProvenanceLoader.sidecarURL(forBAMAt: linkedBAM))

        let bundleURL = tempDir.appendingPathComponent("Linked.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Linked",
            identifier: "bundle.linked",
            source: SourceInfo(organism: "Virus", assembly: "TestAssembly", database: "Test"),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln-1", name: "Linked BAM", format: .bam,
                    sourcePath: linkedBAM.path, indexPath: linkedBAM.path + ".bai"
                ),
            ]
        )
        try manifest.save(to: bundleURL)
        return (bundleURL, linkedBAM)
    }

    func testVariantsCallReadsThePrimerTrimRecordOfALinkedBAM() throws {
        let fixture = try makeLinkedBundleOnDisk()

        let attestation = VariantsCommand.CallSubcommand.resolveIvarPrimerTrimAttestation(
            bundleURL: fixture.bundleURL, alignmentTrackID: "aln-1", caller: .ivar, explicitlyConfirmed: false
        )

        XCTAssertTrue(attestation.confirmed, "the sidecar beside the linked BAM should confirm iVar's primer trim")
        XCTAssertNotNil(attestation.message)
    }

    /// The scheme path names nothing, so a run that finds the linked BAM goes on and stops at the scheme instead.
    func testPrimerTrimFindsALinkedBAMAndGoesOnToTheScheme() async throws {
        let fixture = try makeLinkedBundleOnDisk()
        let subcommand = try BAMCommand.PrimerTrimSubcommand.parse([
            "--bundle", fixture.bundleURL.path,
            "--alignment-track", "aln-1",
            "--scheme", tempDir.appendingPathComponent("absent.lungfishprimers").path,
            "--name", "Trimmed",
        ])

        do {
            _ = try await subcommand.executeForTesting { _ in }
            XCTFail("Expected the absent scheme to stop the run")
        } catch {
            XCTAssertFalse(
                error.localizedDescription.contains("Source BAM missing"),
                "the linked BAM should be found, got: \(error.localizedDescription)"
            )
        }
    }
}
