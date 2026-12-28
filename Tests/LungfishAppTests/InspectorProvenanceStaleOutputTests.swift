// InspectorProvenanceStaleOutputTests.swift - A selected file can outlive or replace its recorded output
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

#if DEBUG
@MainActor
final class InspectorProvenanceStaleOutputTests: XCTestCase {
    private let first = Data("@S1\nAAAA\n+\n!!!!\n".utf8)
    private let second = Data("@S2\nTTTT\n+\n!!!!\n".utf8)

    private func scratch() throws -> URL {
        let root = try TestTempDirectory.make(prefix: "InspectorOutput")
        addTeardownBlock { TestTempDirectory.cleanup(root) }
        return root
    }

    private func item(_ file: URL) -> ProvenanceInspectableItem {
        ProvenanceInspectableItem(url: file, sidebarType: .sequence, contentMode: .fastq,
                                  displayName: file.lastPathComponent)
    }

    private func record(
        _ files: [URL], at sidecar: URL, missingDigest: Bool = false, syntheticLargeFile: Bool = false
    ) throws {
        var envelope = ProvenanceEnvelope.fixture(
            workflowName: "old-sample", argv: ["fixture-extract", "--sample", "old-sample"],
            inputPath: sidecar.deletingLastPathComponent().appendingPathComponent("input.fastq").path
        )
        let descriptors = try files.map { file -> ProvenanceFileDescriptor in
            if missingDigest || syntheticLargeFile {
                return ProvenanceFileDescriptor(
                    path: file.path, checksumSHA256: missingDigest ? nil : String(repeating: "a", count: 64),
                    fileSize: try ProvenanceFileHasher.fileSize(of: file), format: .fastq, role: .output
                )
            }
            return try ProvenanceFileDescriptor.file(url: file, format: .fastq, role: .output)
        }
        envelope.files = envelope.files.filter { $0.role != .output } + descriptors
        envelope.output = descriptors.first
        envelope.outputs = descriptors
        envelope.steps[0].outputs = descriptors
        envelope.signatures = []
        try ProvenanceJSON.encoder.encode(envelope).write(to: sidecar)
    }

    private func finish(_ model: ProvenanceInspectorViewModel) async {
        let ready = await waitUntil(budget: .lookup) { !model.isLoading }
        XCTAssertTrue(ready)
    }

    private func assertWithheld(_ model: ProvenanceInspectorViewModel) {
        XCTAssertTrue(model.shouldShowTab)
        XCTAssertNil(model.resolvedEnvelope)
        XCTAssertNil(model.resolvedSidecarURL)
        XCTAssertNil(model.summary.runID)
        XCTAssertNil(model.summary.runStatus)
        XCTAssertNotEqual(model.summary.workflowName, "old-sample")
        XCTAssertTrue(model.lineageRuns.isEmpty)
        XCTAssertTrue(model.fileRows.isEmpty)
        XCTAssertTrue(model.optionRows.isEmpty)
        XCTAssertTrue(model.runtimeRows.isEmpty)
        XCTAssertTrue(model.rawJSON.isEmpty)
        XCTAssertEqual(model.rawJSONSource, .none)
        XCTAssertFalse(model.copyableText.contains("old-sample"))
        XCTAssertFalse(model.copyableText.contains("fixture-extract"))
        XCTAssertFalse(model.warnings.isEmpty)
        var exported = false
        model.onExportRequested = { _ in exported = true }
        for format in ProvenanceExportFormat.allCases { model.export(format: format) }
        XCTAssertFalse(exported)
    }

    func testSamePathReloadWithEqualLengthReplacementWithholdsCommandsAndExport() async throws {
        let file = try scratch().appendingPathComponent("reads.fastq")
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
        XCTAssertEqual(first.count, second.count)
        try first.write(to: file)
        try record([file], at: sidecar)
        let original = try Data(contentsOf: sidecar)
        let model = ProvenanceInspectorViewModel()
        let selection = item(file)
        model.load(item: selection)
        await finish(model)
        XCTAssertEqual(model.audit.status, .present)
        XCTAssertEqual(model.summary.workflowName, "old-sample")
        XCTAssertFalse(model.lineageRuns.isEmpty)
        var exports = 0
        model.onExportRequested = { _ in exports += 1 }
        model.export(format: .shell)
        XCTAssertEqual(exports, 1)

        try second.write(to: file)
        model.load(item: selection, clearWhenUnavailable: true)
        XCTAssertNil(model.resolvedEnvelope)
        await finish(model)
        XCTAssertEqual(model.currentItem, selection)
        XCTAssertEqual(model.audit.status, .stale)
        XCTAssertEqual(model.summary.statusLabel, "Stale record")
        XCTAssertTrue(model.audit.isBlocking)
        assertWithheld(model)
        XCTAssertEqual(try Data(contentsOf: file), second)
        XCTAssertEqual(try Data(contentsOf: sidecar), original)
    }

