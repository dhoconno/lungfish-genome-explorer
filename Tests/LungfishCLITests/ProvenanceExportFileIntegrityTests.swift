// ProvenanceExportFileIntegrityTests.swift - A data file and its provenance must still agree
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ProvenanceExportFileIntegrityTests: XCTestCase {
    private typealias Export = ProvenanceCommand.ExportSubcommand

    private func reads(_ sample: String, count: Int) -> Data {
        Data((0..<count).map { "@\(sample)-\($0)\nACGT\n+\nIIII\n" }.joined().utf8)
    }

    private func export(_ input: URL, to folder: URL, format: String = "json", allowUnpinned: Bool = false) throws {
        _ = try Export.exportReport(.init(
            input: input.path, exportFormat: format, output: folder.path,
            allowUnpinned: allowUnpinned, processArguments: []
        ))
    }

    private func record(_ file: URL) throws -> ProvenanceEnvelope {
        let output = try ProvenanceFileDescriptor.file(url: file, format: .fastq, role: .output)
        return ProvenanceEnvelope(
            workflowName: "Extract S1", toolName: "lungfish extract reads", toolVersion: "1",
            argv: ["lungfish-cli", "extract", "reads", "--output", file.path],
            files: [output], output: output, outputs: [output], exitStatus: 0
        )
    }

    func testReusedFilenameRefusesPreviousSampleBeforeAnyPublication() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let fm = FileManager.default
        let file = root.appendingPathComponent("A.fastq")
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
        try reads("S1", count: 60).write(to: file)
        let envelope = try record(file)
        let signer = LocalProvenanceSigningProvider(privateKey: "fixture")
        try ProvenanceWriter(signingProvider: signer).write(envelope, toSidecar: sidecar)
        let original = try Data(contentsOf: sidecar)
        let good = root.appendingPathComponent("verified")
        try export(file, to: good)
        let source = good.appendingPathComponent("provenance/source")
        let copy = source.appendingPathComponent(sidecar.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: copy), original)
        // File exports may put the pair elsewhere under the copied source tree.
        let paths = try fm.subpathsOfDirectory(atPath: source.path)
        func copied(_ artifact: URL) throws -> URL {
            let matches = paths.map { source.appendingPathComponent($0) }
                .filter { $0.lastPathComponent == artifact.lastPathComponent }
            XCTAssertEqual(matches.count, 1)
            let result = try XCTUnwrap(matches.first)
            XCTAssertEqual(try Data(contentsOf: result), try Data(contentsOf: artifact))
            return result
        }
        let signature = try copied(ProvenanceSigningConfiguration.signatureURL(for: sidecar))
        let key = try copied(ProvenanceSigningConfiguration.publicKeyURL(for: sidecar))
        XCTAssertTrue(try ProvenanceSignatureVerifier.verify(
            provenanceURL: copy, signatureURL: signature, publicKeyURL: key
        ).isValid)

        try fm.moveItem(at: file, to: root.appendingPathComponent("archive.fastq"))
        let replacement = root.appendingPathComponent("B.fastq")
        try reads("S2", count: 40).write(to: replacement)
        try fm.moveItem(at: replacement, to: file)
        let fresh = root.appendingPathComponent("fresh")
        XCTAssertThrowsError(try export(file, to: fresh)) { error in
            Self.assertRefusal(error)
        }
        XCTAssertFalse(fm.fileExists(atPath: fresh.path))

        // Same size as S1. A size check alone or an override of the pin gate must not let this through.
        try reads("S2", count: 60).write(to: file, options: .atomic)
        XCTAssertEqual(try ProvenanceFileHasher.fileSize(of: file), try XCTUnwrap(envelope.output?.fileSize))
        let existing = root.appendingPathComponent("existing")
        try fm.createDirectory(at: existing, withIntermediateDirectories: true)
        let keep = existing.appendingPathComponent("provenance.json")
        try Data("keep".utf8).write(to: keep)
        for format in ["json", "methods", "shell", "python", "nextflow", "snakemake"] {
            XCTAssertThrowsError(try export(file, to: existing, format: format, allowUnpinned: true)) { error in
                Self.assertRefusal(error)
            }
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: existing.path), ["provenance.json"])
        XCTAssertEqual(try Data(contentsOf: keep), Data("keep".utf8))
        XCTAssertEqual(try Data(contentsOf: file), reads("S2", count: 60))
        XCTAssertEqual(try Data(contentsOf: sidecar), original)
        XCTAssertTrue(try ProvenanceSignatureVerifier.verify(provenanceURL: sidecar).isValid)
        let history = root.appendingPathComponent("historical")
        try export(sidecar, to: history)
        XCTAssertTrue(fm.fileExists(atPath: history.appendingPathComponent("provenance.json").path))
    }

    private static func assertRefusal(_ error: Error) {
        guard let cli = error as? CLIError, case .validationFailed(let lines) = cli else {
            return XCTFail("Expected an input validation failure, got \(error)")
        }
        XCTAssertEqual(cli.exitCode, .inputError)
        XCTAssertTrue(lines.joined().contains("SHA-256"))
    }

    func testDirectoryIsHistoryButSelectingItsChangedOutputFails() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let folder = root.appendingPathComponent("run", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("A.fastq")
        try reads("S1", count: 1).write(to: file)
        let sidecar = folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        try ProvenanceWriter(signingProvider: nil).write(record(file), toSidecar: sidecar)
        try reads("S2", count: 1).write(to: file, options: .atomic)
        try ProvenanceFileHasher.$readObserver.withValue({ url in
            if url == file { XCTFail("Generic lookup must not hash the selected file") }
        }) {
            let resolved = try ProvenanceCommand.resolveProvenanceSource(file)
            XCTAssertEqual(resolved.sidecarURL.standardizedFileURL, sidecar.standardizedFileURL)
        }
        XCTAssertThrowsError(try export(file, to: root.appendingPathComponent("wrong"))) { error in
            Self.assertRefusal(error)
        }
        try export(folder, to: root.appendingPathComponent("history"))
    }

    func testMovedFileAndItsOwnSingleOutputSidecarStillRequireTheSameBytes() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let old = root.appendingPathComponent("A.fastq")
        let moved = root.appendingPathComponent("relocated.fastq")
        try reads("S1", count: 1).write(to: old)
        let original = ProvenanceRecorder.fileSidecarURL(for: old)
        let adjacent = ProvenanceRecorder.fileSidecarURL(for: moved)
        try ProvenanceWriter(signingProvider: nil).write(record(old), toSidecar: original)
        try FileManager.default.moveItem(at: old, to: moved)
        try FileManager.default.moveItem(at: original, to: adjacent)
        try export(moved, to: root.appendingPathComponent("ok"))
        try reads("S2", count: 1).write(to: moved, options: .atomic)
        XCTAssertThrowsError(try export(moved, to: root.appendingPathComponent("wrong"))) { error in
            Self.assertRefusal(error)
        }
    }

    func testOnlyUnambiguousOutputEvidenceCounts() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let file = root.appendingPathComponent("A.fastq")
        let own = ProvenanceRecorder.fileSidecarURL(for: file)
        let other = root.appendingPathComponent("B.fastq")
        try reads("S1", count: 1).write(to: file)
        let stale = try ProvenanceFileDescriptor.file(url: file, role: .output)
        try reads("S2", count: 1).write(to: file, options: .atomic)
        let current = try ProvenanceFileDescriptor.file(url: file, role: .output)
        let sibling = ProvenanceFileDescriptor(
            path: other.path, checksumSHA256: current.checksumSHA256, fileSize: current.fileSize, role: .output
        )
        let digestOnly = ProvenanceFileDescriptor(path: file.path, checksumSHA256: current.checksumSHA256, role: .output)
        let sizeOnly = ProvenanceFileDescriptor(path: file.path, fileSize: current.fileSize, role: .output)
        let incompleteOrConflicting: [[ProvenanceFileDescriptor]] = [
            [], [stale, sibling], [current, stale], [digestOnly, sizeOnly]
        ]
        for claims in incompleteOrConflicting {
            let source = ProvenanceEnvelope(
                workflowName: "multiple", toolName: "fixture", files: [current.withRole(.input)], outputs: claims
            )
            XCTAssertThrowsError(try source.validateOutputFile(at: file, recordURL: own))
        }
        let both = ProvenanceEnvelope(workflowName: "two", toolName: "fixture", outputs: [current, sibling])
        XCTAssertNoThrow(try both.validateOutputFile(at: file, recordURL: own))
        let renamed = root.appendingPathComponent("C.fastq")
        try FileManager.default.copyItem(at: file, to: renamed)
        XCTAssertThrowsError(try both.validateOutputFile(at: renamed, recordURL: ProvenanceRecorder.fileSidecarURL(for: renamed)))
        let stepOnly = ProvenanceEnvelope(
            workflowName: "steps", toolName: "fixture", steps: [ProvenanceStep(toolName: "fixture", outputs: [current])]
        )
        XCTAssertNoThrow(try stepOnly.validateOutputFile(at: file, recordURL: own))
        var checks = 0
        XCTAssertThrowsError(try stepOnly.validateOutputFile(at: file, recordURL: own) {
            checks += 1
            if checks == 2 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
    }

    func testRecordChangedAfterDiscoveryUsesOnlyTheReadingBetweenStamps() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let file = root.appendingPathComponent("A.fastq")
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
        let writer = ProvenanceWriter(signingProvider: nil)
        try reads("S1", count: 1).write(to: file)
        try writer.write(record(file), toSidecar: sidecar)
        let candidate = try ProvenanceCommand.resolveProvenanceReading(file)

        // Same bytes, different record. Use the new record throughout the export.
        let replacement = try record(file)
        try writer.write(replacement, toSidecar: sidecar)
        let checked = try Export.checkedSource(input: file, candidate: candidate)
        XCTAssertNotEqual(checked.reading.envelope.id, candidate.reading.envelope.id)
        XCTAssertEqual(checked.reading.envelope.id, replacement.id)
        try checked.beforePublish()

        // A newer record for different bytes cannot borrow the old record's match.
        try reads("S2", count: 1).write(to: file, options: .atomic)
        try writer.write(record(file), toSidecar: sidecar)
        try reads("S1", count: 1).write(to: file, options: .atomic)
        XCTAssertThrowsError(try Export.checkedSource(input: file, candidate: candidate)) { error in
            Self.assertRefusal(error)
        }

        // A different winning sidecar is a new lookup, even if its output matches.
        try FileManager.default.removeItem(at: sidecar)
        let parent = root.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        try writer.write(replacement, toSidecar: parent)
        let fromFolder = try ProvenanceCommand.resolveProvenanceReading(file)
        XCTAssertEqual(fromFolder.sidecarURL.standardizedFileURL.path, parent.standardizedFileURL.path)
        try writer.write(replacement, toSidecar: sidecar)
        XCTAssertThrowsError(try Export.checkedSource(input: file, candidate: fromFolder)) { error in
            Self.assertRefusal(error)
        }
    }

    func testReplacingFileOrRecordDuringStagingDiscardsStagedReport() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let file = root.appendingPathComponent("A.fastq")
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
        let output = root.appendingPathComponent("report")
        try reads("S1", count: 1).write(to: file)
        let envelope = try record(file)
        try ProvenanceWriter(signingProvider: nil).write(envelope, toSidecar: sidecar)
        for replaced in [file, sidecar] {
            let candidate = try ProvenanceCommand.resolveProvenanceReading(file)
            let checked = try Export.checkedSource(input: file, candidate: candidate)
            XCTAssertThrowsError(try Export.stageAndPublish(outputURL: output, beforePublish: checked.beforePublish) { stage in
                try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                try Data("report".utf8).write(to: stage.appendingPathComponent("provenance.json"))
                try Data(contentsOf: replaced).write(to: replaced, options: .atomic)
            }) { error in
                guard let cli = error as? CLIError, case .validationFailed(let lines) = cli else {
                    return XCTFail("Expected a changed source refusal, got \(error)")
                }
                XCTAssertTrue(lines.joined().contains("changed during export"))
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(),
                           [file.lastPathComponent, sidecar.lastPathComponent].sorted())
        }
    }
}
