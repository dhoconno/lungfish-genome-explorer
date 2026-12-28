// OperationHistoryStoreDurabilityTests.swift - The saved Operations list: round trip, write gate, crash safety, faults
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Issue 37, lane H-STORE (docs/formats/operations-history.md). The name holds `Durability`, so
// `scripts/testing/exfat-tests.sh --simulate` runs this suite, and the test with `ExFAT` in its name runs the fault matrix
// on a real ExFAT image when `LUNGFISH_EXFAT_TEST_ROOT` is set.

import Darwin
import XCTest
@testable import LungfishKit
import LungfishCore
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class OperationHistoryStoreDurabilityTests: XCTestCase {
    private var scratch: URL!
    private var projectA: URL!
    private var projectB: URL!
    private var lease: OperationHistoryLeaseSwitch!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "OperationHistoryStore")
        projectA = try OperationHistoryTestFiles.makeProject("A.lungfish", in: scratch)
        projectB = try OperationHistoryTestFiles.makeProject("B.lungfish", in: scratch)
        lease = OperationHistoryLeaseSwitch()
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func route(_ project: URL, window: UUID? = nil) -> OperationRouteContext {
        OperationRouteContext(projectURL: project, windowStateScopeID: window)
    }

    /// A center and recorder as one launch of the app makes them. A held begin lands only at a flush.
    private func launch(events: OperationHistoryWriteEvents? = nil,
                        simulatingExFAT: Bool = false) -> (OperationCenter, OperationHistoryRecorder) {
        let center = OperationCenter()
        center.failureReportStore = .temporaryForTesting()
        let store = OperationHistoryStore.temporaryForTesting(lease: lease, events: events,
                                                              simulatingExFAT: simulatingExFAT)
        return (center, OperationHistoryRecorder(center: center, store: store, captureDelay: 3_600))
    }

    private func begin(_ center: OperationCenter, _ title: String, in project: URL?) -> UUID {
        center.begin(title: title, detail: "Starting", operationType: .download, cliCommand: "lungfish-cli fetch x",
                     routeContext: project.map { route($0) }).rowID
    }

    /// One finished row of project A, saved, and its record id.
    private func saveOneFinishedRow(title: String = "Fetch SRR1") async -> UUID {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, title, in: projectA)
        center.log(id: id, level: .info, message: "Downloading")
        center.complete(id: id, detail: "Done", outputURLs: [projectA.appendingPathComponent("reads.fastq")])
        recorder.flushSynchronously()
        return id
    }

    private func record(_ id: UUID, in project: URL) throws -> PersistedOperationRecord {
        let url = OperationHistoryTestFiles.folder(project).appendingPathComponent(PersistedOperationRecord.fileName(for: id))
        return try PersistedOperationRecord.decode(Data(contentsOf: url))
    }

    func testWriterHandoffDrainsOnlyPendingEndsForThatCanonicalProject() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        await recorder.restoreSavedRows(for: projectB, routeContext: route(projectB))
        let a = begin(center, "End A", in: projectA)
        let b = begin(center, "End B", in: projectB)
        XCTAssertTrue(center.complete(id: a, detail: "A done"))
        XCTAssertTrue(center.complete(id: b, detail: "B done"))
        let running = OperationCenter.Item(title: "Still active", detail: "Working", progress: 0,
                                           state: .running, operationType: .download, cliCommand: nil)
        let active = UUID()
        recorder.store.recordBegan(.init(item: running, recordID: active, trackedAnalysisDirectory: nil),
                                   projectRoot: projectA)
        let alias = scratch.appendingPathComponent("A alias.lungfish")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: projectA)
        XCTAssertTrue(OperationHistoryTestFiles.names(projectA).isEmpty)
        recorder.store.flushPendingEnds(for: alias)

        XCTAssertEqual(OperationHistoryTestFiles.names(projectA),
                       [PersistedOperationRecord.fileName(for: a), PersistedOperationRecord.logFileName(for: a)].sorted())
        XCTAssertTrue(try record(a, in: projectA).hasSavedLog)
        XCTAssertTrue(OperationHistoryTestFiles.names(projectB).isEmpty)
        recorder.flushSynchronously()
        XCTAssertEqual(try record(active, in: projectA).state, .running)
        XCTAssertEqual(try record(b, in: projectB).state, .completed)
    }

    func testWriterHandoffStillRefusesAfterLeaseLoss() async {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let a = begin(center, "No permission", in: projectA)
        XCTAssertTrue(center.complete(id: a, detail: "Done"))
        lease.isHeld = false
        recorder.store.flushPendingEnds(for: projectA)
        XCTAssertEqual(recorder.store.saveState(projectRoot: projectA), .readOnly)
        XCTAssertTrue(OperationHistoryTestFiles.names(projectA).isEmpty)
        recorder.flushSynchronously()
    }

    // MARK: - Round trip

    func testARowFinishedForProjectAComesBackInANewCenterAndNotInB() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        await recorder.restoreSavedRows(for: projectB, routeContext: route(projectB))
        let id = begin(center, "Fetch SRR1", in: projectA)
        center.log(id: id, level: .info, message: "Downloading")
        let output = projectA.appendingPathComponent("reads.fastq")
        center.complete(id: id, detail: "Done", outputURLs: [output])
        recorder.flushSynchronously()

        let (relaunched, recorderAgain) = launch()
        let rowsA = await recorderAgain.restoreSavedRows(for: projectA, routeContext: route(projectA))
        XCTAssertEqual(rowsA.count, 1, "A's finished row comes back after a relaunch")
        let item = try XCTUnwrap(relaunched.items.first)
        XCTAssertEqual(item.title, "Fetch SRR1")
        XCTAssertEqual(item.state, .completed)
        XCTAssertEqual(item.detail, "Done")
        XCTAssertEqual(item.outputURLs.map(\.path), [output.path])
        XCTAssertEqual(item.routeContext?.projectURL, projectA.standardizedFileURL)
        XCTAssertNotEqual(item.id, id, "A restored row gets a fresh live id")

        let rowsB = await recorderAgain.restoreSavedRows(for: projectB, routeContext: route(projectB))
        XCTAssertEqual(rowsB, [], "B never shows A's row")
        XCTAssertEqual(relaunched.items.count, 1)
    }

    func testRestoreTwiceForOneRootGivesOneRowEach() async throws {
        _ = await saveOneFinishedRow(title: "First")
        _ = await saveOneFinishedRow(title: "Second")
        let (center, recorder) = launch()
        let first = await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let link = scratch.appendingPathComponent("A link.lungfish")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: projectA)
        let second = await recorder.restoreSavedRows(for: link, routeContext: route(link))
        let third = await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))

        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(second, [], "The same root through a link is the same root")
        XCTAssertEqual(third, [], "Restore runs once a root a process")
        XCTAssertEqual(Set(center.items.map(\.title)), ["First", "Second"])
        XCTAssertEqual(center.items.count, 2)
    }

    func testARestoredRowCarriesTheSessionRouteContext() async throws {
        _ = await saveOneFinishedRow()
        let (center, recorder) = launch()
        let session = route(projectA, window: UUID())
        await recorder.restoreSavedRows(for: projectA, routeContext: session)
        XCTAssertEqual(center.items.first?.routeContext, session, "The trim groups rows by this route")
    }

    func testFlushSynchronouslyLandsAPendingWrite() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, "Fetch SRR1", in: projectA)
        center.complete(id: id, detail: "Done")
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [], "Nothing is written before the debounce")

        recorder.flushSynchronously()
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA),
                       [PersistedOperationRecord.fileName(for: id), PersistedOperationRecord.logFileName(for: id)])
        XCTAssertEqual(try record(id, in: projectA).state, .completed)
        XCTAssertTrue(try record(id, in: projectA).hasSavedLog)
    }

    func testFiftyLogLinesAndOneEndGiveOneRecordWriteAndOneLogWrite() async throws {
        let events = OperationHistoryWriteEvents()
        let (center, recorder) = launch(events: events)
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, "Fetch SRR1", in: projectA)
        for line in 0..<50 { center.log(id: id, level: .info, message: "line \(line)") }
        center.complete(id: id, detail: "Done")
        recorder.flushSynchronously()

        XCTAssertEqual(events.count(DurableReplace.Step.published.rawValue), 2,
                       "One log publication and one record publication, and none for a log line")
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA).count, 2)
    }

    // MARK: - The write gate

    func testAReadOnlyOpenChangesNoByteAndMakesNoFolder() async throws {
        let savedID = await saveOneFinishedRow()
        lease.isHeld = false
        let before = OperationHistoryTestFiles.digest(scratch)

        let (center, recorder) = launch()
        let restored = await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        await recorder.restoreSavedRows(for: projectB, routeContext: route(projectB))
        XCTAssertEqual(restored.count, 1, "A read-only open still reads the list")
        for project in [projectA!, projectB!] {
            let id = begin(center, "Fetch", in: project)
            center.complete(id: id, detail: "Done")
        }
        center.clearItem(id: try XCTUnwrap(restored.first))
        recorder.flushSynchronously()

        XCTAssertEqual(OperationHistoryTestFiles.digest(scratch), before, "No byte changed and no folder appeared")
        XCTAssertEqual(recorder.saveState(for: projectA), .readOnly)
        XCTAssertEqual(recorder.saveState(for: projectB), .readOnly)
        XCTAssertNotNil(try? record(savedID, in: projectA))
    }

    func testAnUnwritableProjectFolderReadsReadOnlyAndChangesNoByte() async throws {
        try XCTSkipIf(geteuid() == 0, "root writes through a locked folder")
        _ = await saveOneFinishedRow()
        // A holds its folders and one saved row, B holds none. The lease stays held, so the folder's own permission is
        // the only reason to refuse: A must not change, and B must not get a .lungfish folder.
        XCTAssertEqual(chmod(projectA.path, 0o555), 0)
        XCTAssertEqual(chmod(projectB.path, 0o555), 0)
        defer {
            chmod(projectA.path, 0o755)
            chmod(projectB.path, 0o755)
        }
        let before = OperationHistoryTestFiles.digest(scratch)

        let (center, recorder) = launch()
        let restored = await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        await recorder.restoreSavedRows(for: projectB, routeContext: route(projectB))
        for project in [projectA!, projectB!] {
            let id = begin(center, "Fetch", in: project)
            center.complete(id: id, detail: "Done")
        }
        recorder.flushSynchronously()

        XCTAssertEqual(restored.count, 1, "A locked project still reads its list")
        XCTAssertEqual(OperationHistoryTestFiles.digest(scratch), before, "No byte changed and no folder appeared")
        XCTAssertEqual(recorder.saveState(for: projectA), .readOnly)
        XCTAssertEqual(recorder.saveState(for: projectB), .readOnly)
    }

    func testARecordOverItsCapIsSkippedAndALogOverItsCapIsNeitherReadNorRemoved() async throws {
        let keptID = await saveOneFinishedRow()
        let bigID = await saveOneFinishedRow(title: "Fetch SRR2")
        let folder = OperationHistoryTestFiles.folder(projectA)
        let orphan = UUID()
        try PersistedOperationLog(recordID: orphan, entries: [], totalEntryCount: 0).encodedJSON()
            .write(to: folder.appendingPathComponent(PersistedOperationRecord.logFileName(for: orphan)))
        // Each file stays valid JSON of the current version and grows by spaces to one byte over its cap, so its size
        // is the only reason to leave it out.
        let overCap: [(name: String, limit: Int)] = [
            (PersistedOperationRecord.fileName(for: bigID), PersistedOperationRecord.maximumEncodedBytes),
            (PersistedOperationRecord.logFileName(for: keptID), PersistedOperationLog.maximumEncodedBytes),
            (PersistedOperationRecord.logFileName(for: orphan), PersistedOperationLog.maximumEncodedBytes),
        ]
        for (name, limit) in overCap {
            let url = folder.appendingPathComponent(name)
            var bytes = try Data(contentsOf: url)
            bytes.append(Data(repeating: 0x20, count: limit + 1 - bytes.count))
            try bytes.write(to: url)
        }
        let before = OperationHistoryTestFiles.names(projectA)

        let (center, recorder) = launch()
        let rows = await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))

        XCTAssertEqual(rows.count, 1, "The record over 64 KB is skipped and the rest of the list loads")
        XCTAssertEqual(center.items.map(\.title), ["Fetch SRR1"])
        let rowID = try XCTUnwrap(rows.first)
        XCTAssertTrue(recorder.hasUnreadSavedLog(id: rowID), "The row names a saved log")
        let loaded = await recorder.loadSavedLog(id: rowID)
        XCTAssertFalse(loaded, "A log over its 2 MB cap is not read")
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), before,
                       "A file over its cap is never deleted, not even an orphan log")
    }

    func testAnEndAfterTheLeaseIsGoneWritesNothing() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, "Fetch SRR1", in: projectA)
        recorder.flushSynchronously()
        XCTAssertEqual(try record(id, in: projectA).state, .running)

        lease.isHeld = false
        center.complete(id: id, detail: "Done")
        recorder.flushSynchronously()

        XCTAssertEqual(try record(id, in: projectA).state, .running, "The begin record stays, and the next open repairs it")
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [PersistedOperationRecord.fileName(for: id)])
        XCTAssertEqual(recorder.saveState(for: projectA), .readOnly)
    }

    func testAQueuedWriteToAMovedRootCreatesNothing() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, "Fetch SRR1", in: projectA)
        center.complete(id: id, detail: "Done")
        let moved = scratch.appendingPathComponent("Moved.lungfish")
        try FileManager.default.moveItem(at: projectA, to: moved)

        recorder.flushSynchronously()

        XCTAssertFalse(FileManager.default.fileExists(atPath: projectA.path), "Nothing is made at the old path")
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.appendingPathComponent(".lungfish").path))
        XCTAssertEqual(recorder.saveState(for: projectA), .failed)
    }

    func testANewerFormatVersionIsNeverOverwritten() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, "Fetch SRR1", in: projectA)
        let folder = OperationHistoryTestFiles.folder(projectA)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let newer = Data(#"{"formatVersion":2,"recordID":"\#(id.uuidString)","future":true}"#.utf8)
        let url = folder.appendingPathComponent(PersistedOperationRecord.fileName(for: id))
        try newer.write(to: url)

        center.complete(id: id, detail: "Done")
        recorder.flushSynchronously()
        XCTAssertEqual(try Data(contentsOf: url), newer, "An end never replaces a newer record")
        center.clearItem(id: id)
        recorder.flushSynchronously()
        XCTAssertEqual(try Data(contentsOf: url), newer, "A Clear never deletes a newer record")
        XCTAssertEqual(recorder.saveState(for: projectA), .failed)
    }

    func testASymlinkedOperationsFolderIsNeitherReadNorWritten() async throws {
        _ = await saveOneFinishedRow()
        let elsewhere = scratch.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.moveItem(at: OperationHistoryTestFiles.folder(projectA), to: elsewhere)
        try FileManager.default.createSymbolicLink(at: OperationHistoryTestFiles.folder(projectA), withDestinationURL: elsewhere)
        let hiddenElsewhere = scratch.appendingPathComponent("hidden", isDirectory: true)
        try FileManager.default.createDirectory(at: hiddenElsewhere, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: projectB.appendingPathComponent(".lungfish"),
                                                   withDestinationURL: hiddenElsewhere)
        let before = OperationHistoryTestFiles.digest(scratch)

        let (center, recorder) = launch()
        let rowsA = await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let rowsB = await recorder.restoreSavedRows(for: projectB, routeContext: route(projectB))
        for project in [projectA!, projectB!] {
            let id = begin(center, "Fetch", in: project)
            center.complete(id: id, detail: "Done")
        }
        recorder.flushSynchronously()

        XCTAssertEqual(rowsA, [], "A linked operations folder is not read")
        XCTAssertEqual(rowsB, [], "A linked .lungfish folder is not read")
        XCTAssertEqual(OperationHistoryTestFiles.digest(scratch), before, "Nothing is written through either link")
        XCTAssertEqual(recorder.saveState(for: projectA), .failed)
        XCTAssertEqual(recorder.saveState(for: projectB), .failed)
    }

    func testAFileNameThatIsNotAUUIDIsSkipped() async throws {
        let id = await saveOneFinishedRow()
        let folder = OperationHistoryTestFiles.folder(projectA)
        let bytes = try Data(contentsOf: folder.appendingPathComponent(PersistedOperationRecord.fileName(for: id)))
        try bytes.write(to: folder.appendingPathComponent("notes.json"))
        try bytes.write(to: folder.appendingPathComponent("\(id.uuidString.lowercased()).json"))

        let (center, recorder) = launch()
        let rows = await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        XCTAssertEqual(rows.count, 1, "Only the file whose name is the UUID's own spelling loads")
        XCTAssertEqual(center.items.count, 1)
    }

    // MARK: - Crashes, quits and leftovers

    func testACrashBetweenTheLogAndTheRecordReadsSafely() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, "Fetch SRR1", in: projectA)
        recorder.flushSynchronously()

        // The end's log publishes, then its record write stops before it stages, as a crash there leaves it.
        let probe = OperationHistoryWriteEvents()
        let dry = OperationHistoryStore.temporaryForTesting(lease: lease, events: probe)
        var fields = PersistedOperationRecord.Fields(item: try XCTUnwrap(center.items.first), recordID: id)
        fields.state = .completed
        dry.recordEnded(fields, projectRoot: projectB)
        dry.flushSynchronously()
        let secondStage = try XCTUnwrap(probe.names.indices.filter {
            probe.names[$0] == DurableReplace.Step.staged.rawValue
        }.dropFirst().first)
        let faulty = OperationHistoryStore.temporaryForTesting(lease: lease,
                                                               events: OperationHistoryWriteEvents(failing: secondStage))
        faulty.recordEnded(fields, projectRoot: projectA)
        faulty.flushSynchronously()
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA),
                       [PersistedOperationRecord.fileName(for: id), PersistedOperationRecord.logFileName(for: id)])

        let (relaunched, recorderAgain) = launch()
        let rows = await recorderAgain.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let item = try XCTUnwrap(relaunched.items.first)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(item.state, .interrupted, "The old record, saved as running, is the truth")
        XCTAssertEqual(item.detail, PersistedOperationRecord.stoppedByCrashWords)
        XCTAssertFalse(recorderAgain.hasUnreadSavedLog(id: item.id), "A log the record does not name is never read")
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA).count, 2, "A log beside its record is no orphan")
    }

    func testAnOrphanLogIsRemovedAtOpen() async throws {
        _ = await saveOneFinishedRow()
        let folder = OperationHistoryTestFiles.folder(projectA)
        let orphan = UUID()
        let log = PersistedOperationLog(recordID: orphan, entries: [], totalEntryCount: 0)
        try log.encodedJSON().write(to: folder.appendingPathComponent(PersistedOperationRecord.logFileName(for: orphan)))
        let newerName = PersistedOperationRecord.logFileName(for: UUID())
        try Data(#"{"formatVersion":2}"#.utf8).write(to: folder.appendingPathComponent(newerName))
        let stage = ".\(PersistedOperationRecord.fileName(for: UUID()))\(DurableReplace.stageInfix)\(UUID().uuidString)"
        try Data("partial".utf8).write(to: folder.appendingPathComponent(stage))
        let kept = OperationHistoryTestFiles.names(projectA).filter { !$0.hasPrefix(".") && $0 != newerName }

        let (_, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))

        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), (kept.filter {
            $0 != PersistedOperationRecord.logFileName(for: orphan)
        } + [newerName]).sorted(), "The orphan log and the stage go; a newer log and the saved row stay")
    }

    func testAHiddenNameThatBeginsWithTheStageOrSwapInfixIsLeftAloneAndNeverCrashes() async throws {
        _ = await saveOneFinishedRow()
        let folder = OperationHistoryTestFiles.folder(projectA)
        let strays = [DurableReplace.stageInfix + "x", PortableRename.swapTombstoneInfix + "x",
                      "." + DurableReplace.stageInfix + "x"]
        for name in strays { try Data("keep".utf8).write(to: folder.appendingPathComponent(name)) }

        let (center, recorder) = launch()
        let rows = await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))

        XCTAssertEqual(rows.count, 1, "The open reaches the saved row")
        XCTAssertEqual(center.items.first?.title, "Fetch SRR1")
        let names = OperationHistoryTestFiles.names(projectA)
        for name in strays { XCTAssertTrue(names.contains(name), "\(name) is not ours and stays") }
    }

    func testARowRunningAtTheQuitFlushLoadsInterruptedWithTheFlushTime() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        await recorder.restoreSavedRows(for: projectB, routeContext: route(projectB))
        let quitting = begin(center, "Quit row", in: projectA)
        let crashing = begin(center, "Crash row", in: projectB)
        let flushTime = Date(timeIntervalSince1970: 1_800_000_123.456)
        recorder.flushSynchronously()
        recorder.stampFlush(reason: .quit, projectRoot: projectA, at: flushTime)
        recorder.flushSynchronously()
        XCTAssertEqual(try record(quitting, in: projectA).stopMark, .quit)
        XCTAssertNil(try record(crashing, in: projectB).stopMark, "The flush of A stamps no row of B")

        let (relaunched, recorderAgain) = launch()
        await recorderAgain.restoreSavedRows(for: projectA, routeContext: route(projectA))
        await recorderAgain.restoreSavedRows(for: projectB, routeContext: route(projectB))
        let quit = try XCTUnwrap(relaunched.items.first { $0.title == "Quit row" })
        let crash = try XCTUnwrap(relaunched.items.first { $0.title == "Crash row" })
        XCTAssertEqual(quit.state, .interrupted)
        XCTAssertEqual(quit.detail, PersistedOperationRecord.stoppedByQuitWords)
        XCTAssertEqual(quit.finishedAt, PersistedOperationJSON.normalized(flushTime))
        XCTAssertEqual(crash.state, .interrupted)
        XCTAssertEqual(crash.detail, PersistedOperationRecord.stoppedByCrashWords)
        XCTAssertNil(crash.finishedAt, "A crash leaves no finish time")
        XCTAssertTrue(relaunched.activeItems.isEmpty, "No restored row raises a quit alert")
    }

    func testADiscoveryRowWritesNoFile() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let run = OperationCenter.InterruptedAnalysisRun(
            directory: projectA.appendingPathComponent("Analyses/kraken2-1", isDirectory: true),
            record: nil, sizeOnDiskBytes: 10, projectURL: projectA)
        XCTAssertNotNil(center.registerInterruptedAnalysisRun(run))
        recorder.flushSynchronously()
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [], "A discovery row is rebuilt at each open")
    }

    func testAdoptGivesTheRestoredRowTheRunFolder() async throws {
        let folder = projectA.appendingPathComponent("Analyses/kraken2-1", isDirectory: true)
        let item = OperationCenter.Item(title: "Classify", detail: "Running", progress: 0, state: .running,
                                        operationType: .download, cliCommand: nil)
        var fields = PersistedOperationRecord.Fields(item: item, recordID: UUID(), trackedAnalysisDirectory: folder)
        fields.stampStop(.quit, at: Date())
        let store = OperationHistoryStore.temporaryForTesting(lease: lease)
        store.recordBegan(fields, projectRoot: projectA)
        store.flushSynchronously()

        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let scratchFolder = projectA.appendingPathComponent(".tmp/kraken2-scratch", isDirectory: true)
        let other = OperationCenter.InterruptedAnalysisRun(
            directory: projectA.appendingPathComponent("Analyses/kraken2-2"), record: nil, sizeOnDiskBytes: 1,
            projectURL: projectA)
        let run = OperationCenter.InterruptedAnalysisRun(directory: folder, record: nil, sizeOnDiskBytes: 1,
                                                         projectURL: projectA, scratchDirectories: [scratchFolder])
        XCTAssertNil(center.items.first?.interruptedRunDirectory, "No loaded path is a delete target before a match")
        XCTAssertFalse(recorder.adoptInterruptedRun(other))
        XCTAssertTrue(recorder.adoptInterruptedRun(run))
        XCTAssertFalse(recorder.adoptInterruptedRun(run), "A run is adopted once")
        let restored = try XCTUnwrap(center.items.first)
        XCTAssertEqual(restored.interruptedRunDirectory, folder)
        XCTAssertEqual(restored.interruptedRunScratchDirectories, [scratchFolder])
        XCTAssertNil(center.registerInterruptedAnalysisRun(run), "Discovery then lists no second row")
        XCTAssertEqual(center.items.count, 1)
    }

    // MARK: - Clear (vote V2)

    func testForgetDeletesBothFilesAndANewCenterShowsNoRow() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, "Fetch SRR1", in: projectA)
        center.complete(id: id, detail: "Done")
        recorder.flushSynchronously()
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA).count, 2)

        center.clearItem(id: id)
        recorder.flushSynchronously()
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [])
        let (relaunched, recorderAgain) = launch()
        await recorderAgain.restoreSavedRows(for: projectA, routeContext: route(projectA))
        XCTAssertTrue(relaunched.items.isEmpty)
    }

    func testClearItemForgetsTheRowAndClearCompletedTheTrimAndUnloadDoNot() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let ids = (0..<3).map { begin(center, "Row \($0)", in: projectA) }
        for id in ids { center.complete(id: id, detail: "Done") }
        recorder.flushSynchronously()

        center.changes.send(.removed(ids: [ids[0]]))
        recorder.unloadSavedRows(for: projectA)
        recorder.flushSynchronously()
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA).count, 6, "A removal change and a close forget nothing")
        XCTAssertTrue(center.items.isEmpty, "A close takes its project's rows out of memory")

        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        XCTAssertEqual(center.items.count, 3, "The next open brings them back")
        center.clearCompleted()
        recorder.flushSynchronously()
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA).count, 6, "Clear Completed forgets nothing")
    }

    func testClearItemWithNoRecorderWritesNoFile() async throws {
        let center = OperationCenter()
        let id = begin(center, "Fetch SRR1", in: projectA)
        center.complete(id: id, detail: "Done")
        center.clearItem(id: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectA.appendingPathComponent(".lungfish").path))
    }

    // MARK: - Caps and the sanitizer

    func testAnOverlongLineIsCutWithAVisibleMark() async throws {
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, "Fetch SRR1", in: projectA)
        center.log(id: id, level: .info, message: String(repeating: "A", count: 100_000))
        center.fail(id: id, detail: "Failed", errorMessage: "fetch failed",
                    errorDetail: String(repeating: "B", count: 200_000))
        recorder.flushSynchronously()

        let (relaunched, recorderAgain) = launch()
        let rows = await recorderAgain.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let loaded = await recorderAgain.loadSavedLog(id: try XCTUnwrap(rows.first))
        XCTAssertTrue(loaded)
        let item = try XCTUnwrap(relaunched.items.first)
        let line = try XCTUnwrap(item.logEntries.first { $0.message.hasPrefix("AAAA") }).message
        XCTAssertTrue(line.hasSuffix(PersistedOperationJSON.cutMark), "The cut is marked")
        XCTAssertLessThanOrEqual(PersistedOperationJSON.encodedByteCount(line), PersistedOperationLog.maximumMessageBytes)
        XCTAssertTrue(try XCTUnwrap(item.errorDetail).hasSuffix(PersistedOperationJSON.cutMark))
    }

    func testTheSavedLogHoldsNoHomePathOrAccountName() async throws {
        let home = NSHomeDirectory()
        let account = NSUserName()
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: projectA, routeContext: route(projectA))
        let id = begin(center, "Map \(home)/Desktop/reads.fastq", in: projectA)
        center.log(id: id, level: .info, message: "Reading \(home)/Desktop/reads.fastq as \(account)")
        for host in PortablePath.defaultHostNames {
            center.log(id: id, level: .info, message: "Recorded on \(host).")
        }
        center.log(id: id, level: .info, message: "Copied /Volumes/Field Disk/run1/reads.fastq")
        center.fail(id: id, detail: "Failed for \(account)", errorMessage: "No file at \(home)/x",
                    errorDetail: "stderr: \(home)/Library/x")
        recorder.flushSynchronously()

        for name in OperationHistoryTestFiles.names(projectA) {
            let text = try String(contentsOf: OperationHistoryTestFiles.folder(projectA).appendingPathComponent(name),
                                  encoding: .utf8)
            XCTAssertFalse(text.contains(home), "\(name) holds a home path")
            XCTAssertFalse(text.contains("/Volumes/"), "\(name) holds a volume name")
            if account.count >= 3 { XCTAssertFalse(text.contains(account), "\(name) holds the account name") }
            for host in PortablePath.defaultHostNames where host.count >= 3 {
                XCTAssertFalse(text.contains(host), "\(name) holds a host name")
            }
        }
    }

    // MARK: - The fault matrix (EXTERNAL-VOLUMES.md)

    func testTheFaultMatrixKeepsTheOldOrTheNewRecord() async throws {
        try await runFaultMatrix(in: scratch, simulating: [false, true], rotates: false)
    }

    /// The same matrix on a real ExFAT volume. Run with `scripts/testing/exfat-tests.sh OperationHistoryStore`.
    func testExFATFaultMatrixKeepsTheOldOrTheNewRecord() async throws {
        guard let volume = ProcessInfo.processInfo.environment["LUNGFISH_EXFAT_TEST_ROOT"], !volume.isEmpty else {
            throw XCTSkip("Set LUNGFISH_EXFAT_TEST_ROOT to an ExFAT volume root to run this test.")
        }
        var information = statfs()
        guard statfs(volume, &information) == 0 else {
            throw XCTSkip("LUNGFISH_EXFAT_TEST_ROOT does not name a mounted volume.")
        }
        let typeName = withUnsafeBytes(of: information.f_fstypename) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard typeName == "exfat" else { throw XCTSkip("LUNGFISH_EXFAT_TEST_ROOT is \(typeName), not exfat.") }
        let folder = URL(fileURLWithPath: volume, isDirectory: true)
            .appendingPathComponent("operation-history-durability-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await runFaultMatrix(in: folder, simulating: [false], rotates: true)
    }

    /// Fails each event of a row's end, which rewrites its begin record and writes its log, in turn. After each fault
    /// the record's name holds the old or the new record, before recovery on APFS and after it on ExFAT, the open
    /// lists the one row, and the next write lands.
    private func runFaultMatrix(in parent: URL, simulating modes: [Bool], rotates: Bool) async throws {
        for simulated in modes {
            let probe = OperationHistoryWriteEvents()
            _ = try await endOneRow(in: parent, name: "dry-\(simulated)", events: probe, simulated: simulated)
            let events = probe.names
            XCTAssertTrue(events.contains("rename"), "An end publishes through the rename seam: \(events)")
            for target in events.indices {
                let context = "\(simulated || rotates ? "ExFAT" : "APFS") fault at \(target) \(events[target])"
                let faults = OperationHistoryWriteEvents(failing: target)
                let (root, id) = try await endOneRow(in: parent, name: "fault-\(simulated)-\(target)",
                                                     events: faults, simulated: simulated)
                let folder = OperationHistoryTestFiles.folder(root)
                let name = PersistedOperationRecord.fileName(for: id)
                if !(simulated || rotates) {
                    XCTAssertNotNil(try? record(id, in: root), "\(context): APFS holds a record before recovery")
                }
                _ = try DurableReplace.recover(named: name, in: folder)
                let state = try? record(id, in: root).state
                XCTAssertTrue([.running, .completed].contains(state), "\(context): \(String(describing: state))")
                let (_, recorder) = launch()
                let rows = await recorder.restoreSavedRows(for: root, routeContext: route(root))
                XCTAssertEqual(rows.count, 1, "\(context): the open lists the one row")
                let next = OperationHistoryStore.temporaryForTesting(lease: lease)
                var fields = PersistedOperationRecord.Fields(
                    item: OperationCenter.Item(title: "Next", detail: "Done", progress: 1, state: .completed,
                                               operationType: .download, cliCommand: nil),
                    recordID: id)
                fields.finishedAt = Date()
                next.recordEnded(fields, projectRoot: root)
                next.flushSynchronously()
                XCTAssertEqual(try? record(id, in: root).title, "Next", "\(context): the next write lands")
            }
        }
    }

    /// A project under `parent` holding one row's begin record, whose end is then written through `events`.
    private func endOneRow(in parent: URL, name: String, events: OperationHistoryWriteEvents,
                           simulated: Bool) async throws -> (URL, UUID) {
        let root = try OperationHistoryTestFiles.makeProject("\(name).lungfish", in: parent)
        let (center, recorder) = launch()
        await recorder.restoreSavedRows(for: root, routeContext: route(root))
        let id = begin(center, "Fetch SRR1", in: root)
        center.log(id: id, level: .info, message: "Downloading")
        recorder.flushSynchronously()
        let item = try XCTUnwrap(center.items.first { $0.id == id })
        var fields = PersistedOperationRecord.Fields(item: item, recordID: id)
        fields.state = .completed
        fields.finishedAt = Date()
        let store = OperationHistoryStore.temporaryForTesting(lease: lease, events: events, simulatingExFAT: simulated)
        store.recordEnded(fields, projectRoot: root)
        store.flushSynchronously()
        return (root, id)
    }
}
