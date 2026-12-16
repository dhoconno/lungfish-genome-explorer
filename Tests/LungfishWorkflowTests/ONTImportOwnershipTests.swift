// ONTImportOwnershipTests.swift - An ONT import touches only what it owns, at every race boundary (F-TGCLUMP round 3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Fix round 3 of lane F-TGCLUMP answers Codex RECHECK2. Each test stands in for another import or a Replace at one
// moment: just after an output moves in (`PublicationProbes.afterMove`), between the final record writes (the record
// writer the workflow takes), and just after the rollback sets an output aside (`PublicationProbes.afterSetAside`).
// - A. An output replaced right after it moved in is never removed, and no final record is written into a bundle
//   another import put in place.
// - B. Another import's bundle that the rollback set aside and could not put back is named as theirs, with where it
//   belongs, never as a file to remove.
// - C. A final run record the writer replaced before it failed is removed with the rest of the import.
// - F. An empty output folder another import put in place of this import's is kept.

import Foundation
import LungfishIO
@testable import LungfishWorkflow
import XCTest

final class ONTImportOwnershipTests: XCTestCase {
    private var tempDir: URL!

    private enum Planted: Error { case failure }

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ont-ownership-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    // MARK: - A: ownership is taken before an output is exposed

    /// Codex RECHECK2 A. The import read an output's identity after the rename exposed it, so a bundle another import
    /// put there in that moment became this import's, and its rollback removed it. At d0ea3ae24 this fails with "the
    /// bundle another import put there right after the move was removed".
    func testAnOutputReplacedRightAfterItsMoveIsNeverRemoved() throws {
        let workflow = ONTImportWorkflow()
        let outputURL = tempDir.appendingPathComponent("Imports/run", isDirectory: true)
        let bundle = outputURL.appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
        let plan = workflow.makeRollbackPlan(outputDirectory: outputURL, plannedBundleURLs: [bundle])
        let staged = plan.stagingOutputDirectory.appendingPathComponent(bundle.lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        try Data(fastqText("r1").utf8).write(to: staged.appendingPathComponent("reads.fastq"))
        let marker = bundle.appendingPathComponent("replacement.txt")

        var publication = ONTImportWorkflow.Publication()
        do {
            try workflow.publishStagedOutputs(plan, publication: &publication, probes: .init(afterMove: { url in
                try Self.replace(url, markedBy: "replacement.txt")
            }))
        } catch {
            // Refusing the publish is as good as going on, as long as the rollback leaves the replacement.
        }
        _ = workflow.rollback(plan, publication: publication)

        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "the bundle another import put there right after the move was removed")
    }

