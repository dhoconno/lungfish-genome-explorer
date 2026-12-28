// FASTQFileSelectionTests.swift - A standalone file and a bundle can share a stem
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class FASTQFileSelectionTests: XCTestCase {
    func testOpeningStandaloneReadsNeverSubstitutesAnExistingBundle() async throws {
        try await openStandaloneReads(withSibling: true)
    }

    func testOpeningARecordedFileLeavesItsHistoryIntact() async throws {
        try await openStandaloneReads(withSibling: false)
    }

    private func openStandaloneReads(withSibling: Bool) async throws {
        isolateAlignmentPaneDefaults()
        let root = try TestTempDirectory.make(prefix: "StandaloneSelection")
        let defaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer {
            defaults.restore()
            TestTempDirectory.cleanup(root)
        }
        let reads = root.appendingPathComponent("A.fastq")
        let bundle = root.appendingPathComponent("A.\(FASTQBundle.directoryExtension)", isDirectory: true)
        let payload = bundle.appendingPathComponent("reads.fastq")
        let old = Data("@S1\nAAAA\n+\nIIII\n".utf8)
        let current = Data("@S2\nTTTT\n+\nIIII\n".utf8)
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: reads)
        if withSibling {
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
            try (old + old).write(to: payload)
        } else {
            try old.write(to: reads)
            let descriptor = try ProvenanceFileDescriptor.file(url: reads, format: .fastq, role: .output)
            var record = ProvenanceEnvelope.fixture(
                workflowName: "old-sample", argv: ["fixture-extract", "--sample", "S1"],
                inputPath: root.appendingPathComponent("input.fastq").path
            )
            record.files = record.files.filter { $0.role != .output } + [descriptor]
            record.output = descriptor
            record.outputs = [descriptor]
            record.steps[0].outputs = [descriptor]
            record.signatures = []
            try ProvenanceJSON.encoder.encode(record).write(to: sidecar)
        }
        try current.write(to: reads)
        let before = withSibling ? nil : try Data(contentsOf: sidecar)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let item = SidebarItem(title: "A.fastq", type: .sequence, url: reads)
        let sidebar: SidebarViewController = harness.split.sidebarController
        let inspector: InspectorViewController = harness.split.inspectorController
        inspector.selectionDidChange(Notification(
            name: .sidebarSelectionChanged, object: sidebar,
            userInfo: sidebar.sidebarSelectionUserInfo(items: [item])
        ))
        XCTAssertEqual(inspector.viewModel.provenanceSectionViewModel.currentItem?.url?.standardizedFileURL,
                       reads.standardizedFileURL)
        harness.split.displayContent(for: item)
        let model = harness.split.inspectorController.viewModel.documentSectionViewModel
        let ready = await waitUntil(budget: .lookup) { model.fastqStatistics != nil }
        XCTAssertTrue(ready)
        XCTAssertEqual(harness.split.activeFASTQSourceURL?.standardizedFileURL, reads.standardizedFileURL)
        XCTAssertEqual(model.fastqStatistics?.readCount, 1)
        let history = harness.split.inspectorController.viewModel.provenanceSectionViewModel
        let settled = await waitUntil(budget: .lookup) { !history.isLoading }
        XCTAssertTrue(settled)
        XCTAssertEqual(history.currentItem?.url?.standardizedFileURL, reads.standardizedFileURL)
        XCTAssertEqual(history.currentItem?.sidebarType, .sequence)
        if !withSibling {
            XCTAssertTrue(history.audit.checkedSelectedOutput)
            XCTAssertEqual(history.audit.status, .stale)
            XCTAssertNil(history.resolvedEnvelope)
            XCTAssertNil(history.resolvedSidecarURL)
            XCTAssertTrue(history.rawJSON.isEmpty)
        }
        XCTAssertEqual(try? Data(contentsOf: reads), current)
        XCTAssertEqual(try? Data(contentsOf: sidecar), before)
        XCTAssertEqual(FASTQBundle.isBundleURL(bundle), withSibling)
        if withSibling { XCTAssertEqual(try Data(contentsOf: payload), old + old) }
    }
}

extension FASTQFileSelectionTests {
    func testOpeningUnrecordedLooseReadsDoesNotCreateABundle() async throws {
        try await checkReadOnlySelection(.loose)
    }

