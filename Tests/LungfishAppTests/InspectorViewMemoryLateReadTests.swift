// InspectorViewMemoryLateReadTests.swift - A pick in an item's first read, and a leave before that read lands, keep the
// item's own disclosure and subsection (INSP-LATE-READ-RESETS-DISCLOSURE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W3B-13 of backlog zero 2026-11-29. The visit's first read runs off the main actor, so a pick and a leave made in
// the turn the visit began both come before it lands. Every store lives under a `TestTempDirectory`.

import Foundation
import XCTest
@testable import LungfishApp
@testable import LungfishKit
import LungfishTestSupport

@MainActor
final class InspectorViewMemoryLateReadTests: XCTestCase {
    private var base: URL!

    override func setUp() async throws {
        try await super.setUp()
        base = try TestTempDirectory.make(prefix: "inspector-late-read")
    }

    override func tearDown() async throws {
        if let base { TestTempDirectory.cleanup(base) }
        base = nil
        try await super.tearDown()
    }

    /// The item kept a closed Samples & Metadata disclosure and another read style subsection. The person picks the
    /// Provenance tab and leaves the item before the visit's first read lands. When it lands, the store keeps the pick
    /// with the item's own disclosure and subsection, not the visit's defaults.
    func testAPickAndALeaveBeforeTheFirstReadKeepTheItemsDisclosureAndSubsection() async throws {
        let (store, key, folder) = try storeKeeping(samplesExpanded: false, readStyleSubsection: .annotations)
        let model = InspectorViewModel()
        model.contentMode = .genomics
        model.beginViewMemoryVisit(for: item, store: store)
        let visit = try XCTUnwrap(model.viewMemoryVisit)
        model.selectedTab = .provenance // a click on the tab control in the turn the visit began
        model.beginViewMemoryVisit(for: nil, store: store) // the leave, in the same turn
        XCTAssertFalse(visit.read, "the pick and the leave came before the read landed")

        let kept = await keptPick(in: store, key: key, folder: folder)
        XCTAssertEqual(kept?.tab, InspectorTab.provenance.rawValue, "the pick is kept")
        XCTAssertEqual(kept?.samplesExpanded, false, "the kept disclosure stays closed, not the visit's default")
        XCTAssertEqual(
            kept?.readStyleSubsection, ReadStyleViewSubsection.annotations.rawValue,
            "the kept subsection stays, not the visit's default")
    }

    /// A subsection the person picked before the read is that person's own and stays. The disclosure the person left at
    /// the visit's default still takes the item's kept one.
    func testASubsectionPickedBeforeTheFirstReadStaysAndTheDisclosureIsTheItems() async throws {
        let (store, key, folder) = try storeKeeping(samplesExpanded: false, readStyleSubsection: .alignment)
        let model = InspectorViewModel()
        model.contentMode = .genomics
        model.beginViewMemoryVisit(for: item, store: store)
        let visit = try XCTUnwrap(model.viewMemoryVisit)
        model.selectedReadStyleViewSubsection = .reads // the person's pick, in the turn the visit began
        model.selectedTab = .provenance
        model.beginViewMemoryVisit(for: nil, store: store)
        XCTAssertFalse(visit.read, "the picks and the leave came before the read landed")

        let kept = await keptPick(in: store, key: key, folder: folder)
        XCTAssertEqual(kept?.readStyleSubsection, ReadStyleViewSubsection.reads.rawValue, "the person's subsection stays")
        XCTAssertEqual(kept?.samplesExpanded, false, "the disclosure is the item's kept one")
    }

    // MARK: - Support

    /// The item: a file outside any project.
    private var item: URL { base.appendingPathComponent("reads.fastq") }

    /// A store under the test's folder that keeps the Inspector view given for the item, with no tab picked.
    private func storeKeeping(
        samplesExpanded: Bool, readStyleSubsection: ReadStyleViewSubsection
    ) throws -> (ViewMemoryStore, ViewMemoryKey, ViewMemoryFolderIdentity?) {
        try Data("@r1\nACGT\n+\nIIII\n".utf8).write(to: item)
        let store = ViewMemoryStore(root: base.appendingPathComponent("ViewMemory", isDirectory: true))
        store.loadLoose()
        let inspectorItem = InspectorViewMemoryVisit.inspectorItem(of: ViewMemoryItem.read(at: item))
        let key = try XCTUnwrap(store.key(for: inspectorItem))
        store.keep(
            InspectorViewMemory(tab: nil, samplesExpanded: samplesExpanded, readStyleSubsection: readStyleSubsection.rawValue),
            startingView: .start, for: key, dataKey: nil, folder: inspectorItem.folder)
        return (store, key, inspectorItem.folder)
    }

    /// The view the store keeps once the late read has kept the Provenance pick, nil if it never does.
    private func keptPick(in store: ViewMemoryStore, key: ViewMemoryKey, folder: ViewMemoryFolderIdentity?) async
        -> InspectorViewMemory? {
        func kept() -> InspectorViewMemory? {
            guard case .view(let view, _, _) = store.restorable(InspectorViewMemory.self, for: key, folder: folder) else {
                return nil
            }
            return view
        }
        let landed = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            kept()?.tab == InspectorTab.provenance.rawValue
        }
        XCTAssertTrue(landed, "the late read kept the pick")
        return kept()
    }
}
