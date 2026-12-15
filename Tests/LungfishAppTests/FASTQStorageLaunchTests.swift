// FASTQStorageLaunchTests.swift - The sidebar launches of Save Independent Copy and Materialize in Place (bundle panel L9)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Both commands begin their Operations row in `SidebarViewController.beginStorageOperation`, the one begin site of
// SidebarViewController+IndependentCopy.swift. Neither has a `lungfish-cli` command of its own
// (docs/contracts/CLI-EQUIVALENCE.md). A copy is a copy, and an in-place materialization writes the bytes
// `fastq materialize` already writes. These tests drive the real launches through the shared Operations center, check
// the row each one records and what it leaves on disk, stop a launch through its row's Cancel, and read the real
// context menu of a real sidebar. The virtual barcode keeps a lungfish-trim-v2 table, so its reads are rebuilt in
// pure Swift and no tool runs.

import CryptoKit
import Foundation
import os
import XCTest
import LungfishIO
import LungfishKit
import LungfishOperations
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishCLI
@testable import LungfishWorkflow

@MainActor
final class FASTQStorageLaunchTests: XCTestCase {
    private struct Fixture {
        let folder: URL
        let project: URL
        let outside: URL
        let barcode: URL
    }

    private static let copyTitle = "Save Independent Copy\u{2026}"
    private static let inPlaceTitle = "Materialize in Place"

    // MARK: - Fixture

    private static func fastq(_ reads: [(String, String)]) -> String {
        reads.map { "@\($0.0)\n\($0.1)\n+\n\(String(repeating: "I", count: $0.1.count))\n" }.joined()
    }