    func testOpeningLooseReadsWithOnlyProjectHistoryPreservesTheClaimedPath() async throws {
        try await checkReadOnlySelection(.projectRecord)
    }

    func testOpeningTheBundleBesideSameStemLooseReadsUsesItsOwnPayload() async throws {
        try await checkReadOnlySelection(.bundle)
    }

    func testOpeningReplacedLooseReadsIgnoresStaleComputedStatisticsWithoutRewritingMetadata() async throws {
        try await checkReadOnlySelection(.staleMetadata)
    }

    func testSupersededLooseCountCannotPublishDuringSidebarDebounce() async throws {
        isolateAlignmentPaneDefaults()
        let root = try TestTempDirectory.make(prefix: "SupersededFASTQ")
        let defaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer {
            defaults.restore()
            TestTempDirectory.cleanup(root)
        }
        let a = root.appendingPathComponent("A.fastq")
        let b = root.appendingPathComponent("B.fastq")
        try Data("@a\nAAAA\n+\nIIII\n".utf8).write(to: a)
        try Data("@b\nCCCC\n+\nIIII\n".utf8).write(to: b)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let split = harness.split
        let inspector: InspectorViewController = split.inspectorController
        split.displayContent(for: SidebarItem(title: "A.fastq", type: .sequence, url: a))
        let work = try XCTUnwrap(split.fastqLoadTask)
        XCTAssertNil(inspector.viewModel.provenanceSectionViewModel.currentItem)
        // Hold the window between the synchronous new intent and its debounced display.
        split.invalidateDisplayRequest()
        let next = SidebarItem(title: "B.fastq", type: .sequence, url: b)
        inspector.selectionDidChange(Notification(
            name: .sidebarSelectionChanged, object: split.sidebarController,
            userInfo: split.sidebarController.sidebarSelectionUserInfo(items: [next])
        ))
        await work.value
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
        XCTAssertFalse(split.viewerController.isDisplayingFASTQDataset)
        XCTAssertNil(inspector.viewModel.documentSectionViewModel.fastqStatistics)
        XCTAssertEqual(inspector.viewModel.provenanceSectionViewModel.currentItem?.url?.standardizedFileURL,
                       b.standardizedFileURL)
    }

    private enum Selection { case loose, projectRecord, bundle, staleMetadata }

