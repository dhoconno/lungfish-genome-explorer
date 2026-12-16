// ONTImportPublicationTests.swift - An ONT import publishes, rolls back and counts only what it owns (F-TGCLUMP round 2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Fix round 2 of lane F-TGCLUMP answers the Codex recheck. Each test drives `ONTImportWorkflow` with a stand-in
// storage step or a provenance writer that fails at a chosen moment, so no tool runs.
// - S1. A rollback removes only an output this import moved, checked by its file identity, so a bundle another import
//   or a Replace put in its place stays.
// - S1. A rollback that cannot remove what it published says so, with the paths, and a failed import never removes an
//   output folder another import made.
// - S1. A storage step that leaves the original payload beside its output, stores more reads than the barcode was
//   assigned or disagrees with Trim Galore's report stops the import, so no read is counted twice or lost unseen.
// - S3. "Import complete" is said only once the import is published and its record written.
// - S3. A flattened payload of several gzip members, which flattening gzip chunks makes, is counted whole.

import Foundation
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
import XCTest

final class ONTImportPublicationTests: XCTestCase {
    private var tempDir: URL!

    private enum Planted: Error { case writerFailure }

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ont-publication-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        // A test may leave a folder that cannot be written, so every folder is made writable before removal.
        if let enumerator = FileManager.default.enumerator(at: tempDir, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDir.path)
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    // MARK: - S1: a rollback removes only what this import moved

    /// The record writer of the final pass, run after every output is published. It writes the staged pass as the
    /// import's own writer does, and on the first write of the final pass it runs `atFinalPass` and fails.
    private func writer(
        atFinalPass: @escaping @Sendable () throws -> Void
    ) -> ONTImportWorkflow.LayoutAwareProvenanceWriterClosure {
        let fired = LockedFlag()
        return { envelope, directory, layoutRoot in
            if !directory.path.contains(".ont-import-staging-"), fired.setOnce() {
                try atFinalPass()
                throw Planted.writerFailure
            }
            return try ProvenanceWriter().write(envelope, to: directory, bundleLayoutRoot: layoutRoot)
        }
    }

    /// Codex recheck S1. Import A publishes its bundle, a Replace or another import puts a new bundle under that name,
    /// and A's final record write fails. A's rollback once removed the replacement by its path. At e67de2f41 this
    /// fails with "the replacement bundle was removed".
    func testARollbackLeavesABundleAnotherImportPutInItsPlace() async throws {
        let sourceURL = try makeONTSource(chunks: ["chunk_0.fastq": ["r1", "r2"]])
        let outputURL = tempDir.appendingPathComponent("Imports/run", isDirectory: true)
        let bundleURL = outputURL.appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
        let marker = bundleURL.appendingPathComponent("replacement.txt")

        do {
            _ = try await ONTImportWorkflow(layoutAwareProvenanceWriter: writer {
                try FileManager.default.removeItem(at: bundleURL)
                try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: false)
                try Data("another import".utf8).write(to: marker)
            }).importDirectory(config: flattened(sourceURL, outputURL), context: makeContext(sourceURL, outputURL)) { _, _ in }
            XCTFail("the planted record failure must fail the import")
        } catch {
            XCTAssertTrue(error is Planted, "a rollback that removed all it owned rethrows the import's error, it threw \(error)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "the replacement bundle was removed")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: outputURL.appendingPathComponent(DemultiplexManifest.filename).path),
            "the failed import's own manifest is removed"
        )
    }

