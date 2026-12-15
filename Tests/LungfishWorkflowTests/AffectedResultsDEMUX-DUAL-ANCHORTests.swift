// AffectedResultsDEMUX-DUAL-ANCHORTests.swift - The affected row of a custom dual-index file searched anywhere in the read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane DEMUX-DUAL-ANCHOR, backlog DEMUX-DUAL-UNANCHORED (ruling BIO-DUAL-ANCHOR items 7 and 12, Q4). Every published build up
// to Preview 2026.11.12 (13764) searched the two barcodes of a custom dual-index definition at Both Ends with no sample sheet
// anywhere in each read, 2026.11.12 only in a run kept with Keep Unchecked Samples (DEMUX-DUAL-KEPT-NO-WARNING, BIO-a), so its
// samples could hold reads placed there by chance. `kind(of:)` reads the definition the run kept in its result folder, then
// the file the record names.

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

final class AffectedResultsDEMUXDUALANCHORTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("affected-dual-anchor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func ids(_ build: Int, _ kind: AffectedResultKind) -> [String] {
        AffectedResults.rows(forBuilds: build...build, kind: kind).map(\.backlogID)
    }

    func testTheDualUnanchoredRowHoldsEveryBuildUpToTheFix() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "DEMUX-DUAL-UNANCHORED" })
        let dual = AffectedResultKind.fastqDemultiplexDualSearchedAnywhere
        // A record of a definition whose two rows could swap names the narrower kind of DEMUX-DUAL-FORM, which keeps this
        // row's sentence (manager ruling on BIO-DUAL-FORM item 5), read by its raw value so the pin builds at the base.
        let swap = try XCTUnwrap(AffectedResultKind(rawValue: "fastqDemultiplexDualFormSwap"))
        XCTAssertEqual(row.kinds, [dual, swap])
        XCTAssertNil(row.firstBuild, "the writer came in e34628cf4, older than any build a row names")
        // DEMUX-DUAL-KEPT-NO-WARNING (BIO-a): Preview 2026.11.12 held the refusal 413bdd7a1, but a run kept with Keep
        // Unchecked Samples still searched anywhere. The anchored lines, 50f30d4e3, are first in v2026.11.13.
        XCTAssertEqual(row.lastBuild, 13764, "Preview 2026.11.12 still searched a kept run anywhere")
        XCTAssertEqual(row.fixCommit, "50f30d4e3", "the anchored lines, the first commit that searches only the read ends")
        XCTAssertEqual(row.sentence, "This run looked for each pair of barcodes in a Custom Definition of dual indexes anywhere in each "
                       + "read, so its sample files may hold reads that matched by chance.")
        XCTAssertEqual(row.whatToDo, "Check each sample against your sample sheet, then run Demultiplex Barcodes again with this version, "
                       + "which looks for each pair only at the two read ends, and if your barcodes sit some bases in from the "
                       + "ends, set 5' Distance and 3' Distance to that many bases (on the command line, --max-distance-5prime "
                       + "and --max-distance-3prime).")
        // FASTQ-MOVED-ROOT-OTHER-SAMPLE (lane L8, F4) holds every kind of a demultiplexing record from build 409 to 18532,
        // so a record of those builds shows it last, after the rows of its kind.
        let moved = "FASTQ-MOVED-ROOT-OTHER-SAMPLE"
        XCTAssertEqual(ids(4192, dual), ["DEMUX-GROUPED-DROPS-INPUTS", "DEMUX-DUAL-UNANCHORED", moved], "2026.8.1")
        XCTAssertEqual(ids(12972, dual), ["DEMUX-GROUPED-DROPS-INPUTS", "DEMUX-DUAL-UNANCHORED", moved], "Stable 2026.11.7")
        XCTAssertEqual(ids(13672, dual), ["DEMUX-DUAL-UNANCHORED", moved], "Preview 2026.11.11")
        XCTAssertEqual(ids(13764, dual), ["DEMUX-DUAL-UNANCHORED", moved], "Preview 2026.11.12")
        XCTAssertEqual(ids(13765, dual), [moved])
        XCTAssertEqual(ids(13764, swap), ["DEMUX-DUAL-UNANCHORED", "DEMUX-DUAL-FORM", moved], "Preview 2026.11.12")
        for kind in AffectedResultKind.allCases where !row.kinds.contains(kind) {
            XCTAssertFalse(ids(13764, kind).contains(row.backlogID), "\(kind)")
        }
    }

    /// A 13764 record of a custom dual-index run at Both Ends with no sheet, kept with Keep Unchecked Samples, whose floor
    /// says `saturated-kit`, shows the row, and the same record of Preview 2026.11.13 (13924) shows none
    /// (DEMUX-DUAL-KEPT-NO-WARNING, BIO-a).
    func testAKeptRunOfPreview20261112ShowsTheRowAndPreview20261113ShowsNone() throws {
        let dual = AffectedResultKind.fastqDemultiplexDualSearchedAnywhere
        let path = try definition(dualRows, name: "dual.csv")
        let kept = try writtenRecord(kit: path.path, kept: path, null: "saturated-kit", appVersion: "Lungfish 2026.11.12 (13764)")
        XCTAssertEqual(AffectedResults.kind(of: kept), dual)
        XCTAssertTrue(AffectedResults.rows(for: kept, kind: dual).map(\.backlogID).contains("DEMUX-DUAL-UNANCHORED"),
                      "a 13764 record of a kept run")
        let anchored = try writtenRecord(kit: path.path, kept: path, null: "saturated-kit", appVersion: "Lungfish 2026.11.13 (13924)")
        XCTAssertFalse(AffectedResults.rows(for: anchored, kind: dual).map(\.backlogID).contains("DEMUX-DUAL-UNANCHORED"),
                       "a 13924 record")
    }

    // MARK: - The kind a demultiplexing record names (test vi)

    /// A definition file of `rows` under `name`, with a `# kit:` line when `sourceKit` is given.
    private func definition(_ rows: [String], name: String, sourceKit: String? = nil) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let header = (sourceKit.map { ["# kit: \($0)"] } ?? []) + ["id,i7_sequence,i5_sequence"]
        try (header + rows).joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private let dualRows = ["D01,TGGGCGAA,AGGAGTTA", "D02,GAAGTTGCCG,GGATCTTCCC"]

    /// A record of a Cutadapt run of `lungfish fastq demultiplex` with the options `FastqCommand.swift` records for that
    /// engine, written by `ProvenanceWriter` and read back from the file. `kept` is the copy of the definition the run keeps
    /// in its result folder (`customBarcodeKit`), and `kit` the path the person named.
    private func writtenRecord(
        kit: String, kept: URL?, engine: String? = "cutadapt", location: String = "bothends",
        resolvedLocation: String? = "bothEnds", null: String? = "random-bases", errorRate: Double = 0.15,
        appVersion: String = "Lungfish 2026.11.11 (13672)"
    ) throws -> ProvenanceEnvelope {
        var explicit: [String: ParameterValue] = [
            "kit": .string(kit), "resolvedKit": .string("custom-dual"), "customBarcodeKit": kept.map(ParameterValue.file) ?? .null,
            "location": .string(location), "maxDistanceFrom5Prime": .integer(0), "maxDistanceFrom3Prime": .integer(0),
            "errorRate": .number(errorRate), "overlap": .integer(3),
        ]
        if let resolvedLocation { explicit["resolvedLocation"] = .string(resolvedLocation) }
        if let engine {
            explicit["engine"] = .string(engine)
            explicit["indexSource"] = .string(engine == "header-index" ? "read-names" : "read-sequences")
        }
        if let null { explicit["chanceFloor"] = .dictionary(["null": .string(null), "kitTail": .number(0.01)]) }
        let output = folder.appendingPathComponent("demultiplex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let manifest = output.appendingPathComponent("manifest.json")
        try Data("{}\n".utf8).write(to: manifest)
        let now = Date()
        let built = try ProvenanceRunBuilder(
            workflowName: AffectedResults.RecordName.fastqDemultiplex, workflowVersion: "2026.11.11",
            toolName: "cutadapt", toolVersion: "5.2"
        )
        .argv(["lungfish-cli", "fastq", "demultiplex", "reads.fastq", "--kit", kit] + (engine.map { ["--engine", $0] } ?? []))
        .runtime(ProvenanceRuntimeIdentity(appVersion: appVersion))
        .options(
            explicit: explicit,
            defaults: ["engine": .null, "location": .string("bothends"), "errorRate": .number(0.15), "overlap": .integer(3)],
            resolved: [:]
        )
        .output(manifest, role: .output)
        .complete(exitStatus: 0, status: .completed, startedAt: now, endedAt: now)
        let sidecar = try ProvenanceWriter().write(built, to: output)
        return try ProvenanceEnvelopeReader.decode(Data(contentsOf: sidecar))
    }

    /// A Cutadapt record of a custom dual-index definition with no `# kit:` line at Both Ends names the kind at any error
    /// rate, with the floor of random bases or with no floor, and with no engine field, from before `--engine`. The kept copy
    /// is read first, so a definition moved or replaced since the run still names it (BIO-DUAL-ANCHOR item 7, test vi).
    func testACutadaptRecordOfACustomDualDefinitionAtBothEndsNamesTheKind() throws {
        let dual = AffectedResultKind.fastqDemultiplexDualSearchedAnywhere
        let path = try definition(dualRows, name: "dual.csv")
        let kept = try definition(dualRows, name: "kept-dual.csv")
        for errorRate in [0, 0.15] {
            let record = try writtenRecord(kit: path.path, kept: kept, errorRate: errorRate)
            XCTAssertEqual(record.workflowName, AffectedResults.RecordName.fastqDemultiplex)
            XCTAssertEqual(AffectedResults.kind(of: record), dual, "error \(errorRate)")
        }
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: path.path, kept: kept, engine: nil)), dual,
                       "a record before --engine, when Cutadapt was the one engine")
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: path.path, kept: kept, null: nil)), dual,
                       "a record before the floor")
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: path.path, kept: kept, null: "saturated-kit")), dual,
                       "a kept run of an unpublished build names the narrower kind, which kind(of:) asks before the saturated kit")
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: path.path, kept: kept, resolvedLocation: nil)), dual,
                       "a record with no resolved location, at the default location")
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: path.path, kept: kept, location: "both")), dual)
        let moved = folder.appendingPathComponent("moved.csv").path
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: moved, kept: kept)), dual, "a definition moved since")
        let replaced = folder.appendingPathComponent("replaced.csv")
        try "id,sequence\nS1,ATTACTCG\n".write(to: replaced, atomically: true, encoding: .utf8)
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: replaced.path, kept: kept)), dual,
                       "a definition replaced by a single-index file since")
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: path.path, kept: nil)), dual,
                       "a record with no kept copy reads the file it names")
    }

    /// A record that is not such a run names another kind: a definition whose `# kit:` line names a built-in dual kit of a
    /// known platform, 5' End, another engine, a floor that measured its null, a single-index definition, a built-in kit and
    /// a definition that cannot be read (BIO-DUAL-ANCHOR item 7, test vi).
    func testOtherDemultiplexRecordsDoNotNameTheKind() throws {
        let path = try definition(dualRows, name: "dual.csv")
        let truseq = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "truseq-ht-dual"))
        XCTAssertNotEqual(truseq.platform, .unknown)
        let builtOn = try definition(truseq.barcodes.prefix(2).map { "\($0.id),\($0.i7Sequence),\($0.i5Sequence ?? "")" },
                                     name: "truseq-plate.csv", sourceKit: truseq.id)
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: builtOn.path, kept: builtOn)), .fastqDemultiplex,
                       "a definition built on a built-in dual kit")
        // A custom dual definition at one read end names the kind of DEMUX-DUAL-BARE-REVERSE (BIO-BARE-REVERSE item 6).
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(
            kit: path.path, kept: path, location: "5prime", resolvedLocation: "fivePrime"
        )), .fastqDemultiplexDualOneEnd, "5' End")
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: path.path, kept: path, resolvedLocation: "threePrime")),
                       .fastqDemultiplexDualOneEnd, "the resolved location decides")
        for engine in ["header-index", "exact-bare"] {
            XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: path.path, kept: path, engine: engine)),
                           .fastqDemultiplex, engine)
        }
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: path.path, kept: path, null: "start-composition")),
                       .fastqDemultiplex, "the floor measured a null")
        let single = folder.appendingPathComponent("single.csv")
        try "id,sequence\nS1,ATTACTCG\nS2,TCCGGAGA\n".write(to: single, atomically: true, encoding: .utf8)
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: single.path, kept: single)), .fastqDemultiplex,
                       "a single-index definition")
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: truseq.id, kept: nil)), .fastqDemultiplex,
                       "a built-in dual kit")
        let gone = folder.appendingPathComponent("gone.csv").path
        XCTAssertEqual(AffectedResults.kind(of: try writtenRecord(kit: gone, kept: nil)), .fastqDemultiplex,
                       "a definition that cannot be read")
    }
}
