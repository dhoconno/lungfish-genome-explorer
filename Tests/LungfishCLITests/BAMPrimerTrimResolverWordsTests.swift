// BAMPrimerTrimResolverWordsTests.swift - bam primer-trim says why its resolver refused the source BAM
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X6-6, row BAM-PRIMER-TRIM-RESOLVER-WORDS (S3). The bundle's resolver refuses a track's
// `sourcePath` in two ways. A file that is not there is `missingFile`, and a path that leaves the bundle, such as
// `../outside/sample.sorted.bam`, is `validationFailed`. The command read both as "Source BAM missing on disk", so a
// path that leaves the bundle was reported as a missing file though the file was there. The command now keeps its
// words for the missing file and gives the resolver's own words, with the track, for any other refusal.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishCLI

final class BAMPrimerTrimResolverWordsTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bam-primer-trim-resolver-words-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// A bundle with one BAM track whose manifest names `sourcePath`, and a real BAM and index at
    /// `outside/sample.sorted.bam` beside the bundle folder.
    private func makeBundle(sourcePath: String) throws -> URL {
        let outside = tempDir.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("bam".utf8).write(to: outside.appendingPathComponent("sample.sorted.bam"))
        try Data("bai".utf8).write(to: outside.appendingPathComponent("sample.sorted.bam.bai"))

        let bundleURL = tempDir.appendingPathComponent("Bundle.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Bundle",
            identifier: "bundle.resolver-words",
            source: SourceInfo(organism: "Virus", assembly: "TestAssembly", database: "Test"),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln-1", name: "BAM", format: .bam, sourcePath: sourcePath, indexPath: sourcePath + ".bai"
                ),
            ]
        )
        try manifest.save(to: bundleURL)
        return bundleURL
    }

    /// The words of the refusal that the run ends in. The scheme names nothing, so a run that gets past the source
    /// BAM stops at the scheme and the helper fails the case.
    private func refusal(of bundleURL: URL) async throws -> String {
        let subcommand = try BAMCommand.PrimerTrimSubcommand.parse([
            "--bundle", bundleURL.path,
            "--alignment-track", "aln-1",
            "--scheme", tempDir.appendingPathComponent("absent.lungfishprimers").path,
            "--name", "Trimmed",
        ])
        do {
            _ = try await subcommand.executeForTesting { _ in }
            XCTFail("Expected the run to stop")
            return ""
        } catch {
            return error.localizedDescription
        }
    }

    /// Red at the base, which says "Source BAM missing on disk at ../outside/sample.sorted.bam." for a file that is there.
    func testAPathThatLeavesTheBundleIsRefusedInTheResolversWords() async throws {
        let message = try await refusal(of: makeBundle(sourcePath: "../outside/sample.sorted.bam"))
        XCTAssertFalse(message.contains("missing on disk"), "the file is there, so the words do not call it missing: \(message)")
        XCTAssertTrue(message.contains("alignment track 'aln-1'"), "the words name the track: \(message)")
        XCTAssertTrue(
            message.contains("Manifest path 'alignments[aln-1].sourcePath' is not a safe bundle-relative path: '../outside/sample.sorted.bam'"),
            "the words give the resolver's reason: \(message)"
        )
    }

    /// The green pin. A BAM that is not there keeps the words it has had.
    func testAnAbsentBAMStillSaysItIsMissing() async throws {
        let absent = tempDir.appendingPathComponent("gone/sample.sorted.bam").path
        let message = try await refusal(of: makeBundle(sourcePath: absent))
        XCTAssertEqual(message, "Source BAM missing on disk at \(absent).")
    }
}
