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
        harness.split.displayContent(for: SidebarItem(title: "A.fastq", type: .sequence, url: reads))
        let model = harness.split.inspectorController.viewModel.documentSectionViewModel
        let ready = await waitUntil(budget: .lookup) { model.fastqStatistics != nil }
        XCTAssertTrue(ready)
        XCTAssertEqual(harness.split.activeFASTQSourceURL?.standardizedFileURL, reads.standardizedFileURL)
        XCTAssertEqual(model.fastqStatistics?.readCount, 1)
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
