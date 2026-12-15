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

    // MARK: - Viral Recon from the command

    private let commandRowID = "PRIMER-BED-NO-STRAND-CLI"

    /// The record of `lungfish workflow run nf-core/viralrecon` made by `app`, whose `primer_bed` is a file of `bed` where
    /// the caller keeps it, as `viralReconInputRecords` lists it (the BED as the caller gave it, not a staged copy).
    private func commandRun(bed: String, app: String) throws -> ProvenanceEnvelope {
        let file = root.appendingPathComponent("caller-\(UUID().uuidString)/scheme.bed")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bed.utf8).write(to: file)
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "nf-core/viralrecon"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.files = [ProvenanceFileDescriptor(
            path: file.path, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .bed, role: .input
        )]
        return envelope
    }

    /// L6 fix round (review BIO backlog 5). The command gave iVar the caller's primer BED as it was, so a BED with no
    /// strand column cut real bases from reads, up to the build before the fix, though the wizard's staging took strands
    /// from names after 15288. A record that names such a BED wherever it sits shows the row of its build.
    func testACommandRunThatNamedAStrandlessBEDShowsTheRowOfItsBuild() throws {
        func shown(_ bed: String, _ app: String) throws -> [String] {
            AffectedResults.rows(for: try commandRun(bed: bed, app: app), kind: .viralRecon).map(\.backlogID)
                .filter { [rowID, commandRowID].contains($0) }
        }
        XCTAssertEqual(try shown(Self.bed5, "Lungfish 2026.11.23 (15288)"), [rowID], "the older row holds 15288")
        XCTAssertEqual(try shown(Self.bed5, "Lungfish 2026.11.27 (18228)"), [commandRowID])
        XCTAssertEqual(try shown(Self.bed5, "Lungfish 2026.12.1 (18407)"), [commandRowID])
        XCTAssertEqual(try shown(Self.bed5, "Lungfish 2026.12.2 (18532)"), [commandRowID], "Preview 2026.12.2")
        XCTAssertEqual(try shown(Self.bed6, "Lungfish 2026.12.1 (18407)"), [], "a BED with a strand column")

        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == commandRowID }, commandRowID)
        XCTAssertEqual(row.kinds, [.viralReconStrandlessPrimerBED])
        XCTAssertEqual(row.firstBuild, 15289, "the first build after the older row's last, Preview 2026.11.23 (15288)")
        // The program branch took the L6 fix round by cherry-pick, so the fix is f7550048c here (5f55be65a on the lane's
        // branch) and its build is the count of this branch (L6 fix review B1, item 6).
        XCTAssertEqual(row.fixCommit, "f7550048c", "the fix as the program branch holds it")
        XCTAssertEqual(AffectedResults.fixCommitBuilds[row.fixCommit], 18576, "git rev-list --count f7550048c")
        XCTAssertEqual(row.lastBuild, 18532, "Preview 2026.12.2, the newest published build, lacks f7550048c")
        XCTAssertEqual(row.whatToDo, "Run Viral Recon again with this version.")
    }

    /// The command row's options set to `options`, as `viralReconRunOptions` records what the caller passed.
    private func shownCommandRow(_ bed: String, app: String, options: [String: String]) throws -> Bool {
        var envelope = try commandRun(bed: bed, app: app)
        envelope.options = ProvenanceOptions(explicit: options.mapValues { .string($0) }, resolvedDefaults: [:])
        return AffectedResults.rows(for: envelope, kind: .viralRecon).map(\.backlogID).contains(commandRowID)
    }

    /// L6 fix review BIO SF3. iVar trims primers only in the Illumina amplicon branch of viralrecon, and not when a skip
    /// option turns it off (`workflows/viralrecon.nf:387-390`), so a run that never ran iVar's trim keeps no row whose
    /// words say iVar cut bases.
    func testTheCommandRowStaysOffARunThatNeverRanIVarTrim() throws {
        let app = "Lungfish 2026.12.1 (18407)"
        XCTAssertTrue(try shownCommandRow(Self.bed5, app: app, options: [:]), "no options, as a run with the defaults")
        XCTAssertTrue(try shownCommandRow(Self.bed5, app: app, options: ["platform": "illumina", "protocol": "amplicon"]))
        XCTAssertFalse(try shownCommandRow(Self.bed5, app: app, options: ["platform": "nanopore"]), "Nanopore")
        XCTAssertFalse(try shownCommandRow(Self.bed5, app: app, options: ["skip_ivar_trim": "true"]), "skip_ivar_trim")
        XCTAssertFalse(try shownCommandRow(Self.bed5, app: app, options: ["skip_variants": "true"]), "skip_variants")
    }

    // MARK: - Viral Recon from the command, lone carriage returns

    private let carriageReturnRowID = "VIRALRECON-PRIMER-BED-CR"
    private let commandCarriageReturnRowID = "VIRALRECON-PRIMER-BED-CR-CLI"

    private func twoPrimers(_ end: String) -> String {
        "MN908947.3\t30\t54\tnCoV_1_LEFT\t1\t+" + end + "MN908947.3\t385\t410\tnCoV_1_RIGHT\t1\t-" + end
    }

    /// L6 fix review BIO SF2 (PRIMER-BED-CR-IVAR). The command gave iVar the caller's BED as it was, so a BED with lone
    /// carriage returns had iVar trim only its first primer, up to the build before the fix, though the wizard's staging
    /// wrote newline ends after 15288. A record that names such a BED wherever it sits shows the row of its build. A
    /// CRLF BED is read line by line, so it shows neither row.
    func testACommandRunThatNamedALoneCarriageReturnBEDShowsTheRowOfItsBuild() throws {
        func shown(_ bed: String, _ app: String) throws -> [String] {
            AffectedResults.rows(for: try commandRun(bed: bed, app: app), kind: .viralRecon).map(\.backlogID)
                .filter { [carriageReturnRowID, commandCarriageReturnRowID].contains($0) }
        }
        let loneCR = twoPrimers("\r")
        XCTAssertEqual(try shown(loneCR, "Lungfish 2026.11.23 (15288)"), [carriageReturnRowID], "the older row holds 15288")
        XCTAssertEqual(try shown(loneCR, "Lungfish 2026.11.27 (18228)"), [commandCarriageReturnRowID])
        XCTAssertEqual(try shown(loneCR, "Lungfish 2026.12.2 (18532)"), [commandCarriageReturnRowID], "Preview 2026.12.2")
        XCTAssertEqual(try shown(twoPrimers("\r\n"), "Lungfish 2026.12.2 (18532)"), [], "CRLF ends")
        XCTAssertEqual(try shown(twoPrimers("\n"), "Lungfish 2026.12.2 (18532)"), [], "LF ends")
        XCTAssertEqual(try shown(twoPrimers("\r\n"), "Lungfish 2026.11.23 (15288)"), [], "a caller's CRLF BED at 15288")

        var nanopore = try commandRun(bed: loneCR, app: "Lungfish 2026.12.2 (18532)")
        nanopore.options = ProvenanceOptions(explicit: ["platform": .string("nanopore")], resolvedDefaults: [:])
        XCTAssertFalse(AffectedResults.rows(for: nanopore, kind: .viralRecon).map(\.backlogID)
            .contains(commandCarriageReturnRowID), "Nanopore runs no iVar trim")

        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == commandCarriageReturnRowID }, commandCarriageReturnRowID)
        XCTAssertEqual(row.kinds, [.viralReconPrimerBEDWithCR])
        XCTAssertEqual(row.firstBuild, 15289, "the first build after the older row's last, Preview 2026.11.23 (15288)")
        XCTAssertEqual(row.lastBuild, 18532, "Preview 2026.12.2, the newest published build, lacks the fix")
        // As above: the program branch's own commit of the lone-CR fix (3b37b3756 on the lane's branch) and its count.
        XCTAssertEqual(row.fixCommit, "d1909560f", "the fix as the program branch holds it")
        XCTAssertEqual(AffectedResults.fixCommitBuilds[row.fixCommit], 18581, "git rev-list --count d1909560f")
        XCTAssertGreaterThan(try XCTUnwrap(AffectedResults.fixCommitBuilds[row.fixCommit]), 18532, "the fix came after 18532")
        XCTAssertEqual(row.sentence, "This run's primer BED file has old Mac line ends, and the lungfish command that ran it "
            + "gave the file to iVar as it was, so iVar trimmed only the first primer and left the others on the reads, with "
            + "no warning.")
        XCTAssertEqual(row.whatToDo, "Run Viral Recon again with this version.")
    }
}
