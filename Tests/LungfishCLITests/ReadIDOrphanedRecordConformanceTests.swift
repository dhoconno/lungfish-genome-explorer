// ReadIDOrphanedRecordConformanceTests.swift - A missing FASTQ does not free its signed history
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI
import LungfishTestSupport
import LungfishWorkflow

final class ReadIDOrphanedRecordConformanceTests: XCTestCase {
    /// Requires the managed SeqKit executable. Missing prerequisites must fail the positive control.
    func testDerivedFASTQNameCannotReplaceAnOrphanedSignedRecord() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment[ProvenanceSigningConfiguration.signingKeyEnvironmentKey] == nil,
              environment[ProvenanceSigningConfiguration.signingKeyFileEnvironmentKey] == nil else {
            return XCTFail("Use a dedicated process with both signing overrides unset")
        }
        let root = try TestTempDirectory.make(prefix: "OrphanedReadID")
        defer { TestTempDirectory.cleanup(root) }
        let fm = FileManager.default
        let source = root.appendingPathComponent("source.fastq")
        try Data("@probe-1\nNNNN\n+\n!!!!\n@probe-2\nNNNN\n+\n!!!!\n".utf8).write(to: source)
        let folder = root.appendingPathComponent("Shared", isDirectory: true)
        let requested = folder.appendingPathComponent("x.fastq")
        let actual = folder.appendingPathComponent("x.fastq.gz")
        func extract(_ id: String, to output: URL) async throws -> ExtractReadsOutcome {
            let ids = root.appendingPathComponent(id + ".txt")
            try Data((id + "\n").utf8).write(to: ids)
            let command = try ExtractReadsSubcommand.parse([
                "--by-id", "--source", source.path, "--ids", ids.path, "--output", output.path, "--quiet",
            ])
            return try await command.extract()
        }

        let control = try await extract("probe-1", to: requested)
        XCTAssertEqual(control.readCount, 1)
        XCTAssertEqual(control.outputs, [actual.path])
        let record = ProvenanceRecorder.fileSidecarURL(for: actual)
        let original = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: record))
        XCTAssertEqual(original.output?.checksumSHA256, try ProvenanceFileHasher.sha256(of: actual))
        let provider = LocalProvenanceSigningProvider(privateKey: "throwaway-read-id-probe")
        try ProvenanceWriter(signingProvider: provider).write(original, toSidecar: record)
        _ = try ProvenanceSignatureVerifier.verify(provenanceURL: record)
        let artifacts = ProvenancePublicationArtifacts.fileSidecarArtifacts(for: actual)
        let before = try artifacts.map { try ProvenanceFileHasher.sha256(of: $0) }
        XCTAssertEqual(before.count, 3)

        // Keep only the actual focused record and signing pair at the destination.
        let parent = folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        if fm.fileExists(atPath: parent.path) {
            try fm.moveItem(at: parent, to: root.appendingPathComponent("parked-history"))
        }
        try fm.removeItem(at: actual)
        XCTAssertFalse(fm.fileExists(atPath: requested.path))
        XCTAssertFalse(fm.fileExists(atPath: actual.path))
        do {
            _ = try await extract("probe-2", to: requested)
            XCTFail("The second read-ID extraction accepted a name with signed history")
        } catch let refusal as ExtractReadsRefusal {
            XCTAssertFalse(refusal.message.isEmpty)
        } catch CLIError.validationFailed(let reasons) {
            XCTAssertFalse(reasons.isEmpty)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            // A writer may expose the underlying no-replacement error directly.
        } catch {
            XCTFail("Unexpected error instead of a collision refusal: \(type(of: error))")
        }
        XCTAssertFalse(fm.fileExists(atPath: actual.path), "The derived payload was published")
        XCTAssertFalse(fm.fileExists(atPath: parent.path), "A new directory record leaked")
        for (file, digest) in zip(artifacts, before) {
            XCTAssertEqual(try? ProvenanceFileHasher.sha256(of: file), digest, file.lastPathComponent)
        }
        _ = try ProvenanceSignatureVerifier.verify(provenanceURL: record)
    }
}