    private func checkReadOnlySelection(_ selection: Selection) async throws {
        isolateAlignmentPaneDefaults()
        let root = try TestTempDirectory.make(prefix: "ReadOnlySelection")
        let defaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer {
            defaults.restore()
            TestTempDirectory.cleanup(root)
        }
        let manager = FileManager.default
        let project = root.resolvingSymlinksInPath().appendingPathComponent("Practice.lungfish", isDirectory: true)
        let folder = project.appendingPathComponent("Exports", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let loose = folder.appendingPathComponent("A.fastq")
        let other = folder.appendingPathComponent("Other.fastq")
        let bundle = folder.appendingPathComponent("A.\(FASTQBundle.directoryExtension)", isDirectory: true)
        let payload = bundle.appendingPathComponent("reads.fastq")
        let recordURL = project.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let one = Data("@loose\nAAAA\n+\nIIII\n".utf8)
        let two = Data("@bundle1\nTTTT\n+\nIIII\n@bundle2\nGGGG\n+\nIIII\n".utf8)
        let three = one + two
        let metadataURL = FASTQMetadataStore.metadataURL(for: loose)
        let originalMetadata: Data?
        if selection == .staleMetadata {
            try two.write(to: loose)
            let (measured, _) = try await FASTQReader().computeStatistics(from: loose, sampleLimit: 0)
            try FASTQMetadataStore.write(PersistedFASTQMetadata(computedStatistics: measured), for: loose)
            let cached = try XCTUnwrap(FASTQMetadataStore.loadIfPresent(for: loose)?.computedStatistics)
            XCTAssertEqual(cached.readCount, 2)
            XCTAssertTrue(cached.isMeasured)
            originalMetadata = try Data(contentsOf: metadataURL)
            try one.write(to: loose, options: .atomic)
        } else {
            originalMetadata = nil
            try one.write(to: loose)
        }
        try three.write(to: other)
        if selection == .bundle {
            try manager.createDirectory(at: bundle, withIntermediateDirectories: false)
            try two.write(to: payload)
            let found = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
            XCTAssertEqual(try FileSystemObjectIdentity.noFollow(found), try FileSystemObjectIdentity.noFollow(payload))
        }
        if selection == .projectRecord {
            let output = try ProvenanceFileDescriptor.file(url: loose, format: .fastq, role: .output)
            var record = ProvenanceEnvelope.fixture(
                workflowName: "project history", argv: ["fixture-extract", "--output", loose.path],
                inputPath: other.path
            )
            record.files = record.files.filter { $0.role != .output } + [output]
            record.output = output
            record.outputs = [output]
            record.steps[0].outputs = [output]
            record.signatures = []
            try ProvenanceJSON.encoder.encode(record).write(to: recordURL)
            XCTAssertEqual(ProvenanceRecorder.findProvenanceReading(for: loose)?.sidecarURL, recordURL)
        }
        let original = selection == .projectRecord ? try Data(contentsOf: recordURL) : nil
        let entries = try manager.contentsOfDirectory(atPath: folder.path).sorted()
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let selected = selection == .bundle ? bundle : loose
        let item = SidebarItem(title: selection == .bundle ? "A" : "A.fastq",
                               type: selection == .bundle ? .fastqBundle : .sequence, url: selected)
        harness.split.displayContent(for: item)
        let model = harness.split.inspectorController.viewModel.documentSectionViewModel
        let ready = await waitUntil(budget: .lookup) { model.fastqStatistics != nil }
        XCTAssertTrue(ready)
        XCTAssertEqual(harness.split.activeFASTQSourceURL?.standardizedFileURL, selected.standardizedFileURL)
        XCTAssertEqual(harness.split.viewerController.currentFASTQDatasetURL?.standardizedFileURL,
                       (selection == .bundle ? payload : loose).standardizedFileURL)
        XCTAssertEqual(model.fastqStatistics?.readCount, selection == .bundle ? 2 : 1)
        let inspector: InspectorViewController = harness.split.inspectorController
        let history = inspector.viewModel.provenanceSectionViewModel
        let settled = await waitUntil(budget: .lookup) { !history.isLoading }
        XCTAssertTrue(settled)
        XCTAssertEqual(history.currentItem?.url?.standardizedFileURL, selected.standardizedFileURL)
        XCTAssertEqual(history.currentItem?.sidebarType, item.type)
        XCTAssertEqual(history.currentItem?.displayName, item.title)
        XCTAssertEqual(history.currentItem?.contentMode, .fastq)
        if selection == .projectRecord {
            XCTAssertTrue(history.audit.checkedSelectedOutput)
            XCTAssertEqual(history.resolvedSidecarURL?.standardizedFileURL, recordURL.standardizedFileURL)
            XCTAssertNotNil(history.resolvedEnvelope)
            // A direct, warm display must restore the same record without a second sidebar notice.
            inspector.clearSelection()
            harness.split.displayContent(for: item)
            XCTAssertNil(harness.split.fastqLoadTask)
            await harness.split.fastqQualityCheckTask?.value
            let returned = await waitUntil(budget: .lookup) { !history.isLoading }
            XCTAssertTrue(returned)
            XCTAssertEqual(history.currentItem?.url?.standardizedFileURL, loose.standardizedFileURL)
            XCTAssertEqual(history.currentItem?.sidebarType, .sequence)
            XCTAssertEqual(history.resolvedSidecarURL?.standardizedFileURL, recordURL.standardizedFileURL)
            XCTAssertTrue(history.audit.checkedSelectedOutput)
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), entries)
        XCTAssertEqual(try? Data(contentsOf: loose), one)
        XCTAssertEqual(try Data(contentsOf: other), three)
        if let originalMetadata {
            XCTAssertEqual(try Data(contentsOf: metadataURL), originalMetadata)
        }
        XCTAssertEqual(try? Data(contentsOf: recordURL), original)
        if selection == .projectRecord {
            XCTAssertEqual(ProvenanceRecorder.findProvenanceReading(for: loose)?.sidecarURL, recordURL)
        }
        if selection == .bundle {
            XCTAssertEqual(try Data(contentsOf: payload), two)
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: bundle.path), ["reads.fastq"])
        }
    }
}

