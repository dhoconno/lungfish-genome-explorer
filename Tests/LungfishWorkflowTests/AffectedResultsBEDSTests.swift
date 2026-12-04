// AffectedResultsBEDSTests.swift - The affected row of a trim or Viral Recon run from a strandless primer scheme
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane BEDS (PRIMER-BED-NO-STRAND-WRONG-TRIM, ARCH Q-A1). Up to build 15288 BAM primer trim and Viral Recon gave iVar
/// a scheme's BED file with no strand column, so iVar cut real bases from some reads near primer sites. A trimmed BAM
/// whose record names a strandless scheme, and a Viral Recon run whose staged BED has no strand column, show the row.
///
/// The row is read by its backlog id and the kinds by what ``AffectedResults/kind(of:)`` returns, so the tests build
/// where the row does not exist yet.
final class AffectedResultsBEDSTests: XCTestCase {
    private let rowID = "PRIMER-BED-NO-STRAND-WRONG-TRIM"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("beds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private static let bed6 = "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\n"
    private static let bed5 = "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\tnCoV-2019_1\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\tnCoV-2019_1\n"

    /// An imported primer scheme bundle whose `primers.bed` is `bed`.
    private func scheme(_ bed: String) throws -> URL {
        let bundle = root.appendingPathComponent("scheme-\(UUID().uuidString).lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let manifest = """
            {"schema_version": 1, "name": "scheme", "display_name": "scheme",
             "reference_accessions": [{"accession": "MN908947.3", "canonical": true}],
             "primer_count": 2, "amplicon_count": 1, "source": "imported", "created": "2026-11-20T00:00:00Z"}
            """
        try Data(manifest.utf8).write(to: bundle.appendingPathComponent("manifest.json"))
        try Data(bed.utf8).write(to: bundle.appendingPathComponent("primers.bed"))
        try Data("# scheme\n".utf8).write(to: bundle.appendingPathComponent("PROVENANCE.md"))
        return bundle
    }

    /// The record of a BAM primer trim made by `app` with the scheme at `bundle`, as `BAMPrimerTrimPipeline.swift` writes
    /// it beside the trimmed BAM and as the Inspector's lookup reads it (`PrimitiveProvenanceEnvelopeAdapter`).
    private func trimRecord(scheme bundle: URL, app: String = "Lungfish 2026.11.23 (15288)") throws -> ProvenanceEnvelope {
        let bam = root.appendingPathComponent("in.bam")
        try Data("bam".utf8).write(to: bam)
        let provenance = BAMPrimerTrimProvenance(
            operation: "primer-trim",
            primerScheme: .init(bundleName: "scheme", bundleSource: "imported", bundleVersion: nil, canonicalAccession: "MN908947.3"),
            sourceBAMRelativePath: "in.bam", ivarVersion: "1.4.4", ivarTrimArgs: ["trim", "-b", bundle.path + "/primers.bed"],
            timestamp: Date(timeIntervalSince1970: 1_795_000_000),
            workflowVersion: app,
            resolvedOptions: ["primer_scheme": bundle.path, "target_reference": "MN908947.3"],
            inputFiles: [
                ProvenanceRecorder.fileRecord(url: bam, format: .bam, role: .input),
                ProvenanceRecorder.fileRecord(url: bundle.appendingPathComponent("primers.bed"), format: .bed, role: .reference),
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let sidecar = root.appendingPathComponent("trimmed.primer-trim-provenance.json")
        return try PrimitiveProvenanceEnvelopeAdapter.decode(try encoder.encode(provenance), sourceURL: sidecar).envelope
    }

    /// The rows a trimmed BAM shows, whose Inspector kind is the one its record names (`ProvenanceInspectorViewModel+Affected.swift:53-55`).
    private func shownOnTrim(_ envelope: ProvenanceEnvelope) -> [String] {
        AffectedResults.kind(of: envelope).map { AffectedResults.rows(for: envelope, kind: $0).map(\.backlogID) } ?? []
    }

    func testATrimFrom15288WithAStrandlessSchemeShowsTheRow() throws {
        for app in ["Lungfish 2026.11.23 (15288)", "Lungfish 2026.11.21 (15190)"] {
            XCTAssertEqual(shownOnTrim(try trimRecord(scheme: try scheme(Self.bed5), app: app)), [rowID], app)
        }
    }

    func testATrimWithASixColumnSchemeShowsNoRow() throws {
        XCTAssertEqual(shownOnTrim(try trimRecord(scheme: try scheme(Self.bed6))), [])
        XCTAssertEqual(shownOnTrim(try trimRecord(scheme: try scheme(Self.bed5), app: "Lungfish dev")), [], "no build number")
    }

    func testTheRowNamesItsBuildsAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 trims with a strandless scheme")
        XCTAssertEqual(row.whatToDo, "Run the trim or Viral Recon again with this version.")
    }

    // MARK: - Viral Recon

    private func viralReconRun(staged bed: String) throws -> ProvenanceEnvelope {
        let primers = root.appendingPathComponent("run-\(UUID().uuidString)/inputs/primers", isDirectory: true)
        try FileManager.default.createDirectory(at: primers, withIntermediateDirectories: true)
        let staged = primers.appendingPathComponent("primers.bed")
        try Data(bed.utf8).write(to: staged)
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "nf-core/viralrecon"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.23 (15288)")
        envelope.files = [ProvenanceFileDescriptor(
            path: staged.path, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .bed, role: .input
        )]
        return envelope
    }

    func testAViralReconRunThatStagedAStrandlessBEDShowsTheRow() throws {
        let six = AffectedResults.rows(for: try viralReconRun(staged: Self.bed6), kind: .viralRecon).map(\.backlogID)
        XCTAssertFalse(six.contains(rowID))
        let five = AffectedResults.rows(for: try viralReconRun(staged: Self.bed5), kind: .viralRecon).map(\.backlogID)
        XCTAssertEqual(five, six + [rowID])
    }
}
