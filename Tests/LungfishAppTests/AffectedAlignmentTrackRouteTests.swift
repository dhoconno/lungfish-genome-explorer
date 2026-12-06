// AffectedAlignmentTrackRouteTests.swift - A trimmed BAM's alignment track shows the Affected rows of its primer trim
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane C-AFFTRACK (AFFECTED-ALIGNMENT-TRACK-NO-ROUTE, ruling R2-d). `lungfish bam primer-trim` adopts the trimmed BAM as an
// alignment track of the bundle, at `alignments/primer-trimmed/<id>.bam`, with its record beside it
// (`BAMPrimerTrimSubcommand.swift:440-478`). The bundle's Source picker offers its alignment tracks by the route its variant
// tracks take (`InspectorViewController+PublicAPI.swift`, `updateBundleMetadata`), so selecting a trimmed track reads that
// record and shows its rows. The rows are read by backlog id, so the tests build where a row does not exist yet.

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class AffectedAlignmentTrackRouteTests: XCTestCase {
    private let strandlessRow = "PRIMER-BED-NO-STRAND-WRONG-TRIM"
    private let lineEndRow = "BAM-PRIMER-TRIM-BED-CR"
    private let trackName = "Trimmed reads"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("afftrack-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private static let bed6 = "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\n"
    private static let bed5 = "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\tnCoV-2019_1\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\tnCoV-2019_1\n"

    /// `bed` with every line end written as `end`.
    private static func ends(_ bed: String, _ end: String) -> String { bed.replacingOccurrences(of: "\n", with: end) }

    /// An imported primer scheme bundle for MN908947.3, with NC_045512.2 as an equivalent name, whose `primers.bed` is `bed`.
    private func scheme(_ bed: String) throws -> URL {
        let bundle = root.appendingPathComponent("scheme-\(UUID().uuidString).lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let manifest = """
            {"schema_version": 1, "name": "scheme", "display_name": "scheme",
             "reference_accessions": [{"accession": "MN908947.3", "canonical": true},
                                      {"accession": "NC_045512.2", "equivalent": true}],
             "primer_count": 2, "amplicon_count": 1, "source": "imported", "created": "2026-11-20T00:00:00Z"}
            """
        try Data(manifest.utf8).write(to: bundle.appendingPathComponent("manifest.json"))
        try Data(bed.utf8).write(to: bundle.appendingPathComponent("primers.bed"))
        try Data("# scheme\n".utf8).write(to: bundle.appendingPathComponent("PROVENANCE.md"))
        return bundle
    }

    /// A reference bundle with one alignment track, a BAM that `app` primer-trimmed with `scheme` against `target`, the
    /// reference name of the BAM, with the record `BAMPrimerTrimPipeline` writes beside it. A nil `scheme` leaves the BAM
    /// untrimmed, with no record. The record names the BED as a `.reference`, a deleted temp copy when the trim renamed the
    /// reference, as `BAMPrimerTrimPipeline.swift:327-330` writes it. `variants` are written into the manifest too.
    private func bundle(
        trimmedWith scheme: URL?, app: String = "Lungfish 2026.11.23 (15288)", target: String = "MN908947.3",
        variants: [VariantTrackInfo] = []
    ) throws -> (url: URL, manifest: BundleManifest) {
        let bundle = root.appendingPathComponent("Reference-\(UUID().uuidString).lungfishref", isDirectory: true)
        let bam = bundle.appendingPathComponent("alignments/primer-trimmed/trk.bam")
        try FileManager.default.createDirectory(at: bam.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("variants"), withIntermediateDirectories: true)
        try Data("bam".utf8).write(to: bam)
        if let scheme {
            let source = bundle.appendingPathComponent("alignments/source.bam")
            try Data("bam".utf8).write(to: source)
            let bed = target == "MN908947.3"
                ? scheme.appendingPathComponent("primers.bed")
                : root.appendingPathComponent("tmp/primers-\(UUID().uuidString).bed")
            let provenance = BAMPrimerTrimProvenance(
                operation: "primer-trim",
                primerScheme: .init(bundleName: "scheme", bundleSource: "imported", bundleVersion: nil, canonicalAccession: "MN908947.3"),
                sourceBAMRelativePath: "source.bam", ivarVersion: "1.4.4", ivarTrimArgs: ["trim", "-b", bed.path],
                timestamp: Date(timeIntervalSince1970: 1_795_000_000),
                workflowVersion: app,
                resolvedOptions: ["primer_scheme": scheme.path, "target_reference": target, "output_bam": bam.path],
                inputFiles: [
                    FileRecord(path: source.path, sha256: String(repeating: "a", count: 64), sizeBytes: 3, format: .bam, role: .input),
                    FileRecord(path: bed.path, sha256: String(repeating: "b", count: 64), sizeBytes: 90, format: .bed, role: .reference),
                ]
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(provenance).write(to: PrimerTrimProvenanceLoader.sidecarURL(forBAMAt: bam))
        }
        let track = AlignmentTrackInfo(
            id: "trk", name: trackName, sourcePath: "alignments/primer-trimmed/trk.bam",
            indexPath: "alignments/primer-trimmed/trk.bam.bai"
        )
        let manifest = BundleManifest(
            name: "Reference", identifier: "test.afftrack", source: SourceInfo(organism: "SARS-CoV-2", assembly: "MN908947.3"),
            variants: variants, alignments: [track], recordStore: nil
        )
        try manifest.save(to: bundle)
        return (bundle, manifest)
    }

    /// The backlog ids the Inspector's Warnings show once the Source picker of the open bundle selects the source `name`.
    private func shown(selecting name: String, in opened: (url: URL, manifest: BundleManifest)) async throws -> [String] {
        let inspector = InspectorViewController()
        inspector.updateBundleMetadata(manifest: opened.manifest, bundleURL: opened.url)
        let model = inspector.viewModel.provenanceSectionViewModel
        defer { model.clear() }
        let source = try XCTUnwrap(
            model.sources.first { $0.name == name }, "the Source picker offers \(model.sources.map(\.name)), not \(name)"
        )
        model.selectSource(id: source.id)
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(finished, "the lookup of \(name) ended")
        XCTAssertNotNil(model.resolvedEnvelope, "the lookup of \(name) found its record")
        return model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }
            .compactMap { warning in AffectedResults.rows.first { $0.words == warning.message }?.backlogID }
    }

    func testSelectingATrimmedAlignmentTrackShowsTheStrandlessSchemeRow() async throws {
        let opened = try bundle(trimmedWith: try scheme(Self.bed5))
        let shown = try await shown(selecting: trackName, in: opened)
        XCTAssertEqual(shown, [strandlessRow])
    }

    func testSelectingACRLFTrimmedAlignmentTrackShowsTheCRLFRow() async throws {
        let crlf = try scheme(Self.ends(Self.bed6, "\r\n"))
        let renamed = try await shown(selecting: trackName, in: try bundle(trimmedWith: crlf, target: "NC_045512.2"))
        XCTAssertEqual(renamed, [lineEndRow], "a Windows BED on a trim that renamed the reference")
        let oldMac = try scheme(Self.ends(Self.bed6, "\r"))
        let canonicalCR = try await shown(selecting: trackName, in: try bundle(trimmedWith: oldMac))
        XCTAssertEqual(canonicalCR, [lineEndRow], "an old Mac BED on any route")
        let canonicalCRLF = try await shown(selecting: trackName, in: try bundle(trimmedWith: crlf))
        XCTAssertEqual(canonicalCRLF, [], "iVar read a Windows BED in full when the trim kept the scheme's name")
    }

    func testATrimBothStrandlessAndCRLFShowsBothRows() async throws {
        let crlf = try scheme(Self.ends(Self.bed5, "\r\n"))
        let shown = try await shown(selecting: trackName, in: try bundle(trimmedWith: crlf, target: "NC_045512.2"))
        XCTAssertEqual(shown, [strandlessRow, lineEndRow])
    }

    func testATrimMadeAfterBuild15288ShowsNoRow() async throws {
        let crlf = try scheme(Self.ends(Self.bed5, "\r\n"))
        let later = try bundle(trimmedWith: crlf, app: "Lungfish 2026.11.24 (17377)", target: "NC_045512.2")
        let shown = try await shown(selecting: trackName, in: later)
        XCTAssertEqual(shown, [], "2026.11.24 holds both fixes")
    }

    func testAnUntrimmedAlignmentTrackShowsNoRow() async throws {
        let inspector = InspectorViewController()
        let untrimmed = try bundle(trimmedWith: nil)
        inspector.updateBundleMetadata(manifest: untrimmed.manifest, bundleURL: untrimmed.url)
        let model = inspector.viewModel.provenanceSectionViewModel
        XCTAssertEqual(model.sources.map(\.name), ["Bundle", trackName], "the track is offered with no record")
        let source = try XCTUnwrap(model.sources.last)
        model.selectSource(id: source.id)
        await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.isEmpty)
        model.clear()
        let shown = try await shown(selecting: trackName, in: try bundle(trimmedWith: try scheme(Self.bed6)))
        XCTAssertEqual(shown, [], "a six-column LF scheme")
    }

    func testAVariantTrackCalledFromATrimmedBAMShowsTheRow() async throws {
        let calls = VariantTrackInfo(id: "calls", name: "LoFreq calls", path: "variants/calls.db", indexPath: "variants/calls.db")
        let opened = try bundle(trimmedWith: try scheme(Self.bed5), variants: [calls])
        try Data("db".utf8).write(to: opened.url.appendingPathComponent("variants/calls.db"))
        var record = ProvenanceEnvelope.fixture()
        record.workflowName = AffectedResults.RecordName.variantsCall
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.25 (18076)")
        record.options = ProvenanceOptions(explicit: [
            "bundlePath": .string(opened.url.path), "alignmentTrackID": .string("trk"), "caller": .string("lofreq"),
        ])
        record.steps = []
        _ = try ProvenanceWriter(signingProvider: nil)
            .write(record, toSidecar: opened.url.appendingPathComponent("variants/calls.lungfish-provenance.json"))
        let shown = try await shown(selecting: "LoFreq calls", in: opened)
        XCTAssertEqual(shown, [strandlessRow], "a call of 2026.11.25 keeps the rows of the 2026.11.23 trim it read")
    }
}
