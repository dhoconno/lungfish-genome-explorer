// AffectedResultsMovedDemuxKitTests.swift - A demultiplexing result moved since its run names the kind its kept definition gives
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X1-12 (AFFECTED-DEMUX-KIT-BY-ABSOLUTE-PATH, md:24). Since a2dcd689f a run keeps the definition it read in
// its result folder, beside its record, and the record names that copy by an absolute path in `kit` and `customBarcodeKit`
// (`FastqCommand.swift`, `keptKitURL`). In a project moved since the run that path is gone, so each kind that reads the
// definition must read the copy beside the record, as the Inspector's lookup does with `kind(of:recordFolder:)`, or the
// result shows the plain kind and its S1 rows (misassigned or lost reads) do not show. Each test reads the kind with the
// definition in place, moves the run folder and reads it again. The kinds are read by their raw values.
//
// Lane AFN (AFFECTED-NARROWER-DEMUX-KIND-BY-ABSOLUTE-PATH, review X1-12 R1 and backlog 4). The narrower kinds a record names
// beside its kind, and the Read Names test, read the definition too, so a moved result must read the same rows as in place.
// A project copied to another path where the old one is gone, as on another Mac, is the move these tests make.

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

final class AffectedResultsMovedDemuxKitTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("affected-moved-demux-kit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// The folder the run wrote, as it was named when the run ended. Nothing sits there after the move.
    private var ranIn: URL { root.appendingPathComponent("project-before-the-move/demux-run", isDirectory: true) }

    /// The run folder after the project moved, which holds the record and the kept copy.
    private var movedTo: URL { root.appendingPathComponent("moved/demux-run", isDirectory: true) }

    private func kind(_ raw: String) throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: raw), raw)
    }

    /// A record of a Cutadapt run of `lungfish fastq demultiplex` in `ranIn` that kept its definition there as `plate.csv`,
    /// with `kit` and `customBarcodeKit` naming that copy and `output` naming `ranIn`, as `FastqCommand.swift` records them.
    /// `gzip` gives it the Cutadapt step whose `-o` names `{name}.fastq.gz`, as every build up to Preview 2026.11.12 wrote.
    private func record(_ options: [String: ParameterValue], gzip: Bool = false, kitPath: String? = nil) -> ProvenanceEnvelope {
        let kept = kitPath ?? ranIn.appendingPathComponent("plate.csv").path
        let demux = root.appendingPathComponent(".tmp/lungfish-demux-1/demux-output", isDirectory: true)
        var record = ProvenanceEnvelope.fixture(
            workflowName: AffectedResults.RecordName.fastqDemultiplex, toolName: "cutadapt",
            argv: gzip ? ["-e", "0.15", "-o", demux.appendingPathComponent("{name}.fastq.gz").path, "reads.fastq"]
                : ["-e", "0.15", "-o", demux.appendingPathComponent("{name}.fastq").path, "reads.fastq"]
        )
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.12 (13764)")
        var explicit: [String: ParameterValue] = [
            "kit": .string(kept), "resolvedKit": .string("custom-plate"), "customBarcodeKit": .file(URL(fileURLWithPath: kept)),
            "output": .file(ranIn), "engine": .string("cutadapt"), "errorRate": .number(0.15), "overlap": .integer(3),
            "maxDistanceFrom5Prime": .integer(0), "maxDistanceFrom3Prime": .integer(0),
            "chanceFloor": .dictionary(["null": .string("random-bases"), "kitTail": .number(0.01)]),
        ]
        explicit.merge(options) { _, given in given }
        record.options = ProvenanceOptions(explicit: explicit)
        return record
    }

    /// Writes `lines` as the kept copy `plate.csv` in `ranIn`, reads the kind of `envelope` there, moves the run folder to
    /// `movedTo` and reads the kind again, as the Inspector reads it with the folder that holds the record now.
    private func kinds(
        of envelope: ProvenanceEnvelope, definition lines: [String]
    ) throws -> (inPlace: AffectedResultKind?, moved: AffectedResultKind?) {
        try FileManager.default.createDirectory(at: ranIn, withIntermediateDirectories: true)
        try lines.joined(separator: "\n").appending("\n")
            .write(to: ranIn.appendingPathComponent("plate.csv"), atomically: true, encoding: .utf8)
        let inPlace = AffectedResults.kind(of: envelope, recordFolder: ranIn)
        try FileManager.default.createDirectory(at: movedTo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: ranIn, to: movedTo)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ranIn.appendingPathComponent("plate.csv").path), "the path is gone")
        return (inPlace, AffectedResults.kind(of: envelope, recordFolder: movedTo))
    }

    private let dualHeader = "id,i7_sequence,i5_sequence"
    private let customDualRows = ["D01,TGGGCGAA,AGGAGTTA", "D02,GAAGTTGCCG,GGATCTTCCC"]

    func testADualDefinitionWhoseRowsCouldSwapKeepsItsKindAfterAMove() throws {
        // X and Y have one first barcode and secondary sequences that are exact reverse complements (DEMUX-DUAL-FORM).
        let rows = ["X,TGGGCGAA,AGGAGTTA", "Y,TGGGCGAA,TAACTCCT", "D02,GAAGTTGCCG,GGATCTTCCC"]
        let found = try kinds(of: record(["location": .string("bothends")]), definition: [dualHeader] + rows)
        XCTAssertEqual(found.inPlace, try kind("fastqDemultiplexDualFormSwap"), "the definition in place")
        XCTAssertEqual(found.moved, found.inPlace, "the kept copy beside the moved record")
    }

    func testADualDefinitionSearchedAnywhereKeepsItsKindAfterAMove() throws {
        let envelope = record(["location": .string("bothends")])
        let found = try kinds(of: envelope, definition: [dualHeader] + customDualRows)
        XCTAssertEqual(found.inPlace, try kind("fastqDemultiplexDualSearchedAnywhere"), "the definition in place")
        XCTAssertEqual(found.moved, found.inPlace, "the kept copy beside the moved record")
        let moved = try XCTUnwrap(found.moved)
        let shown = AffectedResults.rows(for: envelope, kind: moved, recordFolder: movedTo).map(\.backlogID)
        XCTAssertTrue(shown.contains("DEMUX-DUAL-UNANCHORED"), "found \(shown)")
    }

    func testADualDefinitionAtOneEndKeepsItsKindAfterAMove() throws {
        let found = try kinds(of: record(["location": .string("5prime")]), definition: [dualHeader] + customDualRows)
        XCTAssertEqual(found.inPlace, try kind("fastqDemultiplexDualOneEnd"), "the definition in place")
        XCTAssertEqual(found.moved, found.inPlace, "the kept copy beside the moved record")
    }

    func testASingleIndexDefinitionAtAnOffsetKeepsItsKindAfterAMove() throws {
        let options: [String: ParameterValue] = ["location": .string("5prime"), "maxDistanceFrom5Prime": .integer(3)]
        let found = try kinds(of: record(options), definition: ["id,sequence", "A01,TGGGCGAA", "A02,AGTGGGCG", "A03,GAAGTTGC"])
        XCTAssertEqual(found.inPlace, try kind("fastqDemultiplexSingleOffset"), "the definition in place")
        XCTAssertEqual(found.moved, found.inPlace, "the kept copy beside the moved record")
    }

    func testADefinitionOnABuiltInDualKitAtAnOffsetKeepsItsKindAfterAMove() throws {
        let lines = ["# kit: truseq-ht-dual", "id,sequence,secondary_sequence", "D702-D508,TCCGGAGA,GTACTGAC",
                     "D706-D508,GAATTCGT,GTACTGAC"]
        let options: [String: ParameterValue] = ["location": .string("bothends"), "maxDistanceFrom5Prime": .integer(3)]
        let found = try kinds(of: record(options), definition: lines)
        XCTAssertEqual(found.inPlace, try kind("fastqDemultiplexBuiltInDualOffset"), "the `# kit:` line in place")
        XCTAssertEqual(found.moved, found.inPlace, "the kept copy beside the moved record")
    }

    func testADefinitionOnABuiltInDualKitWithGzipOutputsKeepsItsKindAfterAMove() throws {
        let lines = ["# kit: nextera-xt-v2", "id,sequence,secondary_sequence", "N711-S502,AAGAGGCA,CTCTCTAT",
                     "N703-S502,AGGCAGAA,CTCTCTAT"]
        let found = try kinds(of: record(["location": .string("bothends")], gzip: true), definition: lines)
        XCTAssertEqual(found.inPlace, try kind("fastqDemultiplexSharedNameGzip"), "the `# kit:` line in place")
        XCTAssertEqual(found.moved, found.inPlace, "the kept copy beside the moved record")
    }

    func testASingleIndexDefinitionThatRepeatsANameKeepsItsKindAfterAMove() throws {
        let lines = ["id,sequence", "A01,TGGGCGAA", "A01,AGTGGGCG", "A03,GAAGTTGC"]
        let found = try kinds(of: record(["location": .string("5prime")], gzip: true), definition: lines)
        XCTAssertEqual(found.inPlace, try kind("fastqDemultiplexSharedNameGzip"), "the repeated name in place")
        XCTAssertEqual(found.moved, found.inPlace, "the kept copy beside the moved record")
    }

    func testADefinitionWhoseIdsFoldTogetherKeepsTheCaseFoldRowAfterAMove() throws {
        let envelope = record(["location": .string("5prime")])
        let found = try kinds(of: envelope, definition: ["id,sequence", "S1,TGGGCGAA", "s1,AGTGGGCG"])
        XCTAssertEqual(found.moved, found.inPlace, "the kept copy beside the moved record")
        let kind = try XCTUnwrap(found.moved)
        let shown = AffectedResults.rows(for: envelope, kind: kind, recordFolder: movedTo).map(\.backlogID)
        XCTAssertTrue(shown.contains("DEMUX-SHARED-NAME-CASE-FOLD"), "found \(shown)")
    }

    func testARecordMadeBeforeTheKeptCopyKeepsThePlainKindAfterAMove() throws {
        // Before a2dcd689f the record named the person's own file outside its result folder, so a file of that name beside
        // the record is not the definition the run read.
        let envelope = record(["location": .string("bothends")], kitPath: root.appendingPathComponent("gone/plate.csv").path)
        let found = try kinds(of: envelope, definition: [dualHeader] + customDualRows)
        XCTAssertEqual(found.moved, try kind("fastqDemultiplex"), "a copy the record does not name is not read")
    }

    // MARK: - The narrower kinds and the Read Names test after a move (lane AFN)

    /// Writes `lines` as the kept copy `plate.csv` in `ranIn`, reads the rows `envelope` shows there, moves the run folder
    /// to `movedTo` and reads them again, each as the Inspector's lookup reads them with the folder that holds the record.
    private func shownRows(
        of envelope: ProvenanceEnvelope, definition lines: [String]
    ) throws -> (inPlace: [String], moved: [String]) {
        func shown(_ folder: URL) -> [String] {
            guard let kind = AffectedResults.kind(of: envelope, recordFolder: folder) else { return [] }
            return AffectedResults.rows(for: envelope, kind: kind, recordFolder: folder).map(\.backlogID)
        }
        try FileManager.default.createDirectory(at: ranIn, withIntermediateDirectories: true)
        try lines.joined(separator: "\n").appending("\n")
            .write(to: ranIn.appendingPathComponent("plate.csv"), atomically: true, encoding: .utf8)
        let inPlace = shown(ranIn)
        try FileManager.default.createDirectory(at: movedTo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: ranIn, to: movedTo)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ranIn.path), "the old path is gone")
        return (inPlace, shown(movedTo))
    }

    private let singleRows = ["id,sequence", "A01,TGGGCGAA", "A02,AGTGGGCG", "A03,GAAGTTGC"]

    func testAnIDTUDDefinitionHoldingATablePairKeepsTheIDTRowAfterAMove() throws {
        // Two pairs of the built-in IDT UD table, as the Demux tab's plan wrote them in 2026.11.3 to 2026.11.7 (AFF3 tests).
        let lines = ["# kit: idt-ud-indexes", "id,sequence,secondary_sequence,sample_name", "S1,GAACATAC,AACTGTAG,S1",
                     "S9,GCTACTCT,AACTGTAG,S9"]
        var envelope = record(["location": .string("bothends")])
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.7 (12972)")
        let shown = try shownRows(of: envelope, definition: lines)
        XCTAssertTrue(shown.inPlace.contains("AFFECTED-IDT-UD-PLANS-12803-12972"), "in place: \(shown.inPlace)")
        XCTAssertTrue(shown.moved.contains("AFFECTED-IDT-UD-PLANS-12803-12972"), "after the move: \(shown.moved)")
        XCTAssertEqual(shown.moved, shown.inPlace, "the rows of the run in place")
    }

    func testADefinitionWithNoClashingIdsLeavesOutTheCaseFoldRowAfterAMove() throws {
        let shown = try shownRows(of: record(["location": .string("5prime")]), definition: singleRows)
        XCTAssertFalse(shown.inPlace.contains("DEMUX-SHARED-NAME-CASE-FOLD"), "in place: \(shown.inPlace)")
        XCTAssertFalse(shown.moved.contains("DEMUX-SHARED-NAME-CASE-FOLD"), "after the move: \(shown.moved)")
        XCTAssertEqual(shown.moved, shown.inPlace, "the rows of the run in place")
    }

    func testAnExactBareKitWithoutFLD0018LeavesOutTheFluidigmTagRowAfterAMove() throws {
        let envelope = record(["engine": .string("exact-bare"), "chanceCheck": .string("none")])
        let shown = try shownRows(of: envelope, definition: singleRows)
        XCTAssertFalse(shown.inPlace.contains("EXACT-BARE-FLUIDIGM-TAGS"), "in place: \(shown.inPlace)")
        XCTAssertFalse(shown.moved.contains("EXACT-BARE-FLUIDIGM-TAGS"), "after the move: \(shown.moved)")
        XCTAssertEqual(shown.moved, shown.inPlace, "the rows of the run in place")
    }

    func testACheckedRunOfADefinitionWithNoIUPACLetterLeavesOutTheCheckRowAfterAMove() throws {
        var envelope = record([
            "location": .string("5prime"), "ambiguousReads": .integer(0), "ambiguousReadsEnds": .string("fivePrime"),
        ])
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.13 (13924)")
        let shown = try shownRows(of: envelope, definition: singleRows)
        XCTAssertFalse(shown.inPlace.contains("DEMUX-CHECK-PLACED-READS"), "in place: \(shown.inPlace)")
        XCTAssertFalse(shown.moved.contains("DEMUX-CHECK-PLACED-READS"), "after the move: \(shown.moved)")
        XCTAssertEqual(shown.moved, shown.inPlace, "the rows of the run in place")
    }

    func testAnExactBareRunWhoseReadNamesHoldNoBarcodeLeavesOutTheReadNamesRowAfterAMove() throws {
        // The input sits outside the moved folder, so its read names still read; only the definition's path is gone.
        // `optIn` is the flag as the person gave it, which never overrules names that can be read.
        let reads = root.appendingPathComponent("reads.fastq")
        try "@r1\nACGTACGTACGTACGTACGT\n+\nIIIIIIIIIIIIIIIIIIII\n@r2\nTTGCAACGTATTGCAACGTA\n+\nIIIIIIIIIIIIIIIIIIII\n"
            .write(to: reads, atomically: true, encoding: .utf8)
        var envelope = record([
            "engine": .string("exact-bare"), "chanceCheck": .string("none"), "input": .file(reads), "optIn": .boolean(true),
        ])
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.11 (13672)")
        let shown = try shownRows(of: envelope, definition: singleRows)
        XCTAssertFalse(shown.inPlace.contains("DEMUX-EXACT-BARE-NO-FLOOR"), "in place: \(shown.inPlace)")
        XCTAssertFalse(shown.moved.contains("DEMUX-EXACT-BARE-NO-FLOOR"), "after the move: \(shown.moved)")
        XCTAssertEqual(shown.moved, shown.inPlace, "the rows of the run in place")
    }

    func testAnExactBareRunWhoseReadNamesCarryTheKitsBarcodesKeepsTheReadNamesRowAfterAMove() throws {
        // A record of 2135 to 13672 carries no `optIn` (it came with eba5464b1, build 13751), so a definition that cannot be
        // read lost DEMUX-EXACT-BARE-NO-FLOOR. The input sits outside the moved folder; only the definition's path is gone.
        let reads = root.appendingPathComponent("indexed.fastq")
        let names = (0..<2_000).map { "r\($0) 1:N:0:\($0.isMultiple(of: 2) ? "TGGGCGAA" : "AGTGGGCG")" }
        try DemuxFloorFixtures.write(names: names, seed: 17, to: reads)
        var envelope = record(["engine": .string("exact-bare"), "chanceCheck": .string("none"), "input": .file(reads)])
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.11 (13672)")
        let shown = try shownRows(of: envelope, definition: singleRows)
        XCTAssertTrue(shown.inPlace.contains("DEMUX-EXACT-BARE-NO-FLOOR"), "in place: \(shown.inPlace)")
        XCTAssertTrue(shown.moved.contains("DEMUX-EXACT-BARE-NO-FLOOR"), "after the move: \(shown.moved)")
        XCTAssertEqual(shown.moved, shown.inPlace, "the rows of the run in place")
    }
}
