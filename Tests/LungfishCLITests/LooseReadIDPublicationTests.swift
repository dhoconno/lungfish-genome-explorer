// LooseReadIDPublicationTests.swift - A derived FASTQ name must be free together with all its records
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishCLI

final class LooseReadIDPublicationTests: XCTestCase {
    private var signedWriter: ProvenanceWriter {
        ProvenanceWriter(signingProvider: LocalProvenanceSigningProvider(privateKey: "synthetic-test-key"))
    }

    private func artifacts(_ file: URL) -> [URL] {
        [file] + ProvenancePublicationArtifacts.fileSidecarArtifacts(for: file)
    }

    private func stage(_ plan: LooseReadIDPublication) throws -> ReadExtractionResult {
        let files = plan.destinations.map { plan.stagingDirectory.appendingPathComponent($0.lastPathComponent) }
        for (index, file) in files.enumerated() {
            try Data("invented payload \(index)".utf8).write(to: file, options: .withoutOverwriting)
        }
        return try plan.finalResult(ReadExtractionResult(
            fastqURLs: files, readCount: files.count, pairedEnd: files.count == 2
        ))
    }

    private func envelope(_ plan: LooseReadIDPublication) throws -> ProvenanceEnvelope {
        let files = try plan.records().map { ProvenanceFileDescriptor(fileRecord: $0) }
        return ProvenanceEnvelope(
            workflowName: "example", toolName: "fixture", argv: ["fixture"],
            files: files, output: files.first, outputs: files, exitStatus: 0
        )
    }