    /// Codex RECHECK2 A. The final pass wrote each bundle's record into whatever folder held the bundle's name, so a
    /// bundle another import put in place got this import's record and the import succeeded. At d0ea3ae24 this fails
    /// with "the import succeeded" and "this import wrote its record into another import's bundle".
    func testTheFinalRecordIsNeverWrittenIntoABundleAnotherImportPutThere() async throws {
        let sourceURL = try makeONTSource(barcodes: ["barcode01", "barcode02"])
        let outputURL = tempDir.appendingPathComponent("Imports/two", isDirectory: true)
        let other = outputURL.appendingPathComponent("barcode02.lungfishfastq", isDirectory: true)
        let fired = LockedFlag()
        let writer: ONTImportWorkflow.LayoutAwareProvenanceWriterClosure = { envelope, directory, layoutRoot in
            if !directory.path.contains(".ont-import-staging-"), fired.setOnce() {
                try Self.replace(other, markedBy: "other-import.txt")
            }
            return try ProvenanceWriter().write(envelope, to: directory, bundleLayoutRoot: layoutRoot)
        }

        do {
            _ = try await ONTImportWorkflow(layoutAwareProvenanceWriter: writer)
                .importDirectory(config: flattened(sourceURL, outputURL), context: makeContext(sourceURL, outputURL)) { _, _ in }
            XCTFail("the import succeeded although another import replaced one of its bundles")
        } catch {}
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: other.appendingPathComponent(ProvenanceWriter.provenanceFilename).path),
            "this import wrote its record into another import's bundle"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.appendingPathComponent("other-import.txt").path))
    }

    // MARK: - B: another import's bundle is never called this import's leftover

    /// Codex RECHECK2 B. When the rollback sets another import's bundle aside and cannot put it back, it keeps it in the
    /// staging folder. The words once told the person to remove that path. At d0ea3ae24 this fails, since the words say
    /// "Remove <the kept path>" and never where it belongs.
    func testAnotherImportsBundleThatCannotBePutBackIsNamedAsTheirs() throws {
        let workflow = ONTImportWorkflow()
        let outputURL = tempDir.appendingPathComponent("Imports/kept", isDirectory: true)
        let bundle = outputURL.appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
        let plan = workflow.makeRollbackPlan(outputDirectory: outputURL, plannedBundleURLs: [bundle])
        let staged = plan.stagingOutputDirectory.appendingPathComponent(bundle.lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        try Data(fastqText("r1").utf8).write(to: staged.appendingPathComponent("reads.fastq"))
        var publication = ONTImportWorkflow.Publication()
        try workflow.publishStagedOutputs(plan, publication: &publication)
        try Self.replace(bundle, markedBy: "other-import.txt")

        let error = workflow.rolledBack(plan, publication: publication, after: Planted.failure, probes: .init(afterSetAside: { url in
            // A third import takes the name while the bundle is aside, so it cannot go back.
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }))

        let kept = try XCTUnwrap(
            (try? FileManager.default.contentsOfDirectory(at: plan.stagingOutputDirectory, includingPropertiesForKeys: nil))?
                .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("other-import.txt").path) },
            "the other import's bundle is kept"
        )
        let words = (error as? LocalizedError)?.errorDescription ?? ""
        XCTAssertFalse(words.contains("Remove \(kept.path)"), "the words tell the person to remove another import's bundle: \(words)")
        XCTAssertTrue(words.contains("Move it back to \(bundle.path)"), "the words say where the bundle belongs: \(words)")
        // Fix round 4 (Codex RECHECK3 S3). Something else holds that name now, so the words say not to overwrite it.
        XCTAssertTrue(words.contains("do not overwrite"), "the words warn against overwriting what holds the name now: \(words)")
    }

    // MARK: - Fix round 4 (Codex RECHECK3)

    /// RECHECK3 S1. When another writer's run record takes the name and the record writer fails, as DurableReplace
    /// does when it restores another writer's file, the record at the name is not this import's. Round 3 took whatever
    /// the name held after the write as this import's, so the rollback removed the other writer's record. At
    /// c566f80ba this fails with "another writer's run record was removed".
    func testARunRecordAnotherWriterPutInPlaceBeforeTheWriteFailedIsKept() async throws {
        let sourceURL = try makeONTSource(barcodes: ["barcode01"])
        let outputURL = tempDir.appendingPathComponent("Imports/foreign-record", isDirectory: true)
        let record = outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let writer: ONTImportWorkflow.LayoutAwareProvenanceWriterClosure = { envelope, directory, layoutRoot in
            if !directory.path.contains(".ont-import-staging-"), directory.lastPathComponent == "foreign-record" {
                try Data("another writer".utf8).write(
                    to: directory.appendingPathComponent(ProvenanceWriter.provenanceFilename), options: .atomic
                )
                throw Planted.failure
            }
            return try ProvenanceWriter().write(envelope, to: directory, bundleLayoutRoot: layoutRoot)
        }

        var words = ""
        do {
            _ = try await ONTImportWorkflow(layoutAwareProvenanceWriter: writer)
                .importDirectory(config: flattened(sourceURL, outputURL), context: makeContext(sourceURL, outputURL)) { _, _ in }
            XCTFail("the planted failure must fail the import")
        } catch {
            words = (error as? LocalizedError)?.errorDescription ?? ""
        }
        XCTAssertEqual(try? String(contentsOf: record, encoding: .utf8), "another writer", "another writer's run record was removed")
        XCTAssertTrue(words.contains(record.path), "the words name the record the import kept: \(words)")
        XCTAssertTrue(words.contains("could not confirm this import wrote them"), "the unconfirmed wording: \(words)")
        XCTAssertTrue(words.contains("check them before removing anything"), "the unconfirmed wording: \(words)")
    }

    /// RECHECK3 S2. An output the rollback can neither move nor inspect, because its folder denies traversal, is
    /// named as kept and unconfirmed. Round 3 read the failed inspection as "gone" and said nothing. At c566f80ba this
    /// fails with "the error names no output left behind".
    func testOutputsTheRollbackCannotInspectAreNamed() async throws {
        let sourceURL = try makeONTSource(barcodes: ["barcode01"])
        let outputURL = tempDir.appendingPathComponent("Imports/sealed", isDirectory: true)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: outputURL.path) }
        let fired = LockedFlag()
        let writer: ONTImportWorkflow.LayoutAwareProvenanceWriterClosure = { envelope, directory, layoutRoot in
            if !directory.path.contains(".ont-import-staging-"), fired.setOnce() {
                try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: outputURL.path)
                throw Planted.failure
            }
            return try ProvenanceWriter().write(envelope, to: directory, bundleLayoutRoot: layoutRoot)
        }

        var words = ""
        do {
            _ = try await ONTImportWorkflow(layoutAwareProvenanceWriter: writer)
                .importDirectory(config: flattened(sourceURL, outputURL), context: makeContext(sourceURL, outputURL)) { _, _ in }
            XCTFail("the planted failure must fail the import")
        } catch {
            words = (error as? LocalizedError)?.errorDescription ?? ""
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: outputURL.path)
        XCTAssertTrue(words.contains("barcode01.lungfishfastq"), "the error names no output left behind: \(words)")
        XCTAssertTrue(words.contains("could not confirm this import wrote them"), "the unconfirmed wording: \(words)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("barcode01.lungfishfastq").path))
    }

    // MARK: - C: a final record the writer replaced is removed or named, never left silently

    /// Codex RECHECK2 C. The record writer replaces the run record with a new file and can fail after that. The
    /// rollback once read the new file as another import's, put it back and said nothing, so a failed import left a
    /// finished run record. At d0ea3ae24 this fails with "the failed import left its final run record". Since fix round 4
    /// (Codex RECHECK3) a record that no longer matches is kept and named as unconfirmed rather than removed, so the
    /// test accepts either outcome and never a silent one.
    func testAFinalRunRecordWrittenBeforeAFailureIsRemovedOrNamed() async throws {
        let sourceURL = try makeONTSource(barcodes: ["barcode01"])
        let outputURL = tempDir.appendingPathComponent("Imports/record", isDirectory: true)
        let writer: ONTImportWorkflow.LayoutAwareProvenanceWriterClosure = { envelope, directory, layoutRoot in
            let written = try ProvenanceWriter().write(envelope, to: directory, bundleLayoutRoot: layoutRoot)
            if !directory.path.contains(".ont-import-staging-"), directory.lastPathComponent == "record" {
                throw Planted.failure
            }
            return written
        }

        var words = ""
        do {
            _ = try await ONTImportWorkflow(layoutAwareProvenanceWriter: writer)
                .importDirectory(config: flattened(sourceURL, outputURL), context: makeContext(sourceURL, outputURL)) { _, _ in }
            XCTFail("the planted failure must fail the import")
        } catch {
            words = (error as? LocalizedError)?.errorDescription ?? ""
        }
        let record = outputURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        XCTAssertTrue(
            !FileManager.default.fileExists(atPath: record.path) || words.contains(record.lastPathComponent),
            "the failed import left its final run record and said nothing: \(words)"
        )
    }

    // MARK: - F: the output folder is this import's only while it is the folder it made

    /// Codex RECHECK2 F. The import remembered only that it made the output folder, so an empty folder another import
    /// put in its place was removed by the rollback's rmdir. At d0ea3ae24 this fails with "the empty folder another
    /// import put in its place was removed".
    func testAnEmptyOutputFolderPutInPlaceOfThisImportsIsKept() async throws {
        let sourceURL = try makeONTSource(barcodes: ["barcode01"])
        let outputURL = tempDir.appendingPathComponent("Imports/swapped", isDirectory: true)
        let movedAway = tempDir.appendingPathComponent("Imports/moved-away", isDirectory: true)
        let fired = LockedFlag()
        let writer: ONTImportWorkflow.LayoutAwareProvenanceWriterClosure = { envelope, directory, layoutRoot in
            if !directory.path.contains(".ont-import-staging-"), fired.setOnce() {
                try FileManager.default.moveItem(at: outputURL, to: movedAway)
                try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: false)
                throw Planted.failure
            }
            return try ProvenanceWriter().write(envelope, to: directory, bundleLayoutRoot: layoutRoot)
        }

        _ = try? await ONTImportWorkflow(layoutAwareProvenanceWriter: writer)
            .importDirectory(config: flattened(sourceURL, outputURL), context: makeContext(sourceURL, outputURL)) { _, _ in }

        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path), "the empty folder another import put in its place was removed")
    }

    // MARK: - Helpers

    /// Puts a new folder holding `marker` where `url` is, as another import or a Replace would.
    private static func replace(_ url: URL, markedBy marker: String) throws {
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        try Data("another import".utf8).write(to: url.appendingPathComponent(marker))
    }

    private final class LockedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var set = false
        /// True the first time only.
        func setOnce() -> Bool { lock.withLock { defer { set = true }; return !set } }
    }

    private func flattened(_ sourceURL: URL, _ outputURL: URL) -> ONTImportConfig {
        ONTImportConfig(sourceDirectory: sourceURL, outputDirectory: outputURL, maxConcurrentBarcodes: 1, storageMode: .flattened)
    }

    /// A run folder with one chunk of two reads in each named barcode folder.
    private func makeONTSource(barcodes: [String]) throws -> URL {
        let sourceURL = tempDir.appendingPathComponent("fastq_pass", isDirectory: true)
        for barcode in barcodes {
            let barcodeURL = sourceURL.appendingPathComponent(barcode, isDirectory: true)
            try FileManager.default.createDirectory(at: barcodeURL, withIntermediateDirectories: true)
            try (fastqText("\(barcode)-r1") + fastqText("\(barcode)-r2"))
                .write(to: barcodeURL.appendingPathComponent("chunk_0.fastq"), atomically: true, encoding: .utf8)
        }
        return sourceURL
    }

    private func fastqText(_ readID: String) -> String {
        "@\(readID) runid=test flow_cell_id=FLO-MIN sample_id=S1\nACGT\n+\n!!!!\n"
    }

    private func makeContext(_ sourceURL: URL, _ outputURL: URL) -> ONTImportWorkflow.CommandContext {
        let argv = ["lungfish", "fastq", "import-ont", sourceURL.path, "--output", outputURL.path, "--concurrency", "1"]
        return ONTImportWorkflow.CommandContext(
            caller: .cli,
            workflowName: "lungfish fastq import-ont",
            workflowVersion: "test-version",
            toolName: "lungfish fastq import-ont",
            toolVersion: "test-version",
            argv: argv,
            durableReplayArgv: argv,
            reproducibleCommand: argv.joined(separator: " "),
            explicitOptions: ["input": .file(sourceURL), "output": .file(outputURL)],
            defaultOptions: [:],
            resolvedOptions: ["input": .file(sourceURL), "output": .file(outputURL), "caller": .string("cli")],
            runtimeIdentity: ProvenanceRuntimeIdentity(
                appVersion: "test-version", executablePath: "/tmp/lungfish-test",
                operatingSystemVersion: "test-os", architecture: "test-arch"
            )
        )
    }
}