    func testFolderRecordChecksTheSelectedSecondOutputAndSkipsTheDirectory() async throws {
        let root = try scratch()
        let a = root.appendingPathComponent("a.fastq")
        let b = root.appendingPathComponent("b.fastq")
        try first.write(to: a)
        try second.write(to: b)
        let recordURL = root.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        try record([a, b], at: recordURL)
        let model = ProvenanceInspectorViewModel()
        model.load(item: item(b))
        await finish(model)
        XCTAssertEqual(model.audit.status, .present)
        XCTAssertEqual(model.resolvedSidecarURL?.standardizedFileURL, recordURL.standardizedFileURL)
        XCTAssertNotNil(model.resolvedEnvelope)
        try first.write(to: b)
        model.load(item: item(b))
        await finish(model)
        XCTAssertEqual(model.audit.status, .stale, "matching the first file cannot excuse replacing the second")
        assertWithheld(model)

        let reading = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        XCTAssertNil(try ProvenanceInspectorViewModel.verifySelectedOutput(
            at: recordURL, record: recordURL, reading: reading))
        let unrelated = root.appendingPathComponent("unrelated.fastq")
        try second.write(to: unrelated)
        XCTAssertNil(try ProvenanceInspectorViewModel.verifySelectedOutput(
            at: unrelated, record: recordURL, reading: reading))
        model.load(item: ProvenanceInspectableItem(url: root, sidebarType: .folder, contentMode: .empty,
                                                   displayName: "History"))
        await finish(model)
        XCTAssertNotNil(model.resolvedEnvelope)
        XCTAssertFalse(model.audit.checkedSelectedOutput)
    }

    func testMissingDigestPreservesTheAuditAndCannotReplay() async throws {
        let file = try scratch().appendingPathComponent("reads.fastq")
        try first.write(to: file)
        try record([file], at: ProvenanceRecorder.fileSidecarURL(for: file), missingDigest: true)
        let selection = item(file)
        let baseline = ProvenanceCoverageMonitor().audit(selection)
        XCTAssertTrue(baseline.messages.contains { $0.hasPrefix("Missing checksum or size") })
        let model = ProvenanceInspectorViewModel()
        model.load(item: selection, clearWhenUnavailable: true)
        await finish(model)
        XCTAssertEqual(model.audit.status, .unverified)
        XCTAssertEqual(Array(model.audit.messages.dropFirst()), baseline.messages)
        XCTAssertEqual(model.audit.requirement, baseline.requirement)
        XCTAssertEqual(model.audit.sidecarURL, baseline.sidecarURL)
        XCTAssertTrue(model.warnings.contains { $0.title == "File metadata incomplete" })
        assertWithheld(model)
    }

