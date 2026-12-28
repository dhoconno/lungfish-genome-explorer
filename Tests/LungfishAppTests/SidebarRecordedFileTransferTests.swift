// SidebarRecordedFileTransferTests.swift - Loose exports keep the right sample through the sidebar's file routes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishTestSupport
@testable import LungfishWorkflow

@MainActor
final class SidebarRecordedFileTransferTests: XCTestCase {
    private var root: URL!
    private var project: URL!
    private var files: URL!
    private var other: URL!
    private var environment: ProcessEnvironmentOverride?

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "SidebarRecordedFiles")
        project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        files = project.appendingPathComponent("Exports", isDirectory: true)
        other = project.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        environment = ProcessEnvironmentOverride(set: [:], unset: [
            ProvenanceSigningConfiguration.signingKeyEnvironmentKey, ProvenanceSigningConfiguration.signingKeyFileEnvironmentKey,
        ])
    }

    override func tearDown() {
        environment?.restore()
        if let root { TestTempDirectory.cleanup(root) }
    }

    func testRenameThenReusePreservesBothSamplesAndBothDigests() throws {
        let a = files.appendingPathComponent("A.fastq")
        let b = files.appendingPathComponent("B.fastq")
        let archive = files.appendingPathComponent("archive.fastq")
        let first = try export("S1", to: a)
        let second = try export("S2", to: b)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(first.bytes, second.bytes)
        XCTAssertEqual(first.bytes.count, second.bytes.count)
        try transfer(.rename, from: a, to: archive)
        try check(first, at: archive)
        try check(second, at: b)
        try transfer(.rename, from: b, to: a)
        try check(second, at: a)
        try check(first, at: archive)
    }

    func testTwoMovesOfTheSameNameAcrossFoldersWithPortableRenameFallback() throws {
        let a = files.appendingPathComponent("reads.fastq")
        let b = other.appendingPathComponent("reads.fastq")
        let archive = project.appendingPathComponent("reads.fastq")
        let first = try export("S1", to: a)
        let second = try export("S2", to: b)
        try PortableRename.simulatingUnsupportedFlags {
            try transfer(.move, from: a, to: archive)
            try transfer(.move, from: b, to: a)
        }
        try check(second, at: a)
        try check(first, at: archive)
    }

    func testCopyPreservesTheOriginalAndDoesNotInventCLIReplay() throws {
        let a = files.appendingPathComponent("A.fastq")
        let b = other.appendingPathComponent("A copy.fastq")
        let first = try export("S1", to: a, allowlist: true)
        let before = try snapshot(a)
        try transfer(.copy, from: a, to: b)
        XCTAssertEqual(try snapshot(a), before)
        try check(first, at: a)
        try check(first, at: b)
    }

    func testOccupiedPayloadOrAnyOrphanCompanionBlocksEvenAnUnrecordedSource() throws {
        let a = files.appendingPathComponent("A.fastq")
        let plain = files.appendingPathComponent("plain.fastq")
        let b = other.appendingPathComponent("A.fastq")
        _ = try export("S1", to: a)
        try Data("plain".utf8).write(to: plain)
        let before = try snapshot(a)
        let occupied = Data("belongs to another owner".utf8)
        for collision in [b] + ProvenancePublicationArtifacts.fileSidecarArtifacts(for: b) {
            try occupied.write(to: collision, options: .withoutOverwriting)
            for source in [a, plain] {
                for action in [SidebarFileTransfer.Action.move, .copy, .rename] {
                    var batch = SidebarRecordedTransfers(action)
                    XCTAssertThrowsError(try batch.enqueueIfRecorded(from: source, to: b)) {
                        XCTAssertEqual($0 as? SidebarFileTransferError, .occupied)
                    }
                    XCTAssertTrue(batch.requests.isEmpty)
                }
            }
            XCTAssertEqual(try Data(contentsOf: collision), occupied)
            XCTAssertEqual(try snapshot(a), before)
            XCTAssertEqual(try Data(contentsOf: plain), Data("plain".utf8))
            try FileManager.default.removeItem(at: collision)
        }
    }

    func testSignedSourceIsRefusedWithoutChangingAnyBytes() throws {
        let a = files.appendingPathComponent("A.fastq")
        let b = files.appendingPathComponent("B.fastq")
        _ = try export("S1", to: a)
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: a)
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: sidecar))
        let local = LocalProvenanceSigningProvider(privateKey: "sidebar-recorded-file-transfer-synthetic-key")
        try ProvenanceWriter(signingProvider: local).write(envelope, toSidecar: sidecar)
        let original = try snapshot(a)
        XCTAssertEqual(original.count, 4)
        for action in [SidebarFileTransfer.Action.rename, .move, .copy] {
            XCTAssertThrowsError(try transfer(action, from: a, to: b)) {
                XCTAssertEqual($0 as? SidebarFileTransferError, .signed)
                let report = SidebarFailureReports.rename("A.fastq", to: "B.fastq", $0)
                XCTAssertEqual(report.nextStep, SidebarFileTransferError.signed.nextStep)
            }
        }
        XCTAssertEqual(try snapshot(a), original)
        XCTAssertTrue(try snapshot(b).isEmpty)
    }

    func testSameSizeChangedFileAndBrokenRecordAreBothRefused() throws {
        let a = files.appendingPathComponent("A.fastq")
        let b = other.appendingPathComponent("A.fastq")
        let first = try export("S1", to: a)
        let changed = bytes("S2")
        XCTAssertEqual(changed.count, first.bytes.count)
        try changed.write(to: a)
        let mismatch = try snapshot(a)
        XCTAssertThrowsError(try transfer(.move, from: a, to: b)) {
            XCTAssertEqual($0 as? SidebarFileTransferError, .changed)
        }
        XCTAssertEqual(try snapshot(a), mismatch)
        try first.bytes.write(to: a)
        try Data("{}".utf8).write(to: ProvenanceRecorder.fileSidecarURL(for: a))
        let broken = try snapshot(a)
        XCTAssertThrowsError(try transfer(.copy, from: a, to: b)) {
            XCTAssertEqual($0 as? SidebarFileTransferError, .ambiguous)
        }
        XCTAssertEqual(try snapshot(a), broken)
        XCTAssertTrue(try snapshot(b).isEmpty)
    }

    func testASecondRecordForTheOriginalNameRollsBackBothRecordMoves() throws {
        let a = files.appendingPathComponent("A.fastq")
        let b = files.appendingPathComponent("B.fastq")
        let first = try export("S1", to: a)
        let original = try snapshot(a)
        let shared = files.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let copy = try Data(contentsOf: ProvenanceRecorder.fileSidecarURL(for: a))
        try copy.write(to: shared, options: .withoutOverwriting)
        // Only once the adjacent record is held aside does the inspector see the competing folder record.
        XCTAssertThrowsError(try transfer(.rename, from: a, to: b)) {
            XCTAssertEqual($0 as? SidebarFileTransferError, .ambiguous)
        }
        XCTAssertEqual(try Data(contentsOf: shared), copy)
        XCTAssertEqual(try snapshot(a), original)
        XCTAssertTrue(try snapshot(b).isEmpty)
        try check(first, at: a)
    }

    func testLateCollisionAfterStagingIsNeverOverwritten() throws {
        let a = files.appendingPathComponent("A.fastq")
        let b = other.appendingPathComponent("A.fastq")
        let first = try export("S1", to: a)
        let prepared = try XCTUnwrap(SidebarFileTransfer(.move, from: a, to: b)).prepare()
        defer { prepared.discard() }
        let second = try export("S2", to: b)
        let original = try snapshot(a)
        let arrived = try snapshot(b)
        XCTAssertThrowsError(try prepared.publish()) { XCTAssertEqual($0 as? SidebarFileTransferError, .occupied) }
        XCTAssertEqual(try snapshot(a), original)
        XCTAssertEqual(try snapshot(b), arrived)
        try check(first, at: a)
        try check(second, at: b)
    }

    func testBareFilesAndBundlesKeepTheirSynchronousPath() throws {
        let file = files.appendingPathComponent("a.fastq")
        let bundle = files.appendingPathComponent("reads.lungfishfastq", isDirectory: true)
        try bytes("S1").write(to: file)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
        var batch = SidebarRecordedTransfers(.copy)
        let sources: [URL] = [file, files, bundle]
        for source in sources {
            XCTAssertFalse(try batch.enqueueIfRecorded(from: source, to: other.appendingPathComponent(source.lastPathComponent)))
        }
        XCTAssertTrue(batch.requests.isEmpty)
    }

    private struct Expected {
        let id: UUID
        let sample: String
        let bytes: Data
        let replayTool: String
    }

    private func bytes(_ sample: String) -> Data { Data("@synthetic-\(sample)\nNNNN\n+\n!!!!\n".utf8) }

    private func export(_ sample: String, to url: URL, allowlist: Bool = false) throws -> Expected {
        let source = project.appendingPathComponent("\(sample).fastq")
        let data = bytes(sample)
        try data.write(to: source, options: .withoutOverwriting)
        let row = ClassifierRowSelector(sampleId: sample, accessions: [], taxIds: [42],
                                        readNameAllowlist: allowlist ? ["synthetic-\(sample)"] : nil)
        let context = TaxonomyReadExtractionAction.Context(tool: .kraken2, resultPath: project,
                                                          selections: [row], suggestedName: sample)
        let options = TaxonomyReadExtractionAction.optionsByRecordingFileProvenanceForTesting(
            ExtractionOptions(format: .fastq, includeUnmappedMates: false), context: context, destination: .file(url)
        )
        let provenance = try XCTUnwrap(options.fileProvenance).mergingResolved([
            "outputPath": .file(url), "outputFormat": .string(options.format.rawValue),
            "readCount": .integer(1), "sourceCount": .integer(1),
        ])
        let request = ScientificFileExportProvenance.Request(
            workflowName: provenance.workflowName, toolName: provenance.toolName, toolKind: "gui",
            sourceURLs: [source], outputURL: url, outputFormat: options.format.fileFormat,
            argv: provenance.argv, durableReplayArgv: provenance.durableReplayArgv,
            explicitOptions: provenance.explicitOptions, defaults: provenance.defaults,
            resolved: provenance.resolved, startedAt: Date(), completedAt: Date()
        )
        try ClassifierReadResolver.publishStandaloneFile(from: source, to: url, provenance: request)
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: url)
        let written = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: sidecar))
        let expected = Expected(id: written.id, sample: sample, bytes: data,
                                replayTool: allowlist ? LungfishAppIdentity.recordedToolName : CLICommandIdentity.executableName)
        try check(expected, at: url)
        return expected
    }

    private func snapshot(_ url: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for file in [url] + ProvenancePublicationArtifacts.fileSidecarArtifacts(for: url)
            where FileManager.default.fileExists(atPath: file.path) {
            result[file.lastPathComponent] = try Data(contentsOf: file)
        }
        return result
    }

    private func transfer(_ action: SidebarFileTransfer.Action, from source: URL, to destination: URL) throws {
        var batch = SidebarRecordedTransfers(action)
        guard try batch.enqueueIfRecorded(from: source, to: destination) else {
            return XCTFail("Recorded file took the plain file path")
        }
        let prepared = try XCTUnwrap(batch.requests.first).prepare()
        defer { prepared.discard() }
        try prepared.publish()
        if action != .copy { XCTAssertTrue(try snapshot(source).isEmpty) }
    }

    private func check(_ expected: Expected, at url: URL) throws {
        let data = try Data(contentsOf: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(data, expected.bytes)
        let lookup = try XCTUnwrap(ProvenanceRecorder.findProvenanceReading(for: url))
        XCTAssertEqual(lookup.sidecarURL.standardizedFileURL, ProvenanceRecorder.fileSidecarURL(for: url).standardizedFileURL)
        let record = lookup.reading.envelope
        XCTAssertEqual(record.id, expected.id)
        let selectors = try XCTUnwrap(record.options.explicit["selections"]?.arrayValue)
        XCTAssertEqual(selectors.count, 1)
        let selector = try XCTUnwrap(selectors.first?.dictionaryValue)
        XCTAssertEqual(selector["sample"]?.stringValue, expected.sample)
        XCTAssertEqual(selector["taxIds"]?.arrayValue?.compactMap(\.integerValue), [42])
        XCTAssertEqual(record.durableReplayArgv?.first, expected.replayTool)
        XCTAssertEqual(record.durableReplayArgv?.last, url.standardizedFileURL.path)
        XCTAssertEqual(record.outputs.count, 1)
        XCTAssertEqual(record.steps.count, 1)
        let primary = try XCTUnwrap(record.output)
        let outputs = [primary] + record.outputs + record.steps.flatMap(\.outputs) + record.files.filter { $0.role == .output }
        for output in outputs {
            XCTAssertEqual(output.path, url.standardizedFileURL.path)
            XCTAssertEqual(output.checksumSHA256, digest)
            XCTAssertEqual(output.fileSize, UInt64(data.count))
        }
    }
}