    /// Codex recheck S1. A rollback that cannot remove an output it published says so and names the path, where it
    /// once rethrew the import's error alone and left the output in the project unseen. At e67de2f41 this fails with
    /// "the error names no output left behind".
    func testARollbackThatCannotRemoveWhatItPublishedNamesWhatItLeft() async throws {
        let sourceURL = try makeONTSource(chunks: ["chunk_0.fastq": ["r1", "r2"]])
        let outputURL = tempDir.appendingPathComponent("Imports/locked", isDirectory: true)

        do {
            _ = try await ONTImportWorkflow(layoutAwareProvenanceWriter: writer {
                try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: outputURL.path)
            }).importDirectory(config: flattened(sourceURL, outputURL), context: makeContext(sourceURL, outputURL)) { _, _ in }
            XCTFail("the planted record failure must fail the import")
        } catch {
            let words = (error as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(words.contains("barcode01.lungfishfastq"), "the error names no output left behind: \(error)")
            XCTAssertTrue(words.contains("Remove"), "the error says what to do: \(words)")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: outputURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("barcode01.lungfishfastq").path))
    }

    /// Codex recheck S1 (and SWIFT R-B2). An import that fails before it publishes never removes the output folder,
    /// which another import may have made in the meantime. At e67de2f41 this fails with "the other import's folder
    /// was removed", since the rollback ran rmdir on a folder that was absent when the import began.
    func testAFailedImportKeepsAnOutputFolderAnotherImportMade() async throws {
        let sourceURL = try makeONTSource(chunks: ["chunk_0.fastq": ["r1", "r2"]])
        let outputURL = tempDir.appendingPathComponent("Imports/shared", isDirectory: true)

        do {
            _ = try await ONTImportWorkflow(optimizationRunner: { _, _, _ in
                try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
                throw Planted.writerFailure
            }).importDirectory(
                config: flattened(sourceURL, outputURL), context: makeContext(sourceURL, outputURL),
                optimization: .init(optimizeStorage: true, clumpingTool: .trimGalore)
            ) { _, _ in }
            XCTFail("the planted storage failure must fail the import")
        } catch {
            XCTAssertTrue(error is Planted, "\(error)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path), "the other import's folder was removed")
    }

    // MARK: - S3: "Import complete" comes last

    /// Codex recheck S3. The importer's "Import complete" waits until the import is published and its record written,
    /// so an import whose final record fails never says complete. At e67de2f41 this fails, since an import that bins
    /// nothing passed the word on as the importer said it, before staging was published.
    func testAnImportSaysCompleteOnlyOnceItIsPublished() async throws {
        let sourceURL = try makeONTSource(chunks: ["chunk_0.fastq": ["r1", "r2"]])
        let words = LockedWords()
        let failing = tempDir.appendingPathComponent("Imports/failing", isDirectory: true)
        _ = try? await ONTImportWorkflow(layoutAwareProvenanceWriter: writer {})
            .importDirectory(config: flattened(sourceURL, failing), context: makeContext(sourceURL, failing)) { words.append($1) }
        XCTAssertFalse(words.values.contains { $0.hasPrefix(ONTDirectoryImporter.completionPrefix) }, "\(words.values)")

        let saying = LockedWords()
        let published = tempDir.appendingPathComponent("Imports/published", isDirectory: true)
        _ = try await ONTImportWorkflow()
            .importDirectory(config: flattened(sourceURL, published), context: makeContext(sourceURL, published)) { saying.append($1) }
        XCTAssertEqual(saying.values.filter { $0.hasPrefix(ONTDirectoryImporter.completionPrefix) }.count, 1, "\(saying.values)")
        XCTAssertTrue(saying.values.last?.hasPrefix(ONTDirectoryImporter.completionPrefix) == true, "\(saying.values)")
    }

    // MARK: - S1: storage never counts a read twice or loses one unseen

    /// Imports a run folder of three reads through a stand-in Trim Galore step that runs `store` on each bundle and
    /// returns `steps`, and gives back the import's error, or nil when it succeeded.
    private func importThroughStandIn(
        into name: String,
        chunks: [String: [String]] = ["chunk_0.fastq": ["r1", "r2", "r3"]],
        steps: [ProvenanceStep] = [],
        store: @escaping @Sendable (URL) throws -> Void
    ) async throws -> (error: Error?, outputURL: URL) {
        let sourceURL = try makeONTSource(chunks: chunks)
        let outputURL = tempDir.appendingPathComponent(name, isDirectory: true)
        do {
            _ = try await ONTImportWorkflow(optimizationRunner: { bundle, _, _ in
                try store(bundle)
                return steps
            }).importDirectory(
                config: flattened(sourceURL, outputURL), context: makeContext(sourceURL, outputURL),
                optimization: .init(optimizeStorage: true, clumpingTool: .trimGalore)
            ) { _, _ in }
            return (nil, outputURL)
        } catch {
            return (error, outputURL)
        }
    }

    /// Codex recheck S1. The pipeline writes its output beside the payload and removes the payload. A payload that
    /// stays beside the output would be read again by every tool and counted twice, so the import stops and publishes
    /// nothing. At e67de2f41 the import succeeded and recounted five reads of three.
    func testAStorageStepThatLeavesTheOriginalPayloadStopsTheImport() async throws {
        let kept = fastqText("r1") + fastqText("r2")
        let (error, outputURL) = try await importThroughStandIn(into: "two-payloads") { bundle in
            try kept.write(to: bundle.appendingPathComponent("reads.clumped.fastq"), atomically: true, encoding: .utf8)
        }
        XCTAssertNotNil(error, "an import whose bundle holds the original and the output must fail")
        XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("reads.clumped.fastq") == true, "\(String(describing: error))")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("barcode01.lungfishfastq").path))
    }

    /// Codex recheck S1. A storage step that stores more reads than the barcode was assigned is an error, never a
    /// removal of zero. At e67de2f41 the import succeeded and recorded zero reads removed.
    func testAStorageStepThatStoresMoreReadsThanAssignedStopsTheImport() async throws {
        let extra = fastqText("r1") + fastqText("r2") + fastqText("r3") + fastqText("r4")
        let (error, outputURL) = try await importThroughStandIn(into: "more-reads") { bundle in
            let payload = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
            try extra.write(to: payload, atomically: true, encoding: .utf8)
        }
        XCTAssertNotNil(error, "four stored reads of three assigned must fail the import")
        let words = (error as? LocalizedError)?.errorDescription ?? ""
        XCTAssertTrue(words.contains("stores 4 reads") && words.contains("the 3 reads"), "the error names both counts: \(words)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("barcode01.lungfishfastq").path))
    }

    /// Codex recheck S1. The reads a bundle stores are checked against the reads Trim Galore's report says it wrote,
    /// which its step records. At e67de2f41 the import succeeded with two stored reads where the report said three.
    func testStoredReadsThatDisagreeWithTrimGaloresReportStopTheImport() async throws {
        let kept = fastqText("r1") + fastqText("r2")
        let reported = ProvenanceStep(toolName: "trim_galore", resolvedOptions: ["readsRead": .integer(3), "readsWritten": .integer(3)])
        let (error, _) = try await importThroughStandIn(into: "disagree", steps: [reported]) { bundle in
            let payload = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
            try kept.write(to: payload, atomically: true, encoding: .utf8)
        }
        XCTAssertNotNil(error, "a recount that disagrees with Trim Galore's report must fail the import")
        XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("Trim Galore") == true, "\(String(describing: error))")

        let agreeing = ProvenanceStep(toolName: "trim_galore", resolvedOptions: ["readsRead": .integer(3), "readsWritten": .integer(2)])
        let (none, _) = try await importThroughStandIn(into: "agree", steps: [agreeing]) { bundle in
            let payload = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
            try kept.write(to: payload, atomically: true, encoding: .utf8)
        }
        XCTAssertNil(none, "a recount that agrees with the report imports")
    }

    /// Codex recheck S3. Flattening gzip chunks joins them byte for byte, so the payload holds one gzip member per
    /// chunk. The importer counts every member, and the recount after a storage step that writes several members
    /// counts every member too. This is coverage, and it passes at e67de2f41.
    func testAPayloadOfSeveralGzipMembersIsCountedWhole() async throws {
        let parts = tempDir.appendingPathComponent("gzip-parts", isDirectory: true)
        try FileManager.default.createDirectory(at: parts, withIntermediateDirectories: true)
        var members: [String: Data] = [:]
        for (name, reads) in [("chunk_0", ["r1", "r2"]), ("chunk_1", ["r3"]), ("kept_0", ["r1"]), ("kept_1", ["r3"])] {
            let plain = parts.appendingPathComponent("\(name).fastq")
            try reads.map(fastqText).joined().write(to: plain, atomically: true, encoding: .utf8)
            let gz = parts.appendingPathComponent("\(name).fastq.gz")
            try await SystemToolProbe.gzip(plain, to: gz)
            members[name] = try Data(contentsOf: gz)
        }
        let barcode = tempDir.appendingPathComponent("fastq_pass/barcode01", isDirectory: true)
        try FileManager.default.createDirectory(at: barcode, withIntermediateDirectories: true)
        try XCTUnwrap(members["chunk_0"]).write(to: barcode.appendingPathComponent("chunk_0.fastq.gz"))
        try XCTUnwrap(members["chunk_1"]).write(to: barcode.appendingPathComponent("chunk_1.fastq.gz"))
        let keptMembers = try XCTUnwrap(members["kept_0"]) + XCTUnwrap(members["kept_1"])
        let outputURL = tempDir.appendingPathComponent("gzip-members", isDirectory: true)

        let result = try await ONTImportWorkflow(optimizationRunner: { bundle, _, _ in
            let payload = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
            XCTAssertEqual(payload.lastPathComponent, "reads.fastq.gz")
            try keptMembers.write(to: bundle.appendingPathComponent("reads.clumped.fastq.gz"))
            try FileManager.default.removeItem(at: payload)
            return []
        }).importDirectory(
            config: flattened(barcode.deletingLastPathComponent(), outputURL),
            context: makeContext(barcode.deletingLastPathComponent(), outputURL),
            optimization: .init(optimizeStorage: true, clumpingTool: .trimGalore)
        ) { _, _ in }

        XCTAssertEqual(result.importResult.manifest.barcodes.map(\.readCount), [3], "both members of the flattened payload")
        XCTAssertTrue(result.importResult.manifest.isAccountingBalanced)
        let bundle = try XCTUnwrap(result.importResult.bundleURLs.first)
        XCTAssertEqual(FASTQMetadataStore.load(for: bundle)?.computedStatistics?.readCount, 2, "both members of the stored payload")
        XCTAssertEqual(result.readsRemovedByStorage, 1)
    }

    // MARK: - Helpers

    private final class LockedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var set = false
        /// True the first time only.
        func setOnce() -> Bool { lock.withLock { defer { set = true }; return !set } }
    }

    private final class LockedWords: @unchecked Sendable {
        private let lock = NSLock()
        private var said: [String] = []
        func append(_ word: String) { lock.withLock { said.append(word) } }
        var values: [String] { lock.withLock { said } }
    }

    private func flattened(_ sourceURL: URL, _ outputURL: URL) -> ONTImportConfig {
        ONTImportConfig(sourceDirectory: sourceURL, outputDirectory: outputURL, maxConcurrentBarcodes: 1, storageMode: .flattened)
    }

    /// A run folder with one barcode whose chunk files hold the named reads.
    private func makeONTSource(chunks: [String: [String]]) throws -> URL {
        let sourceURL = tempDir.appendingPathComponent("fastq_pass", isDirectory: true)
        let barcodeURL = sourceURL.appendingPathComponent("barcode01", isDirectory: true)
        try FileManager.default.createDirectory(at: barcodeURL, withIntermediateDirectories: true)
        for (name, reads) in chunks {
            try reads.map(fastqText).joined().write(to: barcodeURL.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return sourceURL
    }

    private func fastqText(_ readID: String) -> String {
        "@\(readID) runid=test flow_cell_id=FLO-MIN sample_id=S1 barcode=barcode01\nACGT\n+\n!!!!\n"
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
