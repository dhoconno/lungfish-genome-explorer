// InspectorRecordKeyStoreTests.swift - The store renames, drops and prunes the Inspector's record with its item
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// INSP-RECORD-KEY-PRUNE-UNCHECKED. The Inspector keeps its view under the item's own place with "\u{1F}inspector" on its
// path (`InspectorViewMemoryVisit.inspectorItem(of:)`). The store has no rename or delete step of its own: a key is the
// project's root identity and the path under it, so a renamed or moved project keeps every view, a renamed or deleted
// bundle opens at its starting views, and the records it leaves age out in the launch sweep (VS A3, A9). These tests
// show the Inspector's record follows its item through each of those, so it never stays behind as an orphan.

import Foundation
import LungfishTestSupport
import Synchronization
import XCTest
@testable import LungfishApp
@testable import LungfishKit

@MainActor
final class InspectorRecordKeyStoreTests: XCTestCase {
    private final class Clock: Sendable {
        private let value = Mutex(Date(timeIntervalSinceReferenceDate: 800_000_000))
        func now() -> Date { value.withLock { $0 } }
        func advance(days: Double) { value.withLock { $0 = $0.addingTimeInterval(days * 86_400) } }
    }

    private var base: URL!
    private var project: URL!
    private var bundle: URL!
    private var storeRoot: URL!
    private let clock = Clock()
    /// A viewer's kept view and the Inspector's: the store treats every kind alike, so one state type serves both.
    private let viewerView = InspectorViewMemory(tab: nil, samplesExpanded: false)
    private let inspectorView = InspectorViewMemory(tab: "provenance")

