// ONTImportExFATTests.swift - An ONT import's ownership checks hold on ExFAT and under its rename fallback (F-TGCLUMP round 4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// SWIFT RECHECK 3 SF1. Round 3 takes each output's identity in staging and keeps it only when the output still has it
// after `PortableRename.exclusive`. EXTERNAL-VOLUMES.md measured that ExFAT keeps a renamed file's number, but not a
// renamed folder's, and on ExFAT the exclusive rename takes its reservation fallback. If a folder got a new number
// there, every ONT import into an ExFAT project would stop with "another import replaced it". These tests measure it.
// - The real-volume test reads LUNGFISH_EXFAT_TEST_ROOT and skips when it is unset (EXTERNAL-VOLUMES.md, How to test).
//   `scripts/testing/exfat-tests.sh ONTImportExFAT` makes the volume.
// - The fallback test runs on any disk under `PortableRename.simulatingUnsupportedFlags`.

import Foundation
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow
import XCTest

final class ONTImportExFATTests: XCTestCase {

    private enum Planted: Error { case failure }

    /// One bundle folder and one record file published and rolled back in `root`, plus a whole import there and one
    /// that fails at its run record. Returns whether a renamed folder kept its number, for the log line.
    private func publishAndRollBack(in root: URL) async throws -> Bool {
        let workflow = ONTImportWorkflow()
        let outputURL = root.appendingPathComponent("Imports/run", isDirectory: true)
        let bundle = outputURL.appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
        let plan = workflow.makeRollbackPlan(outputDirectory: outputURL, plannedBundleURLs: [bundle])
        let staged = plan.stagingOutputDirectory.appendingPathComponent(bundle.lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        try Data("@r1\nACGT\n+\n!!!!\n".utf8).write(to: staged.appendingPathComponent("reads.fastq"))
        try Data("{}".utf8).write(to: plan.stagingOutputDirectory.appendingPathComponent(DemultiplexManifest.filename))
        let before = ONTImportWorkflow.FileIdentity(of: staged)

        var publication = ONTImportWorkflow.Publication()
        try workflow.publishStagedOutputs(plan, publication: &publication)
        let kept = before != nil && ONTImportWorkflow.FileIdentity(of: bundle) == before
        XCTAssertTrue(publication.moved.allSatisfy { $0.identity != nil }, "an output lost its identity in the move: \(publication.moved)")
        XCTAssertNoThrow(try publication.requireOwned(bundle), "the published bundle reads as replaced")
        XCTAssertNotNil(publication.createdOutputDirectory)

        let left = workflow.rollback(plan, publication: publication)
        XCTAssertTrue(left.isEmpty, "the rollback left \(left)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: bundle.path), "the rollback kept the bundle folder")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path), "the rollback kept the folder it made")

        // A whole import publishes and passes every ownership check, and one that fails at its run record removes all.
        let source = root.appendingPathComponent("fastq_pass/barcode01", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try "@r1 runid=t\nACGT\n+\n!!!!\n@r2 runid=t\nTTGA\n+\n!!!!\n"
            .write(to: source.appendingPathComponent("chunk_0.fastq"), atomically: true, encoding: .utf8)
        let sourceURL = source.deletingLastPathComponent()
        let published = root.appendingPathComponent("Imports/published", isDirectory: true)
        let result = try await ONTImportWorkflow().importDirectory(
            config: config(sourceURL, published), context: context(sourceURL, published)
        ) { _, _ in }
        XCTAssertEqual(result.importResult.bundleURLs.count, 1)

        let failing = root.appendingPathComponent("Imports/failing", isDirectory: true)
        let writer: ONTImportWorkflow.LayoutAwareProvenanceWriterClosure = { envelope, directory, layoutRoot in
            if !directory.path.contains(".ont-import-staging-"), directory.lastPathComponent == "failing" { throw Planted.failure }
            return try ProvenanceWriter().write(envelope, to: directory, bundleLayoutRoot: layoutRoot)
        }
        do {
            _ = try await ONTImportWorkflow(layoutAwareProvenanceWriter: writer)
                .importDirectory(config: config(sourceURL, failing), context: context(sourceURL, failing)) { _, _ in }
            XCTFail("the planted failure must fail the import")
        } catch {
            XCTAssertTrue(error is Planted, "the rollback left something: \(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: failing.path), "the failed import left its folder")
        return kept
    }

    /// On a real ExFAT volume. Skips unless LUNGFISH_EXFAT_TEST_ROOT names one.
    func testAPublishedBundleKeepsItsIdentityAndTheRollbackRemovesItsFolderOnExFAT() async throws {
        guard let rootPath = ProcessInfo.processInfo.environment["LUNGFISH_EXFAT_TEST_ROOT"], !rootPath.isEmpty else {
            throw XCTSkip("Set LUNGFISH_EXFAT_TEST_ROOT to an ExFAT volume (scripts/testing/exfat-tests.sh)")
        }
        let root = URL(fileURLWithPath: rootPath).appendingPathComponent("ont-exfat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let kept = try await publishAndRollBack(in: root)
        print("ONT-EXFAT-IDENTITY volume=exfat folderKeptItsNumber=\(kept)")
    }

    /// On the normal disk, with every exclusive rename taking the fallback ExFAT makes it take.
    func testAPublishedBundleKeepsItsIdentityUnderTheExFATRenameFallback() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ont-fallback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let kept = try await PortableRename.simulatingUnsupportedFlags {
            try await publishAndRollBack(in: root)
        }
        print("ONT-EXFAT-IDENTITY volume=fallback folderKeptItsNumber=\(kept)")
    }

    private func config(_ sourceURL: URL, _ outputURL: URL) -> ONTImportConfig {
        ONTImportConfig(sourceDirectory: sourceURL, outputDirectory: outputURL, maxConcurrentBarcodes: 1, storageMode: .flattened)
    }

    private func context(_ sourceURL: URL, _ outputURL: URL) -> ONTImportWorkflow.CommandContext {
        let argv = ["lungfish", "fastq", "import-ont", sourceURL.path, "--output", outputURL.path]
        return ONTImportWorkflow.CommandContext(
            caller: .cli, workflowName: "lungfish fastq import-ont", workflowVersion: "test-version",
            toolName: "lungfish fastq import-ont", toolVersion: "test-version", argv: argv, durableReplayArgv: argv,
            reproducibleCommand: argv.joined(separator: " "),
            explicitOptions: ["input": .file(sourceURL), "output": .file(outputURL)], defaultOptions: [:],
            resolvedOptions: ["input": .file(sourceURL), "output": .file(outputURL), "caller": .string("cli")],
            runtimeIdentity: ProvenanceRuntimeIdentity(
                appVersion: "test-version", executablePath: "/tmp/lungfish-test",
                operatingSystemVersion: "test-os", architecture: "test-arch"
            )
        )
    }
}