    func testEveryOccupiedSlotIncludingOrphanSigningFilesRefusesBeforeLaunching() async throws {
        let folder = try TestTempDirectory.make(prefix: "by-id-reserved")
        defer { TestTempDirectory.cleanup(folder) }
        let request = folder.appendingPathComponent("sample @1.fastq")
        let file = folder.appendingPathComponent("sample_1.fastq.gz")
        // Even with no IDs file, we should get the derived-name refusal before runByReadID.
        let command = try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", folder.appendingPathComponent("absent.ids").path,
            "--source", folder.appendingPathComponent("absent.fastq").path, "-o", request.path
        ])
        for url in artifacts(file) {
            let bytes = Data("saved \(url.lastPathComponent)".utf8)
            try bytes.write(to: url, options: .withoutOverwriting)
            do {
                _ = try await command.extract()
                XCTFail("Expected a collision at \(url.lastPathComponent)")
            } catch let refusal as ExtractReadsRefusal {
                XCTAssertTrue(refusal.message.contains(url.lastPathComponent))
            }
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])
            try FileManager.default.removeItem(at: url)
        }
    }

    func testSignedSecondMateOnlyBlocksTheWholeGroupEvenWithoutPairing() async throws {
        let folder = try TestTempDirectory.make(prefix: "by-id-mate")
        defer { TestTempDirectory.cleanup(folder) }
        let second = folder.appendingPathComponent("x_R2.fastq.gz")
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: second)
        let original = ProvenanceEnvelope.fixture(workflowName: "first", toolName: "fixture", argv: ["fixture"])
        try signedWriter.write(original, toSidecar: sidecar)
        let reserved = ProvenancePublicationArtifacts.sidecarArtifacts(for: sidecar)
        let prior = try reserved.map { try Data(contentsOf: $0) }
        let command = try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", folder.appendingPathComponent("absent.ids").path, "--no-keep-read-pairs",
            "--source", folder.appendingPathComponent("one.fastq").path,
            "--source", folder.appendingPathComponent("two.fastq").path,
            "-o", folder.appendingPathComponent("x.fastq").path
        ])
        do {
            _ = try await command.extract()
            XCTFail("Expected an R2 refusal")
        } catch let refusal as ExtractReadsRefusal {
            XCTAssertTrue(refusal.message.contains(sidecar.lastPathComponent))
        }
        XCTAssertEqual(try reserved.map { try Data(contentsOf: $0) }, prior)
        XCTAssertTrue(try ProvenanceSignatureVerifier.verify(provenanceURL: sidecar).isValid)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), Set(reserved.map(\.lastPathComponent)))
    }

    func testDanglingLinkReservesCompanionEvenForThirdSource() throws {
        let folder = try TestTempDirectory.make(prefix: "by-id-link")
        defer { TestTempDirectory.cleanup(folder) }
        let file = folder.appendingPathComponent("x_R3.fastq.gz")
        let key = ProvenanceSigningConfiguration.publicKeyURL(for: ProvenanceRecorder.fileSidecarURL(for: file))
        try FileManager.default.createSymbolicLink(atPath: key.path, withDestinationPath: "absent")
        XCTAssertThrowsError(try LooseReadIDPublication(directory: folder, base: "x", sourceCount: 3)) {
            XCTAssertTrue($0 is ExtractReadsRefusal)
        }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: key.path), "absent")
    }

    func testLateClaimPreservedAndFinishFailureRollsBackSignedGroup() throws {
        enum Stop: Error { case injected }
        let folder = try TestTempDirectory.make(prefix: "by-id-rollback")
        defer { TestTempDirectory.cleanup(folder) }
        let plan = try LooseReadIDPublication(directory: folder, base: "x", sourceCount: 2)
        defer { plan.discard() }
        _ = try stage(plan)
        let record = try envelope(plan)
        let late = ProvenanceRecorder.fileSidecarURL(for: plan.destinations[1])
        let bytes = Data("late owner".utf8)
        try bytes.write(to: late, options: .withoutOverwriting)
        XCTAssertThrowsError(try plan.publish(record, writer: signedWriter) { XCTFail("Unexpected completion") }) {
            XCTAssertTrue($0 is ExtractReadsRefusal)
        }
        XCTAssertEqual(try Data(contentsOf: late), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.destinations[0].path))
        try FileManager.default.removeItem(at: late)
        XCTAssertThrowsError(try plan.publish(record, writer: signedWriter) {
            for file in plan.destinations {
                let sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
                XCTAssertTrue(try ProvenanceSignatureVerifier.verify(provenanceURL: sidecar).isValid)
            }
            throw Stop.injected
        }) { XCTAssertTrue($0 is Stop) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [plan.stagingDirectory.lastPathComponent])
    }

    func testFailureWritingRecordAndUnexpectedNamesLeaveNoPublicArtifacts() throws {
        enum Stop: Error { case injected }
        let folder = try TestTempDirectory.make(prefix: "by-id-stage")
        defer { TestTempDirectory.cleanup(folder) }
        let plan = try LooseReadIDPublication(directory: folder, base: "x", sourceCount: 1)
        defer { plan.discard() }
        let final = try stage(plan)
        XCTAssertThrowsError(try plan.finalResult(final))
        let writer = ProvenanceWriter(
            publicationMutationDidOccur: { _ in throw Stop.injected },
            signingProvider: LocalProvenanceSigningProvider(privateKey: "synthetic-test-key")
        )
        let record = try envelope(plan)
        XCTAssertThrowsError(try plan.publish(record, writer: writer) { XCTFail("Unexpected completion") })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [plan.stagingDirectory.lastPathComponent])
    }

    func testFreshSingleRecordsTheActualDerivedNameAndKeepsTheRequestedArgument() async throws {
        let folder = try TestTempDirectory.make(prefix: "by-id-single")
        defer { TestTempDirectory.cleanup(folder) }
        let request = folder.appendingPathComponent("x.fastq.gz")
        let plan = try LooseReadIDPublication(
            directory: folder, base: request.deletingPathExtension().lastPathComponent, sourceCount: 1
        )
        defer { plan.discard() }
        let final = try stage(plan)
        let file = try XCTUnwrap(final.fastqURLs.first)
        XCTAssertEqual(file.lastPathComponent, "x.fastq.fastq.gz")
        let argv = ["lungfish-cli", "extract", "reads", "--by-id", "-o", request.path]
        let run = try await CLIProvenanceSupport.recordSingleStepRun(
            name: "lungfish extract reads", parameters: [:], toolName: "lungfish extract reads", toolVersion: "1",
            command: argv, inputs: [], outputs: try plan.records(),
            recordedOutputSnapshotPaths: Set(plan.destinations.map(\.canonicalFilePath)),
            exitCode: 0, wallTime: 1, stderr: nil, status: .completed, outputDirectory: folder,
            sharedOutputDirectory: true, looseFiles: plan
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.path))
        XCTAssertEqual(run.durableReplayArgv, argv)
        XCTAssertEqual(ProvenanceRecorder.loadEnvelope(from: folder)?.id, run.id)
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
        let focused = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: sidecar))
        XCTAssertEqual(focused.id, run.id)
        XCTAssertEqual(focused.outputs.first?.checksumSHA256, ProvenanceRecorder.fileRecord(url: file, role: .output).sha256)
    }

    func testFreshPairRecordsFinalNamesAndDigestsWithoutReplacingTheFolderRecord() async throws {
        let root = try TestTempDirectory.make(prefix: "by-id-records")
        defer { TestTempDirectory.cleanup(root) }
        let folder = root.appendingPathComponent("Test.lungfish/Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let original = ProvenanceEnvelope.fixture(workflowName: "first", toolName: "fixture", argv: ["fixture"])
        let canonical = try signedWriter.write(original, to: folder)
        let before = try Data(contentsOf: canonical)
        let plan = try LooseReadIDPublication(directory: folder, base: "x", sourceCount: 2)
        defer { plan.discard() }
        let final = try stage(plan)
        XCTAssertEqual(final.fastqURLs.map(\.lastPathComponent), ["x_R1.fastq.gz", "x_R2.fastq.gz"])
        XCTAssertEqual(final.readCount, 2)
        XCTAssertTrue(final.pairedEnd)
        let argv = ["lungfish-cli", "extract", "reads", "--by-id", "-o", folder.appendingPathComponent("x.fastq").path]
        let run = try await CLIProvenanceSupport.recordSingleStepRun(
            name: "lungfish extract reads", parameters: [:], toolName: "lungfish extract reads", toolVersion: "1",
            command: argv, inputs: [], outputs: try plan.records(),
            recordedOutputSnapshotPaths: Set(plan.destinations.map(\.canonicalFilePath)),
            exitCode: 0, wallTime: 1, stderr: nil, status: .completed, outputDirectory: folder,
            sharedOutputDirectory: true, looseFiles: plan
        )
        XCTAssertEqual(run.durableReplayArgv, argv)
        let identifier = folder.appendingPathComponent(".lungfish-run-\(run.id.uuidString)")
        let whole = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: identifier)))
        XCTAssertEqual(whole.outputs.count, 2)
        for file in final.fastqURLs {
            let found = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: file))
            XCTAssertEqual(found.sidecarURL, ProvenanceRecorder.fileSidecarURL(for: file))
            XCTAssertEqual(found.envelope.id, run.id)
            XCTAssertEqual(found.envelope.outputs.count, 1)
            let descriptor = try XCTUnwrap(found.envelope.outputs.first)
            XCTAssertEqual(URL(fileURLWithPath: descriptor.path).canonicalFilePath, file.canonicalFilePath)
            XCTAssertEqual(descriptor.checksumSHA256, ProvenanceRecorder.fileRecord(url: file, role: .output).sha256)
            XCTAssertEqual(found.envelope.steps.first?.outputs, [descriptor])
        }
        XCTAssertEqual(try Data(contentsOf: canonical), before)
        XCTAssertTrue(try ProvenanceSignatureVerifier.verify(provenanceURL: canonical).isValid)
    }
}