extension FASTQFileSelectionTests {
    func testColdStandaloneSelectionRetainsVerifiedAndStaleInspectorHistory() async throws {
        isolateAlignmentPaneDefaults()
        let root = try TestTempDirectory.make(prefix: "StandaloneInspector")
        let defaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer {
            defaults.restore()
            TestTempDirectory.cleanup(root)
        }
        let folder = root.resolvingSymlinksInPath().appendingPathComponent("Practice.lungfish/Exports", isDirectory: true)
        let a = folder.appendingPathComponent("A.fastq")
        let b = folder.appendingPathComponent("B.fastq")
        let bundle = folder.appendingPathComponent("Control.\(FASTQBundle.directoryExtension)", isDirectory: true)
        let reads = bundle.appendingPathComponent("reads.fastq")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let first = Data("@S1\nAAAA\n+\nIIII\n".utf8)
        let second = Data("@S2\nTTTT\n+\nIIII\n".utf8)
        XCTAssertEqual(first.count, second.count)
        try first.write(to: a)
        try first.write(to: b)
        try (first + second).write(to: reads)
        let old = ProvenanceRecorder.fileSidecarURL(for: a)
        let good = ProvenanceRecorder.fileSidecarURL(for: b)
        let control = bundle.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        var originals: [URL: Data] = [:]
        for (file, sidecar, name) in [(a, old, "former-A"), (b, good, "current-B"), (reads, control, "bundle-control")] {
            let output = try ProvenanceFileDescriptor.file(url: file, format: .fastq, role: .output)
            var record = ProvenanceEnvelope.fixture(
                workflowName: name, argv: ["fixture-extract", "--sample", name],
                inputPath: root.appendingPathComponent("input.fastq").path
            )
            record.files = record.files.filter { $0.role != .output } + [output]
            record.output = output
            record.outputs = [output]
            record.steps[0].outputs = [output]
            record.signatures = []
            let bytes = try ProvenanceJSON.encoder.encode(record)
            try bytes.write(to: sidecar, options: .withoutOverwriting)
            originals[sidecar] = bytes
        }
        try second.write(to: a, options: .atomic)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let split = harness.split
        let sidebar = try XCTUnwrap(split.sidebarController)
        let inspector = split.inspectorController.viewModel
        let history = inspector.provenanceSectionViewModel
        sidebar.rootItems = [
            SidebarItem(title: "B.fastq", type: .sequence, url: b),
            SidebarItem(title: "A.fastq", type: .sequence, url: a),
            SidebarItem(title: "Control", type: .fastqBundle, url: bundle),
        ]
        sidebar.outlineView.reloadData()

        // Each real row change posts the selection, then the split's debounce displays the payload.
        // Never repair the target in the test. A cleared model must fail even if it hides the stale command.
        for (index, selected) in [b, a, b, bundle].enumerated() {
            let step = "step \(index + 1) \(selected.lastPathComponent)"
            let payload = selected == bundle ? reads : selected
            let sidecar = selected == bundle ? control : (selected == b ? good : old)
            XCTAssertEqual(ProvenanceRecorder.findProvenanceReading(for: selected)?.sidecarURL.standardizedFileURL,
                           sidecar.standardizedFileURL, step)
            guard sidebar.selectItem(forURL: selected, explicit: true) else { return XCTFail("No row for \(step)") }
            XCTAssertEqual(history.currentItem?.url?.standardizedFileURL, selected.standardizedFileURL, "before display \(step)")
            let ready = await waitUntil(budget: .lookup) {
                split.activeFASTQSourceURL?.standardizedFileURL == selected.standardizedFileURL
                    && split.viewerController.currentFASTQDatasetURL?.standardizedFileURL == payload.standardizedFileURL
                    && inspector.documentSectionViewModel.fastqStatistics?.readCount == (selected == bundle ? 2 : 1)
                    && split.fastqLoadTask == nil && !history.isLoading
            }
            guard ready else { return XCTFail("Viewer or lookup did not settle for \(step)") }
            XCTAssertEqual(history.currentItem?.url?.standardizedFileURL, selected.standardizedFileURL, "after display \(step)")
            XCTAssertTrue(history.shouldShowTab, step)
            if selected == a {
                XCTAssertEqual(history.audit.status, .stale, step)
                XCTAssertTrue(history.audit.isBlocking, step)
                XCTAssertEqual(history.summary.statusLabel, "Stale record", step)
                XCTAssertFalse(history.warnings.isEmpty, step)
                XCTAssertNil(history.resolvedEnvelope, step)
                XCTAssertNil(history.resolvedSidecarURL, step)
                XCTAssertTrue(history.lineageRuns.isEmpty, step)
                XCTAssertFalse(history.copyableText.contains("fixture-extract"), step)
            } else {
                XCTAssertEqual(history.audit.status, .present, step)
                XCTAssertEqual(history.resolvedSidecarURL?.standardizedFileURL, sidecar.standardizedFileURL, step)
                XCTAssertEqual(history.summary.workflowName, selected == b ? "current-B" : "bundle-control", step)
                XCTAssertNotNil(history.resolvedEnvelope, step)
                XCTAssertFalse(history.lineageRuns.isEmpty, step)
                if selected == b { XCTAssertTrue(history.audit.checkedSelectedOutput, step) }
            }
        }
        for (url, bytes) in originals { XCTAssertEqual(try Data(contentsOf: url), bytes) }
        XCTAssertEqual(try Data(contentsOf: a), second)
        XCTAssertEqual(try Data(contentsOf: b), first)
        XCTAssertEqual(try Data(contentsOf: reads), first + second)
    }
}