    private static func writeManifest(
        _ payload: FASTQDerivativePayload, name: String, in bundle: URL, root: String = "."
    ) throws {
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "cutadapt")
        try FASTQBundle.saveDerivedManifest(FASTQDerivedBundleManifest(
            name: name, parentBundleRelativePath: root, rootBundleRelativePath: root, rootFASTQFilename: "reads.fastq",
            payload: payload, lineage: [operation], operation: operation, cachedStatistics: .empty, pairingMode: .singleEnd
        ), in: bundle)
    }

    /// A project with a run and one virtual barcode of it that records the run's digest, and a folder outside the project.
    private static func makeFixture() throws -> Fixture {
        let folder = try TestTempDirectory.make(prefix: "storage-launch")
        let project = folder.appendingPathComponent("Project.lungfish", isDirectory: true)
        let outside = folder.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let reads = [("r1", "AAAACCCCGG"), ("r2", "TTTTGGGGAA"), ("r3", "ACGTACGTAC"), ("r4", "GGGGCCCCAA")]
        let run = project.appendingPathComponent("run.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        let rootBytes = Data(fastq(reads).utf8)
        try rootBytes.write(to: run.appendingPathComponent("reads.fastq"))
        let barcode = run.appendingPathComponent("demux/barcode01.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: barcode, withIntermediateDirectories: true)
        try "r1\nr3\n".write(to: barcode.appendingPathComponent("read-ids.txt"), atomically: true, encoding: .utf8)
        try fastq([reads[0], reads[2]]).write(to: barcode.appendingPathComponent("preview.fastq"), atomically: true, encoding: .utf8)
        try FASTQTrimPositionFile.write([
            FASTQTrimRecord(readID: "r1", trimStart: 2, trimEnd: 10),
            FASTQTrimRecord(readID: "r3", trimStart: 2, trimEnd: 10),
        ], to: barcode.appendingPathComponent("trim-positions.tsv"))
        try writeManifest(
            .demuxedVirtual(
                barcodeID: "barcode01", readIDListFilename: "read-ids.txt",
                previewFilename: "preview.fastq", trimPositionsFilename: "trim-positions.tsv"
            ),
            name: "barcode01", in: barcode, root: "@/run.lungfishfastq"
        )
        let manifestURL = barcode.appendingPathComponent(FASTQBundle.derivedManifestFilename)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        let digest = SHA256.hash(data: rootBytes).map { String(format: "%02x", $0) }.joined()
        object["rootDigest"] = [
            "algorithm": "sha256",
            "files": [["path": "reads.fastq", "byteCount": rootBytes.count, "value": digest]],
        ]
        try JSONSerialization.data(withJSONObject: object).write(to: manifestURL)
        return Fixture(folder: folder, project: project, outside: outside, barcode: barcode)
    }

    /// A bundle of the project with reads, and the derived manifest `payload` names, or none for an imported bundle.
    private static func makeBundle(_ name: String, in project: URL, payload: FASTQDerivativePayload?) throws -> URL {
        let bundle = project.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try fastq([("r1", "ACGTACGT")]).write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        if let payload { try writeManifest(payload, name: name, in: bundle) }
        return bundle
    }

    private func entries(_ url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    private func makeSidebar(opening project: URL? = nil) -> SidebarViewController {
        let sidebar = SidebarViewController()
        sidebar.loadViewIfNeeded()
        if let project { sidebar.openProject(at: project) }
        return sidebar
    }

    /// The newest row of the shared Operations center with `title` that began at or after `started`.
    private func newestRow(titled title: String, since started: Date) throws -> OperationCenter.Item {
        let rows = OperationCenter.shared.items.filter { $0.title == title && $0.startedAt >= started }
        return try XCTUnwrap(rows.max { $0.startedAt < $1.startedAt }, "no row titled \(title)")
    }

    /// The row once it is no longer running, waiting on the named budget so a loaded Mac is not a failure.
    private func settledRow(_ id: UUID) async throws -> OperationCenter.Item {
        await waitUntil(budget: .lookup) { OperationCenter.shared.items.first { $0.id == id }?.state.isActive == false }
        return try XCTUnwrap(OperationCenter.shared.items.first { $0.id == id })
    }

    // MARK: - The context menu of a real sidebar

    func testTheRealContextMenuOffersEachCommandOnTheRightRows() async throws {
        let fixture = try Self.makeFixture()
        defer { TestTempDirectory.cleanup(fixture.folder) }
        let holdsItsReads = try Self.makeBundle("Full One", in: fixture.project, payload: .full(fastqFilename: "reads.fastq"))
        let group = try Self.makeBundle("Group", in: fixture.project, payload: .demuxGroup(barcodeCount: 2))
        let imported = try Self.makeBundle("Imported", in: fixture.project, payload: nil)
        let sidebar = makeSidebar(opening: fixture.project)
        defer { sidebar.closeProject() }

        func item(_ url: URL) -> SidebarItem {
            SidebarItem(title: url.deletingPathExtension().lastPathComponent, type: .fastqBundle, url: url)
        }
        func titles(_ urls: URL...) -> [String] {
            sidebar.testContextMenuItems(for: urls.map(item)).map(\.title)
        }

        let virtual = titles(fixture.barcode)
        let copyIndex = try XCTUnwrap(virtual.firstIndex(of: Self.copyTitle), "\(virtual)")
        XCTAssertEqual(virtual.firstIndex(of: Self.inPlaceTitle), copyIndex + 1, "both commands, copy first: \(virtual)")
        if let trash = virtual.firstIndex(of: SidebarItemAction.moveToTrash.contextTitle(selectionCount: 1)) {
            XCTAssertLessThan(copyIndex + 1, trash, "the storage commands sit before Move to Trash")
        }
        for command in [SidebarItemAction.saveIndependentCopy, .materializeInPlace] {
            let menuItem = try XCTUnwrap(sidebar.testContextMenuItems(for: [item(fixture.barcode)]).first { $0.title == command.title })
            XCTAssertTrue(menuItem.target === sidebar, "\(command) is sent to the sidebar")
            XCTAssertEqual(menuItem.action, command.menuSelector)
            XCTAssertTrue(sidebar.responds(to: menuItem.action), "\(command) has a handler")
        }

        let full = titles(holdsItsReads)
        XCTAssertTrue(full.contains(Self.copyTitle) && !full.contains(Self.inPlaceTitle), "a bundle that holds its reads: \(full)")
        for other in [group, imported] {
            let offered = titles(other)
            XCTAssertFalse(offered.contains(Self.copyTitle) || offered.contains(Self.inPlaceTitle), "\(other.lastPathComponent): \(offered)")
        }
        let several = titles(fixture.barcode, holdsItsReads)
        XCTAssertFalse(several.contains(Self.copyTitle) || several.contains(Self.inPlaceTitle), "two rows: \(several)")

        // The menu reads the live manifest, so a barcode that now holds its reads stops offering the second command.
        try await FASTQIndependentCopyService().materializeInPlace(fixture.barcode)
        let after = titles(fixture.barcode)
        XCTAssertTrue(after.contains(Self.copyTitle) && !after.contains(Self.inPlaceTitle), "after the reads are stored: \(after)")
    }

    // MARK: - The two launches

    func testSaveIndependentCopyBeginsARowWithNoCommandAndWritesTheCopy() async throws {
        let fixture = try Self.makeFixture()
        defer { TestTempDirectory.cleanup(fixture.folder) }
        let sidebar = makeSidebar(opening: fixture.project)
        defer { sidebar.closeProject() }
        let copy = fixture.outside.appendingPathComponent("Launched Copy.lungfishfastq", isDirectory: true)

        let started = Date()
        sidebar.beginIndependentCopy(of: fixture.barcode, to: copy)

        let row = try newestRow(titled: "Save Independent Copy", since: started)
        XCTAssertEqual(row.operationType, .export)
        XCTAssertNil(row.targetBundleURL, "a copy locks no bundle")
        // cli-parity-exempt: not-scientific-data. A copy is a copy, so the row records no command.
        XCTAssertNil(row.cliCommand)
        XCTAssertThrowsError(try RecordedCLICommand.parseScript(row.cliCommand))

        let done = try await settledRow(row.id)
        XCTAssertEqual(done.state, .completed, done.detail)
        XCTAssertEqual(done.detail, "Saved Launched Copy.lungfishfastq")
        XCTAssertEqual(done.bundleURLs.map { $0.resolvingSymlinksInPath() }, [copy.resolvingSymlinksInPath()])
        let logged = await waitUntil(budget: .standard) {
            OperationCenter.shared.items.first { $0.id == row.id }?
                .logEntries.contains { $0.message.hasPrefix("Rebuilding the reads of") } == true
        }
        XCTAssertTrue(logged, "the stage lines persist in the row's history")

        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: copy))
        XCTAssertTrue(manifest.isMaterialized)
        XCTAssertEqual(manifest.rootBundleRelativePath, ".")
        XCTAssertEqual(try entries(fixture.outside), ["Launched Copy.lungfishfastq"], "no staging is left")

        // The one command that writes the same reads parses with the shipped parser, and names the source.
        let envelope = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: copy))
        let command = try RecordedCLICommand.parse(envelope.reproducibleCommand, as: FastqMaterializeSubcommand.self)
        XCTAssertEqual(URL(fileURLWithPath: command.input).resolvingSymlinksInPath(), fixture.barcode.resolvingSymlinksInPath())
    }

    func testMaterializeInPlaceBeginsARowThatLocksTheBundleAndGivesItsReads() async throws {
        let fixture = try Self.makeFixture()
        defer { TestTempDirectory.cleanup(fixture.folder) }
        let sidebar = makeSidebar(opening: fixture.project)
        defer { sidebar.closeProject() }

        let started = Date()
        sidebar.beginMaterializeInPlace(of: fixture.barcode)

        let row = try newestRow(titled: "Materialize in Place", since: started)
        XCTAssertEqual(row.operationType, .fastqOperation)
        XCTAssertEqual(row.targetBundleURL?.resolvingSymlinksInPath(), fixture.barcode.resolvingSymlinksInPath(),
                       "the bundle is locked while its reads are written")
        // cli-parity-exempt: not-scientific-data. The reads are the ones `fastq materialize` writes, so the row records no command.
        XCTAssertNil(row.cliCommand)
        XCTAssertThrowsError(try RecordedCLICommand.parseScript(row.cliCommand))

        let done = try await settledRow(row.id)
        XCTAssertEqual(done.state, .completed, done.detail)
        XCTAssertEqual(done.detail, "Materialized barcode01")
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: fixture.barcode))
        guard case .full(let filename) = manifest.payload else { return XCTFail("payload is \(manifest.payload)") }
        XCTAssertTrue(manifest.isMaterialized)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.barcode.appendingPathComponent(filename).path))
    }

    // MARK: - Cancel

    func testTheRowsCancelStopsTheLaunchedTask() async throws {
        let sidebar = makeSidebar()
        defer { sidebar.closeProject() }
        let title = "Storage launch cancel probe \(UUID().uuidString.prefix(8))"
        let sawCancel = OSAllocatedUnfairLock(initialState: false)

        // The work waits for the row's Cancel, which is the only thing that ends it.
        let started = Date()
        sidebar.beginStorageOperation(
            title: title, detail: "Waiting for Cancel", operationType: .export, lockedBundle: nil, doneDetail: "Finished"
        ) { _ in
            while !Task.isCancelled { await Task.yield() }
            sawCancel.withLock { $0 = true }
            throw CancellationError()
        }
        let row = try newestRow(titled: title, since: started)
        OperationCenter.shared.cancel(id: row.id)

        let stopped = await waitUntil(budget: .lookup) { sawCancel.withLock { $0 } }
        XCTAssertTrue(stopped, "Cancel on the row reached the launched task")
        let done = try await settledRow(row.id)
        XCTAssertEqual(done.state, .cancelled, "a cancel is acknowledged, not reported as a failure")
    }

    func testACancelledCopyLeavesNothingBehind() async throws {
        let fixture = try Self.makeFixture()
        defer { TestTempDirectory.cleanup(fixture.folder) }
        let copy = fixture.outside.appendingPathComponent("Cancelled Copy.lungfishfastq", isDirectory: true)
        let task = Task { try await FASTQIndependentCopyService().saveIndependentCopy(of: fixture.barcode, to: copy) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("a cancelled copy finished")
        } catch {
            XCTAssertTrue(error is CancellationError, "the launch reports only a CancellationError as a cancel: \(error)")
        }
        XCTAssertEqual(try entries(fixture.outside), [], "no copy and no staging folder")
    }

    func testACancelledMaterializationLeavesTheVirtualChildAsItWas() async throws {
        let fixture = try Self.makeFixture()
        defer { TestTempDirectory.cleanup(fixture.folder) }
        let manifestBefore = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: fixture.barcode))
        let entriesBefore = try entries(fixture.barcode)
        let task = Task { try await FASTQIndependentCopyService().materializeInPlace(fixture.barcode) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("a cancelled materialization finished")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertEqual(FASTQBundle.loadDerivedManifest(in: fixture.barcode), manifestBefore)
        XCTAssertEqual(try entries(fixture.barcode), entriesBefore, "no reads and no scratch folder")
        XCTAssertEqual(try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: fixture.barcode)).resolvedState, .virtual)
    }
}
