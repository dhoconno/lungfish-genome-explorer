// ImportCancellationPublicationTests.swift - A cancelled import must not replace an earlier run
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishCLI

final class ImportCancellationPublicationTests: XCTestCase {
    private func cancel(in directory: URL, command: String = "import cz-id") async {
        let code = await ImportCancellation.finish(
            emitter: ImportCLIEventEmitter(enabled: false, quiet: true),
            command: command, parameters: [:], recordDirectory: directory, startedAt: Date()
        )
        XCTAssertEqual(code.rawValue, 125)
    }

    private func standalone(in folder: URL) throws -> ProvenanceEnvelope {
        let runs = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(".lungfish-run-") }
        XCTAssertEqual(runs.count, 1)
        let run = try XCTUnwrap(runs.first)
        let url = run.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let (resolved, saved) = try ProvenanceCommand.resolveProvenanceSource(url)
        XCTAssertEqual(resolved.standardizedFileURL.path, url.standardizedFileURL.path)
        XCTAssertEqual(run.lastPathComponent, ".lungfish-run-\(saved.id.uuidString)")
        XCTAssertEqual(ProvenanceRecorder.loadEnvelope(from: run)?.id, saved.id)
        XCTAssertEqual(saved.stderr, ImportCancellation.message)
        XCTAssertEqual(saved.steps.first?.stderr, ImportCancellation.message)
        XCTAssertEqual(saved.status, .cancelled)
        XCTAssertEqual(saved.exitStatus, 125)
        XCTAssertTrue(saved.outputs.isEmpty)
        XCTAssertEqual(saved.steps.count, 1)
        XCTAssertEqual(saved.steps.first?.exitStatus, 125)
        return saved
    }

    private func earlierOutput(in folder: URL) throws -> (URL, URL, ProvenanceEnvelope) {
        let file = folder.appendingPathComponent("prior.fastq")
        try Data("@prior\nAAAA\n+\nIIII\n".utf8).write(to: file, options: .withoutOverwriting)
        let output = try ProvenanceFileDescriptor.file(url: file, format: .fastq, role: .output)
        let prior = ProvenanceEnvelope(
            workflowName: "prior result", toolName: "synthetic", argv: ["synthetic", file.path],
            files: [output], output: output, outputs: [output], exitStatus: 0, status: .completed
        )
        let focused = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(for: file, inBundle: folder))
        return (file, focused, prior)
    }

    func testAppleDoubleNamesAloneKeepTheFirstCancellationAtTheProjectRoot() throws {
        let root = try TestTempDirectory.make(prefix: "import-cancel-appledouble")
        defer { TestTempDirectory.cleanup(root) }
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        let orphan = project.appendingPathComponent("._detached.lungfish-provenance.json")
        let bytes = Data("unrelated metadata".utf8)
        try bytes.write(to: orphan, options: .withoutOverwriting)
        let run = ProvenanceEnvelope(
            workflowName: "lungfish import tree", toolName: "synthetic", exitStatus: 125, status: .cancelled
        )
        let saved = try PortableRename.simulatingUnsupportedFlags {
            try CLIProvenanceSupport.publishImportCancellation(
                run, in: project, writer: ProvenanceWriter(signingProvider: nil)
            )
        }
        XCTAssertEqual(saved.path, project.appendingPathComponent(ProvenanceRecorder.provenanceFilename).path)
        XCTAssertEqual(ProvenanceRecorder.loadEnvelope(from: project)?.id, run.id)
        let rollup = project.appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName)
            .appendingPathComponent(ProvenanceWriter.bundleRollupFilename)
        XCTAssertEqual(ProvenanceRecorder.loadEnvelope(fromSidecar: rollup)?.id, run.id)
        XCTAssertEqual(try Data(contentsOf: orphan), bytes)
    }

    func testFirstCancellationKeepsCanonicalStatusAndSecondGetsItsOwnRecord() async throws {
        let root = try TestTempDirectory.make(prefix: "import-cancel-first")
        defer { TestTempDirectory.cleanup(root) }
        for name in ["Project.lungfish", "Imports"] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            await cancel(in: folder)
            let canonical = folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
            let bytes = try Data(contentsOf: canonical)
            let first = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: folder))
            XCTAssertEqual(first.workflowName, "lungfish import cz-id")
            XCTAssertEqual(first.status, .cancelled)
            XCTAssertEqual(first.exitStatus, 125)
            let rollup = folder.appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName)
                .appendingPathComponent(ProvenanceWriter.bundleRollupFilename)
            let rollupBytes: Data?
            if name == "Project.lungfish" {
                rollupBytes = try Data(contentsOf: rollup)
                let projection = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: rollup))
                XCTAssertEqual(projection.id, first.id)
                XCTAssertEqual(projection.status, .cancelled)
                XCTAssertEqual(projection.exitStatus, 125)
            } else {
                XCTAssertFalse(FileManager.default.fileExists(atPath: rollup.path))
                rollupBytes = nil
            }
            await cancel(in: folder, command: "import tree")
            let second = try standalone(in: folder)
            XCTAssertEqual(second.workflowName, "lungfish import tree")
            XCTAssertNotEqual(second.id, first.id)
            if let rollupBytes { XCTAssertEqual(try Data(contentsOf: rollup), rollupBytes) }
            XCTAssertEqual(try Data(contentsOf: canonical), bytes)
        }
    }

    func testSignedProjectOnlyHistorySurvives() async throws {
        let root = try TestTempDirectory.make(prefix: "import-cancel-prior")
        defer { TestTempDirectory.cleanup(root) }
        let folder = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let (file, focused, prior) = try earlierOutput(in: folder)
        let writer = ProvenanceWriter(signingProvider: LocalProvenanceSigningProvider(privateKey: "synthetic-test-key"))
        let canonical = try writer.write(prior, to: folder)
        let rollup = folder.appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName)
            .appendingPathComponent(ProvenanceWriter.bundleRollupFilename)
        let records = [canonical, rollup, focused]
        let files = [file] + records.flatMap { ProvenancePublicationArtifacts.sidecarArtifacts(for: $0) }
        let before = try files.map { try Data(contentsOf: $0) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProvenanceRecorder.fileSidecarURL(for: file).path))
        XCTAssertEqual(ProvenanceRecorder.findProvenanceEnvelope(for: file)?.envelope.id, prior.id)
        await cancel(in: folder)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
        for url in records {
            XCTAssertTrue(try ProvenanceSignatureVerifier.verify(provenanceURL: url).isValid)
        }
        let found = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: file))
        XCTAssertEqual(found.envelope.id, prior.id)
        XCTAssertEqual(found.envelope.output?.checksumSHA256, prior.output?.checksumSHA256)
        XCTAssertEqual(try standalone(in: folder).workflowName, "lungfish import cz-id")
    }

    func testFocusedRecordWithoutRootKeepsItsClaim() async throws {
        let root = try TestTempDirectory.make(prefix: "import-cancel-focused")
        defer { TestTempDirectory.cleanup(root) }
        let folder = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let (file, focused, prior) = try earlierOutput(in: folder)
        try ProvenanceWriter(signingProvider: nil).writeNew(prior, toSidecar: focused)
        let before = try Data(contentsOf: focused)
        await cancel(in: folder)
        XCTAssertEqual(try Data(contentsOf: focused), before)
        XCTAssertEqual(ProvenanceRecorder.findProvenanceEnvelope(for: file)?.envelope.id, prior.id)
        XCTAssertNil(ProvenanceRecorder.loadEnvelope(from: folder))
        _ = try standalone(in: folder)
    }

    func testRunDirectoryDoesNotShadowNamedHistoryOrClaimAPayload() async throws {
        let root = try TestTempDirectory.make(prefix: "import-cancel-named")
        defer { TestTempDirectory.cleanup(root) }
        let (file, _, prior) = try earlierOutput(in: root)
        let named = ProvenanceRecorder.fileSidecarURL(for: file)
        try ProvenanceWriter(signingProvider: nil).writeNew(prior, toSidecar: named)
        let bytes = try Data(contentsOf: named)
        XCTAssertEqual(ProvenanceRecorder.findProvenanceEnvelope(for: root)?.envelope.id, prior.id)
        await cancel(in: root)
        let run = try standalone(in: root)
        XCTAssertEqual(ProvenanceRecorder.findProvenanceEnvelope(for: root)?.envelope.id, prior.id)
        XCTAssertEqual(ProvenanceRecorder.findProvenanceEnvelope(for: file)?.envelope.id, prior.id)
        XCTAssertEqual(try Data(contentsOf: named), bytes)
        let track = root.appendingPathComponent(".lungfish-run-\(run.id.uuidString).vcf")
        try Data("synthetic".utf8).write(to: track, options: .withoutOverwriting)
        XCTAssertNotEqual(ProvenanceRecorder.findProvenanceEnvelope(for: track)?.envelope.id, run.id)
    }

    func testSeparateRunSignsItsOwnBytesAndRejectsARedirectedSlot() throws {
        let root = try TestTempDirectory.make(prefix: "import-cancel-private")
        defer { TestTempDirectory.cleanup(root) }
        let fm = FileManager.default
        let body = ProvenanceEnvelope(
            workflowName: "lungfish import cz-id", toolName: "synthetic", exitStatus: 125, status: .cancelled
        )
        let writer = ProvenanceWriter(signingProvider: LocalProvenanceSigningProvider(privateKey: "synthetic-test-key"))
        for name in ["signed", "redirected"] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let marker = folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
            let original = Data("occupied".utf8)
            try original.write(to: marker, options: .withoutOverwriting)
            let slot = folder.appendingPathComponent(".lungfish-run-\(body.id.uuidString)", isDirectory: true)
            if name == "signed" {
                let saved = try CLIProvenanceSupport.publishImportCancellation(body, in: folder, writer: writer)
                XCTAssertEqual(saved.deletingLastPathComponent().path, slot.path)
                XCTAssertTrue(try ProvenanceSignatureVerifier.verify(provenanceURL: saved).isValid)
                XCTAssertEqual(try ProvenanceCommand.resolveProvenanceSource(saved).envelope.id, body.id)
            } else {
                let target = root.appendingPathComponent("unrelated", isDirectory: true)
                try fm.createDirectory(at: target, withIntermediateDirectories: false)
                try fm.createSymbolicLink(at: slot, withDestinationURL: target)
                XCTAssertThrowsError(try CLIProvenanceSupport.publishImportCancellation(body, in: folder, writer: writer))
                XCTAssertNoThrow(try fm.destinationOfSymbolicLink(atPath: slot.path))
                XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.path), [])
            }
            XCTAssertEqual(try Data(contentsOf: marker), original)
        }
    }

    func testOrphansSymlinksAndRunCollisionAreNeverReplaced() async throws {
        let root = try TestTempDirectory.make(prefix: "import-cancel-collision")
        defer { TestTempDirectory.cleanup(root) }
        let fm = FileManager.default
        let outside = root.appendingPathComponent("other", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        let redirected = root.appendingPathComponent("redirect.lungfish", isDirectory: true)
        try fm.createSymbolicLink(at: redirected, withDestinationURL: outside)
        await cancel(in: redirected)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside.path), [])
        let absent = root.appendingPathComponent("absent", isDirectory: true)
        await cancel(in: absent)
        XCTAssertFalse(fm.fileExists(atPath: absent.path))

        for name in ["orphan", "signature", "dangling", "layout", "malformed"] {
            let folder = root.appendingPathComponent(name + ".lungfish", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let canonical = folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
            let marker = Data("existing".utf8)
            let url: URL
            switch name {
            case "orphan":
                url = ProvenanceSigningConfiguration.publicKeyURL(for: canonical)
                try marker.write(to: url)
            case "signature":
                url = ProvenanceSigningConfiguration.signatureURL(for: canonical)
                try marker.write(to: url)
            case "dangling":
                url = canonical
                try fm.createSymbolicLink(at: url, withDestinationURL: outside.appendingPathComponent("absent"))
            case "layout":
                url = folder.appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName)
                try fm.createSymbolicLink(at: url, withDestinationURL: outside)
            default:
                url = canonical
                try marker.write(to: url)
            }
            await cancel(in: folder)
            let run = try standalone(in: folder)
            let snapshot = try fm.contentsOfDirectory(atPath: folder.path).sorted()
            XCTAssertThrowsError(try CLIProvenanceSupport.publishImportCancellation(
                run, in: folder, writer: ProvenanceWriter(signingProvider: nil)
            ))
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(), snapshot)
            XCTAssertEqual(try standalone(in: folder).id, run.id)
            if name == "layout" || name == "dangling" {
                XCTAssertNoThrow(try fm.destinationOfSymbolicLink(atPath: url.path))
            } else {
                XCTAssertEqual(try Data(contentsOf: url), marker)
            }
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside.path), [])
        }
    }
}