    func testLargeOutputIsUnverifiedAndDoesNotStartHashing() async throws {
        let file = try scratch().appendingPathComponent("large.fastq")
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
        try first.write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: ProvenanceInspectorViewModel.maximumVerificationFileSize + 1)
        try record([file], at: sidecar, syntheticLargeFile: true)
        let reading = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: sidecar))
        try ProvenanceFileHasher.$readObserver.withValue({ _ in XCTFail("Unexpected navigation hash") }) {
            XCTAssertThrowsError(try ProvenanceInspectorViewModel.verifySelectedOutput(
                at: file, record: sidecar, reading: reading
            ))
        }
        let model = ProvenanceInspectorViewModel()
        model.load(item: item(file))
        await finish(model)
        XCTAssertEqual(model.audit.status, .unverified)
        XCTAssertEqual(model.summary.statusLabel, "File not verified")
        XCTAssertTrue(model.warnings.contains { $0.message.contains("256 MiB") })
        assertWithheld(model)
    }

    func testSizeMismatchAndReadFailureKeepTheExistingAuditDetails() throws {
        let file = try scratch().appendingPathComponent("reads.fastq")
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
        try first.write(to: file)
        try record([file], at: sidecar)
        let reading = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: sidecar))
        try (first + second).write(to: file)
        let original = ProvenanceAuditResult(
            status: .legacy, requirement: .required("Reads"), sidecarURL: sidecar,
            messages: [ProvenanceRecordShapeRule.olderRecordFormatMessage], isOlderRecordFormat: true
        )
        XCTAssertThrowsError(try ProvenanceInspectorViewModel.verifySelectedOutput(
            at: file, record: sidecar, reading: reading
        )) { error in
            let blocked = ProvenanceInspectorViewModel.withheldOutput(original, reason: error)
            XCTAssertEqual(blocked.audit.status, .stale)
            XCTAssertEqual(Array(blocked.audit.messages.dropFirst()), original.messages)
            XCTAssertTrue(blocked.audit.isOlderRecordFormat)
            XCTAssertNil(blocked.resolvedEnvelope)
        }
        let failed = ProvenanceInspectorViewModel.withheldOutput(
            original, reason: CocoaError(.fileReadNoPermission)
        )
        XCTAssertEqual(failed.audit.status, .unverified)
        XCTAssertNil(failed.resolvedEnvelope)
        XCTAssertEqual(Array(failed.audit.messages.dropFirst()), original.messages)
    }

    func testRecordChangeAndMissingPayloadCannotReuseSuccessfulProof() async throws {
        let file = try scratch().appendingPathComponent("reads.fastq")
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
        try first.write(to: file)
        try record([file], at: sidecar)
        let reading = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: sidecar))
        let proof = try XCTUnwrap(ProvenanceInspectorViewModel.verifySelectedOutput(
            at: file, record: sidecar, reading: reading))
        XCTAssertTrue(proof.stillMatches(file, record: sidecar))
        try record([file], at: sidecar, missingDigest: true)
        XCTAssertFalse(proof.stillMatches(file, record: sidecar))
        XCTAssertThrowsError(try ProvenanceInspectorViewModel.verifySelectedOutput(
            at: file, record: sidecar, reading: reading))
        try FileManager.default.removeItem(at: file)
        let model = ProvenanceInspectorViewModel()
        model.load(item: item(file))
        await finish(model)
        XCTAssertEqual(model.audit.status, .unverified)
        assertWithheld(model)
    }

    func testSupersededGenerationCannotReplaceNewSelectionOrAnnounceItsLineage() async throws {
        let root = try scratch()
        let old = root.appendingPathComponent("old.fastq")
        let current = root.appendingPathComponent("current.fastq")
        try first.write(to: old)
        try record([old], at: ProvenanceRecorder.fileSidecarURL(for: old))
        try second.write(to: old)
        try second.write(to: current)
        try record([current], at: ProvenanceRecorder.fileSidecarURL(for: current))
        let gate = PendingSelection()
        let (stream, release) = AsyncStream<Void>.makeStream()
        let saved = ProvenanceInspectorViewModel.loadFetchGate
        defer {
            release.finish()
            ProvenanceInspectorViewModel.loadFetchGate = saved
        }
        ProvenanceInspectorViewModel.loadFetchGate = {
            await gate.enter()
            for await _ in stream {}
        }
        var ready = 0
        let model = ProvenanceInspectorViewModel()
        model.onLineageReady = { ready += 1 }
        model.load(item: item(old))
        let previous = try XCTUnwrap(model.lookupTask)
        let started = await waitUntil(budget: .lookup) { await gate.entered }
        XCTAssertTrue(started)
        ProvenanceInspectorViewModel.loadFetchGate = saved
        model.load(item: item(current))
        release.finish()
        let outcome = await previous.value
        XCTAssertNil(outcome)
        await finish(model)
        XCTAssertEqual(model.currentItem, item(current))
        XCTAssertEqual(model.audit.status, .present)
        XCTAssertNotNil(model.resolvedEnvelope)
        XCTAssertEqual(ready, 1)
    }
}

private actor PendingSelection {
    private(set) var entered = false
    func enter() { entered = true }
}
#endif