extension FASTQFileSelectionTests {
    @MainActor
    private final class ReenterOnFASTQDisplay: NSObject {
        let reenter: @MainActor () -> Void
        private(set) var calls = 0

        init(_ reenter: @escaping @MainActor () -> Void) {
            self.reenter = reenter
            super.init()
        }

        @objc func loaded(_ note: Notification) {
            calls += 1
            if calls == 1 { reenter() }
        }
    }

    func testSecondRequestForSameRowDuringCachedShowOwnsTheInspector() async throws {
        isolateAlignmentPaneDefaults()
        let root = try TestTempDirectory.make(prefix: "SameRowFASTQ")
        let defaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer {
            defaults.restore()
            TestTempDirectory.cleanup(root)
        }
        let file = root.resolvingSymlinksInPath().appendingPathComponent("Only.fastq")
        try Data("@one\nAAAA\n+\nIIII\n".utf8).write(to: file)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let split = harness.split
        let item = SidebarItem(title: file.lastPathComponent, type: .sequence, url: file)
        let row = split.contentSelectionIdentity(for: item)
        let history = split.inspectorController.viewModel.provenanceSectionViewModel
        split.displayContent(for: item)
        let coldReady = await waitUntil(budget: .lookup) {
            split.viewerController.currentFASTQDatasetURL?.standardizedFileURL == file
                && split.fastqLoadTask == nil && !history.isLoading
        }
        guard coldReady else { return XCTFail("Initial dashboard did not settle") }
        XCTAssertEqual(history.currentItem?.url?.standardizedFileURL, file)

        // Reenter synchronously during the warm display post. Only the display token
        // changes. The source URL, FASTQ generation and both row identities still match.
        var generationAtPost: Int?
        let probe = ReenterOnFASTQDisplay {
            generationAtPost = split.fastqLoadGeneration
            split.beginDisplayRequest(identity: row)
            split.clearInspectorKeepingRowIdentity()
        }
        let center = NotificationCenter.default
        center.addObserver(probe, selector: #selector(ReenterOnFASTQDisplay.loaded(_:)),
                           name: .fastqDatasetLoaded, object: split.viewerController)
        defer { center.removeObserver(probe) }
        split.displayContent(for: item)
        XCTAssertEqual(probe.calls, 1, "The cached display must post synchronously")
        XCTAssertNil(split.fastqLoadTask)
        XCTAssertEqual(generationAtPost, split.fastqLoadGeneration)
        XCTAssertEqual(split.activeFASTQSourceURL?.standardizedFileURL, file)
        XCTAssertEqual(split.activeContentSelectionIdentity, row)
        XCTAssertEqual(split.inspectorController.activeContentSelectionIdentity, row)
        XCTAssertNil(history.currentItem, "The outgoing show reinstated history over a newer same-row request")
        let quality = try XCTUnwrap(split.fastqQualityCheckTask)
        await quality.value
        XCTAssertNil(history.currentItem, "A late quality update reinstated the superseded history")
    }
}
