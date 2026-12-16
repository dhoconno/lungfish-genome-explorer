// FASTQOriginalRemovalConformanceTests.swift - An original the pipeline cannot remove stops the import (F-TGCLUMP round 2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Codex recheck S1. The pipeline removes its inputs once the stored file is checked. A removal that failed was once
// ignored, so an ONT bundle kept its payload beside the stored file and every later tool read both. The pipeline now
// stops with words that name the file. The test compresses with the managed compressor, so `Conformance` keeps it out
// of the unit tier. ONTImportPublicationTests is the stand-in beside it: a bundle that keeps its payload stops there.

import XCTest
@testable import LungfishWorkflow
import LungfishCore
import LungfishIO
import LungfishTestSupport

final class FASTQOriginalRemovalConformanceTests: XCTestCase {

    /// The input sits in a folder nobody may write, so its removal fails. At e67de2f41 the run succeeded and kept the
    /// input without a word.
    func testAnOriginalThePipelineCannotRemoveStopsTheRun() async throws {
        let runner = NativeToolRunner.shared
        if (try? await runner.toolPath(for: .bgzip)) == nil, (try? await runner.toolPath(for: .pigz)) == nil {
            try ToolAvailability.skipOrFail("Neither managed bgzip nor pigz is available")
        }
        let root = try TestTempDirectory.make(prefix: "original-removal")
        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let input = locked.appendingPathComponent("sample.fastq")
        try "@r1\nACGTACGTAC\n+\nIIIIIIIIII\n@r2\nTTGCAACGTA\n+\nIIIIIIIIII\n".write(to: input, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            TestTempDirectory.cleanup(root)
        }

        do {
            _ = try await FASTQIngestionPipeline().run(
                config: FASTQIngestionConfig(
                    inputFiles: [input],
                    outputDirectory: root.appendingPathComponent("out", isDirectory: true),
                    deleteOriginals: true,
                    qualityBinning: .none,
                    clumpingTool: .none
                ),
                progress: { _, _ in }
            )
            XCTFail("a run that cannot remove its input must say so")
        } catch {
            let words = (error as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(words.contains("sample.fastq"), "the error names the input: \(error)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: input.path), "the input is kept")
    }
}
