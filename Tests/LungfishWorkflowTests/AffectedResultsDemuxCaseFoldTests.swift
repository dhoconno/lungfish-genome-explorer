// AffectedResultsDemuxCaseFoldTests.swift - The affected row of demux runs whose sample outputs could share one name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF of backlog zero (2026-11-29, `docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results). DEMUX-SHARED-NAME-CASE-FOLD
/// is S1 (PROBE-S row 3). From 4de448dfa (build 354), which first named each demux output after its barcode, to Preview
/// 2026.11.23 (15288), two barcodes whose output names a Mac disk takes for one, such as S1 and s1, or a barcode named
/// unassigned, shared one file, so one set of reads was lost with exit 0. Lane F1 refuses such runs (22e0ba473). The CLI has
/// no sample sheet, so each output is named after a barcode id of the run's kit, and the row shows on a record whose kit could
/// clash, or whose kit cannot be read (AFF-BIO ruling R1). The tests name the narrower kind by its raw value, so they build at
/// a head where the kind does not exist.
final class AffectedResultsDemuxCaseFoldTests: XCTestCase {
    private static let caseFoldID = "DEMUX-SHARED-NAME-CASE-FOLD"
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("affected-case-fold-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func clashKind() throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: "fastqDemultiplexOutputNamesCouldClash"), "the kind of outputs that could clash")
    }

    /// A definition file whose barcodes have the ids `ids`, each with its own 8-base sequence.
    private func definition(_ ids: [String], name: String = "custom.csv") throws -> String {
        let sequences = ["TGGGCGAA", "AGTGGGCG", "GAAGTTGC", "CCTTAGGA"]
        let rows = ids.enumerated().map { "\($0.element),\(sequences[$0.offset % sequences.count])" }
        let url = folder.appendingPathComponent(name)
        try (["id,sequence"] + rows).joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    /// A record of `lungfish fastq demultiplex` that names `kit` and keeps the copy `kept` (`customBarcodeKit`).
    private func record(kit: String?, kept: String? = nil, app: String = "Lungfish 2026.11.23 (15288)") -> ProvenanceEnvelope {
        var record = ProvenanceEnvelope.fixture(
            workflowName: AffectedResults.RecordName.fastqDemultiplex, toolName: "cutadapt",
            argv: ["lungfish-cli", "fastq", "demultiplex", "/data/reads.fastq.gz"]
        )
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        var explicit: [String: ParameterValue] = [:]
        if let kit { explicit["kit"] = .string(kit) }
        if let kept { explicit["customBarcodeKit"] = .file(URL(fileURLWithPath: kept)) }
        record.options = ProvenanceOptions(explicit: explicit)
        return record
    }

    /// The rows the Inspector shows for `envelope`, through the kind the record names and its narrower kinds.
    private func shown(_ envelope: ProvenanceEnvelope) throws -> [String] {
        let kind = try XCTUnwrap(AffectedResults.kind(of: envelope), "a demultiplexing record names a kind")
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheCaseFoldRowNamesTheNarrowerKindBuildsAndFix() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.caseFoldID })
        XCTAssertEqual(row.kinds, [try clashKind()])
        XCTAssertEqual(row.firstBuild, 354, "4de448dfa, the first cutadapt demultiplexing")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 is the newest build without the fix")
        XCTAssertEqual(row.fixCommit, "22e0ba473", "F1's last fix commit")
        XCTAssertTrue(row.sentence.hasPrefix("If two samples"), "a kit that cannot be read keeps the row")
        XCTAssertTrue(row.whatToDo.contains("Demultiplex Barcodes again with this version"))
    }

    func testACustomDefinitionWithS1AndLowercaseS1ShowsTheRow() throws {
        let kept = try definition(["S1", "s1"])
        let loaded = try BarcodeKitRegistry.loadCustomKit(data: Data(contentsOf: URL(fileURLWithPath: kept)), name: "custom")
        XCTAssertEqual(loaded.barcodes.map(\.id), ["S1", "s1"], "the definition loads both barcodes")
        XCTAssertTrue(try shown(record(kit: "/gone/custom.csv", kept: kept)).contains(Self.caseFoldID), "the kept copy")
        XCTAssertTrue(try shown(record(kit: kept)).contains(Self.caseFoldID), "the file kit names")
    }

    func testACustomDefinitionWithAnIdUnassignedShowsTheRow() throws {
        XCTAssertTrue(try shown(record(kit: definition(["A1", "Unassigned"]))).contains(Self.caseFoldID))
    }

    func testIdsThatTheDiskFoldsTogetherShowTheRow() throws {
        let accents = try definition(["Caf\u{E9}", "Cafe\u{301}"], name: "accents.csv")
        XCTAssertTrue(try shown(record(kit: accents)).contains(Self.caseFoldID), "one accent in NFC and in NFD")
    }

    func testACustomDefinitionWithDistinctIdsDoesNotShowTheRow() throws {
        XCTAssertFalse(try shown(record(kit: "/gone/custom.csv", kept: definition(["A1", "A2"]))).contains(Self.caseFoldID))
        XCTAssertFalse(try shown(record(kit: definition(["S1", "S2", "unassigned-1"], name: "s.csv"))).contains(Self.caseFoldID))
    }

    func testNoBuiltInKitShowsTheRow() throws {
        for kit in BarcodeKitRegistry.builtinKits() {
            XCTAssertFalse(try shown(record(kit: kit.id)).contains(Self.caseFoldID), kit.id)
        }
    }

    func testADefinitionThatCannotBeReadShowsTheRow() throws {
        XCTAssertTrue(try shown(record(kit: folder.appendingPathComponent("missing.csv").path)).contains(Self.caseFoldID))
        XCTAssertTrue(try shown(record(kit: nil)).contains(Self.caseFoldID), "a record that names no kit")
    }

    func testOnlyTheNarrowerKindHoldsTheRowUpToPreview20261123() throws {
        let clash = try clashKind()
        func holds(_ build: Int, _ kind: AffectedResultKind) -> Bool {
            AffectedResults.rows(forBuilds: build...build, kind: kind).contains { $0.backlogID == Self.caseFoldID }
        }
        XCTAssertTrue(holds(4192, clash), "2026.8.1, the oldest release a row names")
        XCTAssertTrue(holds(15288, clash), "Preview 2026.11.23")
        XCTAssertFalse(holds(15289, clash), "the first build after Preview 2026.11.23")
        XCTAssertFalse(holds(353, clash), "a build before 4de448dfa")
        for kind in AffectedResultKind.allCases where kind != clash {
            XCTAssertFalse(holds(15288, kind), "\(kind)")
        }
        let clashing = try definition(["S1", "s1"])
        XCTAssertTrue(try shown(record(kit: clashing, app: "Lungfish 2026.11.21 (15190)")).contains(Self.caseFoldID))
        XCTAssertFalse(try shown(record(kit: clashing, app: "Lungfish 2026.11.23 (dev)")).contains(Self.caseFoldID), "dev")
    }
}