    /// A project folder with one bundle in it and a store root, under one temporary folder each test removes.
    private func makeFolders() throws {
        let base = try TestTempDirectory.make(prefix: "inspector-record-key")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        self.base = base
        project = base.appendingPathComponent("Walk.lungfish", isDirectory: true)
        bundle = project.appendingPathComponent("Analyses/run.lungfishgenotype", isDirectory: true)
        storeRoot = base.appendingPathComponent("ViewMemory", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    }

    private func store(caps: ViewMemoryStore.Caps = .standard, project root: URL? = nil) -> ViewMemoryStore {
        let clock = clock
        let store = ViewMemoryStore(root: storeRoot, caps: caps, debounce: 3_600, clock: { clock.now() })
        store.loadProject(at: root ?? project)
        return store
    }

    /// The item at `url` and the Inspector's item beside it, with the key the store gives each.
    private func keys(of url: URL, in store: ViewMemoryStore) throws
        -> (item: ViewMemoryItem, viewer: ViewMemoryKey, inspector: ViewMemoryKey) {
        let item = ViewMemoryItem.read(at: url)
        let viewer = try XCTUnwrap(store.key(for: item), "the item has a key")
        let inspector = try XCTUnwrap(
            store.key(for: InspectorViewMemoryVisit.inspectorItem(of: item)), "the Inspector's item has a key")
        return (item, viewer, inspector)
    }

    /// Keeps a viewer view and an Inspector view for the bundle and writes both files.
    private func keepBoth() throws -> (viewer: ViewMemoryKey, inspector: ViewMemoryKey) {
        let first = store()
        let (item, viewer, inspector) = try keys(of: bundle, in: first)
        first.keep(viewerView, startingView: .start, for: viewer, dataKey: nil, folder: item.folder)
        first.keep(inspectorView, startingView: .start, for: inspector, dataKey: nil, folder: item.folder)
        first.flushSynchronously()
        XCTAssertEqual(Set(recordFiles()), [viewer.fileName, inspector.fileName], "both records are written")
        return (viewer, inspector)
    }

    private func recordFiles() -> [String] {
        let enumerator = FileManager.default.enumerator(at: storeRoot, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "json" }.map(\.lastPathComponent)
    }

    private func restores(_ key: ViewMemoryKey, in store: ViewMemoryStore, folder: ViewMemoryFolderIdentity?) -> Bool {
        if case .view = store.restorable(InspectorViewMemory.self, for: key, folder: folder) { return true }
        return false
    }

    /// The Inspector's record lives in its item's project folder of the store, under a key of its own.
    func testTheInspectorRecordSitsInItsItemsFolderUnderAKeyOfItsOwn() throws {
        try makeFolders()
        let (_, viewer, inspector) = try keys(of: bundle, in: store())
        XCTAssertEqual(inspector.folder, viewer.folder, "the Inspector's record is in its item's project folder")
        XCTAssertNotEqual(inspector.folder, ViewMemoryKey.looseFolder, "an item in a project keys under the project")
        XCTAssertNotEqual(inspector.rawValue, viewer.rawValue, "the Inspector's record is not the viewer's")
    }

    /// A renamed project keeps the item's view and the Inspector's alike.
    func testARenamedProjectKeepsTheInspectorRecordWithItsItem() throws {
        try makeFolders()
        _ = try keepBoth()
        let renamed = base.appendingPathComponent("Renamed.lungfish", isDirectory: true)
        try FileManager.default.moveItem(at: project, to: renamed)
        let later = store(project: renamed)
        let moved = renamed.appendingPathComponent("Analyses/run.lungfishgenotype", isDirectory: true)
        let (item, viewer, inspector) = try keys(of: moved, in: later)
        XCTAssertTrue(restores(viewer, in: later, folder: item.folder), "the renamed project keeps the item's view")
        XCTAssertTrue(restores(inspector, in: later, folder: item.folder), "the renamed project keeps the Inspector's view")
    }

    /// A renamed bundle opens at its starting views, and the two records it left age out together.
    func testARenamedBundleLeavesBothRecordsToAgeOutTogether() throws {
        try makeFolders()
        let kept = try keepBoth()
        let renamed = bundle.deletingLastPathComponent().appendingPathComponent("renamed.lungfishgenotype", isDirectory: true)
        try FileManager.default.moveItem(at: bundle, to: renamed)
        let later = store()
        let (item, viewer, inspector) = try keys(of: renamed, in: later)
        XCTAssertNotEqual(viewer, kept.viewer, "the renamed bundle has a key of its own")
        XCTAssertNotEqual(inspector, kept.inspector, "the renamed bundle's Inspector has a key of its own")
        XCTAssertFalse(restores(viewer, in: later, folder: item.folder), "the renamed bundle opens at its start")
        XCTAssertFalse(restores(inspector, in: later, folder: item.folder), "its Inspector opens at its start")

        clock.advance(days: 181)
        store().sweep()
        XCTAssertEqual(recordFiles(), [], "the launch sweep removes both records the old name left")
    }

    /// A deleted bundle's two records stay while the bound and the lifetime allow, then go in one sweep.
    func testADeletedBundlesRecordsGoInOneSweep() throws {
        try makeFolders()
        let kept = try keepBoth()
        try FileManager.default.removeItem(at: bundle)
        clock.advance(days: 179)
        store().sweep()
        XCTAssertEqual(Set(recordFiles()), [kept.viewer.fileName, kept.inspector.fileName], "both stay inside the lifetime")

        clock.advance(days: 2)
        store().sweep()
        XCTAssertEqual(recordFiles(), [], "the launch sweep removes the item's record and the Inspector's together")
    }

    /// A visit marks the item's record and the Inspector's, so the bound prunes neither one without the other while
    /// another item's records are older.
    func testTheBoundPrunesAnotherItemBeforeEitherRecordOfAVisitedItem() throws {
        try makeFolders()
        let kept = try keepBoth()
        let other = project.appendingPathComponent("Analyses/other.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let second = store()
        let otherKeys = try keys(of: other, in: second)
        second.keep(viewerView, startingView: .start, for: otherKeys.viewer, dataKey: nil, folder: otherKeys.item.folder)
        second.keep(
            inspectorView, startingView: .start, for: otherKeys.inspector, dataKey: nil, folder: otherKeys.item.folder)
        second.flushSynchronously()

        clock.advance(days: 10)
        let visit = store()
        let (item, viewer, inspector) = try keys(of: bundle, in: visit)
        XCTAssertTrue(restores(viewer, in: visit, folder: item.folder), "the visit restores the item's view")
        XCTAssertTrue(restores(inspector, in: visit, folder: item.folder), "the visit restores the Inspector's view")
        visit.flushSynchronously()

        store(caps: ViewMemoryStore.Caps(maxItems: 2)).sweep()
        XCTAssertEqual(
            Set(recordFiles()), [kept.viewer.fileName, kept.inspector.fileName],
            "the bound keeps the visited item's two records and prunes the other item's two")
    }
}
