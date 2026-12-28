// SharedExtractionDirectoryTests.swift - A loose output shares a folder with other runs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishCLI

final class SharedExtractionDirectoryTests: XCTestCase {
    private func record(
        in directory: URL, files: [String], cancelled: Bool = false, shared: Bool = true,
        payload: Data? = nil
    ) async throws -> ProvenanceEnvelope {
        let outputs = try files.map { name in
            let file = directory.appendingPathComponent(name)
            let data = payload ?? Data("@\(name)\nA\n+\nI\n".utf8)
            try data.write(to: file, options: .withoutOverwriting)
            return ProvenanceRecorder.fileRecord(url: file, role: .output)
        }
        return try await CLIProvenanceSupport.recordSingleStepRun(
            name: "lungfish extract reads", parameters: [:],
            toolName: "lungfish extract reads", toolVersion: "1",
            command: ["lungfish-cli", "extract", "reads", "-o", files.first ?? "unused.fastq"],
            inputs: [], outputs: outputs,
            exitCode: cancelled ? 130 : 0, wallTime: 1, stderr: cancelled ? "Cancelled" : nil,
            status: cancelled ? .cancelled : .completed, outputDirectory: directory,
            writeFileSidecars: !cancelled, sharedOutputDirectory: shared
        )
    }

    func testSignedFolderSurvivesNewFileAndEmptyAndCancelledRuns() async throws {
        let folder = try TestTempDirectory.make(prefix: "shared-signed")
        defer { TestTempDirectory.cleanup(folder) }
        let original = ProvenanceEnvelope.fixture(
            workflowName: "figure export", toolName: "fixture", argv: ["fixture", "figures"]
        )
        let canonical = try ProvenanceWriter(
            signingProvider: LocalProvenanceSigningProvider(privateKey: "synthetic-test-key")
        ).write(original, to: folder)
        let artifacts = ProvenancePublicationArtifacts.sidecarArtifacts(for: canonical)
        let initial = try artifacts.map { try Data(contentsOf: $0) }
        let run = try await record(in: folder, files: ["new.fastq"])
        let output = folder.appendingPathComponent("new.fastq")
        let found = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: output))
        XCTAssertEqual(found.sidecarURL, ProvenanceRecorder.fileSidecarURL(for: output))
        XCTAssertEqual(found.envelope.id, run.id)
        XCTAssertEqual(found.envelope.durableReplayArgv, run.argv)
        XCTAssertEqual(try artifacts.map { try Data(contentsOf: $0) }, initial)

        let zero = try await record(in: folder, files: ["empty.fastq"], payload: Data())
        let emptyFile = folder.appendingPathComponent("empty.fastq")
        let empty = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: emptyFile))
        XCTAssertEqual(empty.envelope.id, zero.id)
        XCTAssertEqual(empty.envelope.outputs.first?.fileSize, 0)

        // A completed run needs an output descriptor even when the file has zero bytes.
        do {
            _ = try await record(in: folder, files: [])
            XCTFail("A completed run claimed no output")
        } catch ProvenanceBuilderError.missingOutput(_) {
            XCTAssertEqual(try artifacts.map { try Data(contentsOf: $0) }, initial)
        }
        let cancelled = try await record(in: folder, files: [], cancelled: true)
        let recordURL = folder.appendingPathComponent(".lungfish-run-\(cancelled.id.uuidString).lungfish-provenance.json")
        let saved = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: recordURL))
        XCTAssertEqual(saved.status, .cancelled)
        XCTAssertEqual(saved.id, cancelled.id)
        XCTAssertTrue(saved.outputs.isEmpty)
        XCTAssertEqual(try artifacts.map { try Data(contentsOf: $0) }, initial)
        XCTAssertTrue(try ProvenanceSignatureVerifier.verify(provenanceURL: canonical).isValid)
    }

    func testFreshFolderKeepsItsFirstRecordAndPairedRunRemainsReplayable() async throws {
        let folder = try TestTempDirectory.make(prefix: "shared-pair")
        defer { TestTempDirectory.cleanup(folder) }
        let first = try await record(in: folder, files: ["one.fastq"])
        XCTAssertEqual(ProvenanceRecorder.loadEnvelope(from: folder)?.id, first.id)
        let names = ["first.fastq", "second.fastq"]
        let pair = try await record(in: folder, files: names)
        XCTAssertEqual(ProvenanceRecorder.loadEnvelope(from: folder)?.id, first.id)
        let recordURL = folder.appendingPathComponent(".lungfish-run-\(pair.id.uuidString).lungfish-provenance.json")
        let whole = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: recordURL))
        XCTAssertEqual(whole.outputs.count, 2)
        XCTAssertEqual(whole.durableReplayArgv, pair.argv)
        for name in names {
            let output = folder.appendingPathComponent(name)
            let focused = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: output))
            XCTAssertEqual(focused.sidecarURL, ProvenanceRecorder.fileSidecarURL(for: output))
            XCTAssertEqual(focused.envelope.id, pair.id)
            XCTAssertEqual(focused.envelope.outputs.count, 1)
        }
    }

    func testOrphanSigningFileReservesCanonicalSlot() async throws {
        let folder = try TestTempDirectory.make(prefix: "shared-partial")
        defer { TestTempDirectory.cleanup(folder) }
        let canonical = folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let marker = ProvenanceSigningConfiguration.publicKeyURL(for: canonical)
        let bytes = Data("existing companion".utf8)
        try bytes.write(to: marker)
        _ = try await record(in: folder, files: ["new.fastq"])
        XCTAssertEqual(try Data(contentsOf: marker), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: canonical.path))
        let output = folder.appendingPathComponent("new.fastq")
        XCTAssertNotNil(ProvenanceRecorder.loadEnvelope(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: output)))
    }

    func testLooseFileInsideBundleDoesNotRepublishItsRollup() async throws {
        let root = try TestTempDirectory.make(prefix: "shared-bundle")
        defer { TestTempDirectory.cleanup(root) }
        let bundle = root.appendingPathComponent("test.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let original = try await record(in: bundle, files: ["old.fastq"], shared: false)
        let rollup = bundle.appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName)
            .appendingPathComponent(ProvenanceWriter.bundleRollupFilename)
        let bytes = try Data(contentsOf: rollup)
        _ = try await record(in: bundle, files: ["new.fastq"])
        XCTAssertEqual(ProvenanceRecorder.loadEnvelope(from: bundle)?.id, original.id)
        XCTAssertEqual(try Data(contentsOf: rollup), bytes)
    }
}
