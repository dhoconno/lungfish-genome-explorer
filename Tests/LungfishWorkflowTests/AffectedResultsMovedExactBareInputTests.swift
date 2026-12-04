// AffectedResultsMovedExactBareInputTests.swift - A moved Exact Bare result reads its input beside the record for the Read Names row
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane RNM (AFFECTED-EXACT-BARE-NAMES-INPUT-BY-ABSOLUTE-PATH, ruling RNM-readnames-moved). The Read Names test
// of DEMUX-EXACT-BARE-NO-FLOOR counts the kit's barcodes in the first read names of the run's `input`. No record of builds
// 2135 to 13672 carries `optIn`, so when that input cannot be read the row is lost. `lungfish fastq demultiplex` writes its
// record into the recorded `output` folder. Inside a `.lungfish` project the writer keeps project-relative paths, which the
// reader resolves where the project sits now (`PortablePath.resolveJSON(_:forFileAt:)`). A run folder made outside any
// project, as `lungfish fastq demultiplex -o` makes one, keeps absolute paths, so once it moves the input is found from the
// folder that holds the record. Each record is written by `ProvenanceWriter` into its run folder at build 13672 with no
// `optIn`, and read back as the Inspector reads it (`ProvenanceEnvelopeReader.read(fromSidecar:)`, then
// `kind(of:recordFolder:)` and `rows(for:kind:recordFolder:)` with the folder that holds the record).

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class AffectedResultsMovedExactBareInputTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "affected-moved-exactbare-input")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
    }

    private static let rowID = "DEMUX-EXACT-BARE-NO-FLOOR"

    /// Where the run's folder sits: in a `.lungfish` project moved and renamed, in a plain folder (a CLI work folder) moved
    /// and renamed, or in a plain folder moved into a `.lungfish` project, where the Inspector can show it.
    private enum Place: CaseIterable { case project, plainFolder, plainFolderMovedIntoAProject }

    private func before(_ place: Place) -> URL {
        root.appendingPathComponent(place == .project ? "Lab/Old Project.lungfish" : "Lab/Old Work", isDirectory: true)
    }

    private func after(_ place: Place) -> URL {
        switch place {
        case .project: return root.appendingPathComponent("Elsewhere/Renamed Project.lungfish", isDirectory: true)
        case .plainFolder: return root.appendingPathComponent("Elsewhere/Renamed Work", isDirectory: true)
        case .plainFolderMovedIntoAProject:
            return root.appendingPathComponent("Elsewhere/Renamed Project.lungfish/Renamed Work", isDirectory: true)
        }
    }

    /// Where a run of `layout` writes its folder: `Analyses/<run>` as the app writes it, or the older `<bundle>/demux`
    /// inside the input bundle.
    private enum Layout: CaseIterable { case analyses, insideTheBundle }

    private func bundle(in folder: URL) -> URL {
        folder.appendingPathComponent("pool.\(FASTQBundle.directoryExtension)", isDirectory: true)
    }

    private func runFolder(_ layout: Layout, in folder: URL) -> URL {
        switch layout {
        case .analyses: return folder.appendingPathComponent("Analyses/demultiplex-run", isDirectory: true)
        case .insideTheBundle: return bundle(in: folder).appendingPathComponent("demux", isDirectory: true)
        }
    }

    /// Writes the input bundle `pool.lungfishfastq` in `folder`, whose primary FASTQ holds 2,000 reads named `r<i>` with
    /// the comment `comment(i)`, or none when it gives nil. Then writes the record of an Exact Bare run of the built-in kit
    /// TruSeq Single Index Set A on that bundle into the run folder of `layout`, naming `input` and `output` as
    /// `FastqCommand.swift` does, and returns the sidecar.
    private func ran(_ layout: Layout, in folder: URL, comment: (Int) -> String?) throws -> URL {
        let input = bundle(in: folder)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        let names = (0..<2_000).map { index in comment(index).map { "r\(index) \($0)" } ?? "r\(index)" }
        try DemuxFloorFixtures.write(names: names, seed: 17, to: input.appendingPathComponent("pool.fastq"))
        let output = runFolder(layout, in: folder)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let manifest = output.appendingPathComponent("manifest.json")
        try Data("{}\n".utf8).write(to: manifest)
        let explicit: [String: ParameterValue] = [
            "input": .file(input), "kit": .string("truseq-single-a"), "resolvedKit": .string("truseq-single-a"),
            "customBarcodeKit": .null, "output": .file(output), "engine": .string("exact-bare"),
            "indexSource": .string("read-sequences"), "searchMode": .string("whole-read"), "chanceCheck": .string("none"),
        ]
        let now = Date()
        let built = try ProvenanceRunBuilder(
            workflowName: AffectedResults.RecordName.fastqDemultiplex, workflowVersion: "2026.11.11",
            toolName: "lungfish", toolVersion: "5.0"
        )
        .argv(["lungfish-cli", "fastq", "demultiplex", input.path, "--kit", "truseq-single-a", "--engine", "exact-bare"])
        .runtime(ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.11 (13672)"))
        .options(explicit: explicit, defaults: ["engine": .null], resolved: [:])
        .output(manifest, role: .output)
        .complete(exitStatus: 0, status: .completed, startedAt: now, endedAt: now)
        return try ProvenanceWriter().write(built, to: output)
    }

    /// The rows the record at `sidecar` shows, read as the Inspector reads it, with the folder that holds it.
    private func shownRows(_ sidecar: URL) throws -> [String] {
        let envelope = try XCTUnwrap(try ProvenanceEnvelopeReader.read(fromSidecar: sidecar), sidecar.path).envelope
        XCTAssertNil(envelope.options.explicit["optIn"], "a record of build 13672 carries no optIn")
        let folder = sidecar.deletingLastPathComponent()
        guard let kind = AffectedResults.kind(of: envelope, recordFolder: folder) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind, recordFolder: folder).map(\.backlogID)
    }

    /// Runs in `place`, reads the rows in place, moves the folder so the old path is gone, reads them again and clears up.
    private func rowsInPlaceAndMoved(
        _ place: Place, _ layout: Layout, comment: (Int) -> String?
    ) throws -> (inPlace: [String], moved: [String]) {
        let sidecar = try ran(layout, in: before(place), comment: comment)
        let inPlace = try shownRows(sidecar)
        try FileManager.default.createDirectory(at: after(place).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: before(place), to: after(place))
        XCTAssertFalse(FileManager.default.fileExists(atPath: before(place).path), "the old path is gone")
        let moved = try shownRows(runFolder(layout, in: after(place)).appendingPathComponent(sidecar.lastPathComponent))
        try FileManager.default.removeItem(at: root.appendingPathComponent("Elsewhere", isDirectory: true))
        return (inPlace, moved)
    }

    private static let twoBarcodes = ["ATTACTCG", "TCCGGAGA"]  // D701 and D702 of TruSeq Single Index Set A

    func testAMovedRenamedProjectKeepsTheReadNamesRowThroughTheReader() throws {
        // PROBE (lane RNM): green at the base. The reader resolves the project's paths where it sits now.
        for layout in Layout.allCases {
            let shown = try rowsInPlaceAndMoved(.project, layout) { "1:N:0:\(Self.twoBarcodes[$0 % 2])" }
            XCTAssertTrue(shown.inPlace.contains(Self.rowID), "\(layout) in place: \(shown.inPlace)")
            XCTAssertTrue(shown.moved.contains(Self.rowID), "\(layout) after the move: \(shown.moved)")
            XCTAssertEqual(shown.moved, shown.inPlace, "\(layout): the rows of the run in place")
        }
    }

    func testAMovedRunFolderMadeOutsideAProjectKeepsTheReadNamesRow() throws {
        for place in [Place.plainFolder, .plainFolderMovedIntoAProject] {
            for layout in Layout.allCases {
                let shown = try rowsInPlaceAndMoved(place, layout) { "1:N:0:\(Self.twoBarcodes[$0 % 2])" }
                XCTAssertTrue(shown.inPlace.contains(Self.rowID), "\(place) \(layout) in place: \(shown.inPlace)")
                XCTAssertTrue(shown.moved.contains(Self.rowID), "\(place) \(layout) after the move: \(shown.moved)")
                XCTAssertEqual(shown.moved, shown.inPlace, "\(place) \(layout): the rows of the run in place")
            }
        }
    }

    func testAMovedRunWhoseInputNamesCarryNoBarcodeLeavesOutTheReadNamesRow() throws {
        for place in Place.allCases {
            let shown = try rowsInPlaceAndMoved(place, .analyses) { _ in nil }
            XCTAssertFalse(shown.inPlace.contains(Self.rowID), "\(place) in place: \(shown.inPlace)")
            XCTAssertFalse(shown.moved.contains(Self.rowID), "\(place) after the move: \(shown.moved)")
        }
    }

    func testAnInputDeletedAfterTheRunLeavesOutTheReadNamesRow() throws {
        // A Known limit (S3, AFFECTED-EXACT-BARE-NAMES-INPUT-GONE): with no names to count and no `optIn`, the row is lost.
        // A later fix that shows it changes this pin on purpose.
        for place in [Place.project, .plainFolder] {
            let sidecar = try ran(.analyses, in: before(place)) { "1:N:0:\(Self.twoBarcodes[$0 % 2])" }
            try FileManager.default.removeItem(at: bundle(in: before(place)))
            let shown = try shownRows(sidecar)
            XCTAssertFalse(shown.contains(Self.rowID), "\(place): the input is gone: \(shown)")
        }
    }
}
