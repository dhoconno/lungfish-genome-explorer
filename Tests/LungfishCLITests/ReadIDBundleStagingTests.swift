// ReadIDBundleStagingTests.swift - Bundle names and private read-ID intermediates
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishTestSupport
@testable import LungfishWorkflow
import XCTest
@testable import LungfishCLI

final class ReadIDBundleStagingTests: XCTestCase {
    private func command(in parent: URL, options: [String]) throws -> ExtractReadsSubcommand {
        try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", parent.appendingPathComponent("missing.ids").path,
            "--source", parent.appendingPathComponent("missing.fastq").path,
            "--output", parent.appendingPathComponent("requested.fastq").path
        ] + options)
    }

    func testBothBundleFlagsRefuseOccupiedDestinationBeforeReadingIDs() async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-occupied")
        defer { TestTempDirectory.cleanup(root) }
        let parent = root.resolvingSymlinksInPath()
        let fm = FileManager.default
        for (name, options) in [("requested", ["--bundle"]), ("other name", ["--bundle-name", "other name"])] {
            let leaf = ExtractionBundleNaming.bundleName(source: name, selection: "extract") + ".lungfishfastq"
            let existing = parent.appendingPathComponent(leaf, isDirectory: true)
            try fm.createDirectory(at: existing, withIntermediateDirectories: false)
            let marker = existing.appendingPathComponent("first-run")
            let bytes = Data("original".utf8)
            try bytes.write(to: marker, options: .withoutOverwriting)
            let before = Set(try fm.contentsOfDirectory(atPath: parent.path))
            let request = try command(in: parent, options: options)
            do {
                _ = try await request.extract()
                XCTFail("Expected an occupied bundle refusal for \(leaf)")
            } catch let refusal as ExtractReadsRefusal {
                XCTAssertTrue(refusal.message.contains(leaf), refusal.message)
            }
            XCTAssertEqual(try Data(contentsOf: marker), bytes)
            XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: parent.path)), before)
        }
    }

    func testFailedInputCleansUpWithoutTouchingLooseFASTQOrCompanions() async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-input")
        defer { TestTempDirectory.cleanup(root) }
        let parent = root.resolvingSymlinksInPath()
        let file = parent.appendingPathComponent("requested.fastq.gz")
        let reserved = [file] + ProvenancePublicationArtifacts.fileSidecarArtifacts(for: file)
        for url in reserved { try Data(url.lastPathComponent.utf8).write(to: url, options: .withoutOverwriting) }
        let fm = FileManager.default
        let before = Set(try fm.contentsOfDirectory(atPath: parent.path))
        let request = try command(in: parent, options: ["--bundle-name", "fresh"])
        do {
            _ = try await request.extract()
            XCTFail("Expected a missing ID input refusal")
        } catch let refusal as ExtractReadsRefusal {
            XCTAssertTrue(refusal.message.contains("missing.ids"), refusal.message)
        }
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: parent.path)), before)
        for url in reserved { XCTAssertEqual(try Data(contentsOf: url), Data(url.lastPathComponent.utf8)) }
    }

    func testPrivatePayloadMovesToBundleWhileLooseFileSurvives() async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-distinct")
        defer { TestTempDirectory.cleanup(root) }
        let parent = root.resolvingSymlinksInPath()
        let file = parent.appendingPathComponent("requested.fastq.gz")
        let old = Data("prior loose payload".utf8)
        try old.write(to: file, options: .withoutOverwriting)
        let request = try command(in: parent, options: ["--bundle"])
        let stage = try XCTUnwrap(ReadIDBundleStaging(for: request, directory: parent, base: "requested"))
        defer { stage.discard() }
        let payload = stage.directory.appendingPathComponent(file.lastPathComponent)
        // Gzip of a single synthetic FASTQ marker. No managed tool is needed.
        let marker = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/3MoKMpPStU15PIDAi5tLkUg4AIAH/UhfBUAAAA="))
        try marker.write(to: payload, options: .withoutOverwriting)
        XCTAssertThrowsError(try stage.checkPayloads(ReadExtractionResult(fastqURLs: [file], readCount: 1, pairedEnd: false)))
        let result = ReadExtractionResult(fastqURLs: [payload], readCount: 1, pairedEnd: false)
        try stage.checkPayloads(result)
        let bundle = try await ReadExtractionService().createBundle(
            from: result, sourceName: "requested", selectionDescription: "extract",
            metadata: ExtractionMetadata(sourceDescription: "requested", toolName: "fixture"), in: parent
        )
        let published = bundle.appendingPathComponent(file.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: published), marker)
        XCTAssertEqual(try Data(contentsOf: file), old)
        XCTAssertFalse(FileManager.default.fileExists(atPath: payload.path))
    }

    func testCleanupDoesNotRemoveAReplacementDirectory() throws {
        let root = try TestTempDirectory.make(prefix: "bundle-stage-identity")
        defer { TestTempDirectory.cleanup(root) }
        let parent = root.resolvingSymlinksInPath()
        let request = try command(in: parent, options: ["--bundle"])
        let stage = try XCTUnwrap(ReadIDBundleStaging(for: request, directory: parent, base: "requested"))
        let fm = FileManager.default
        try fm.moveItem(at: stage.directory, to: parent.appendingPathComponent("parked", isDirectory: true))
        try fm.createDirectory(at: stage.directory, withIntermediateDirectories: false)
        let marker = stage.directory.appendingPathComponent("other")
        try Data("other".utf8).write(to: marker)
        let result = ReadExtractionResult(fastqURLs: [marker], readCount: 1, pairedEnd: false)
        XCTAssertThrowsError(try stage.checkPayloads(result))
        stage.discard()
        XCTAssertEqual(try Data(contentsOf: marker), Data("other".utf8))
    }

    func testFailedRestoreRetainsBothPrivateFoldersWhileOrdinaryRefusalCleansUp() async throws {
        for occupied in [false, true] {
            let root = try TestTempDirectory.make(prefix: "bundle-restore")
            defer { TestTempDirectory.cleanup(root) }
            let parent = root.resolvingSymlinksInPath()
            let request = try command(in: parent, options: ["--bundle"])
            var staging = try ReadIDBundleStaging(for: request, directory: parent, base: "requested")
            let scratch = try XCTUnwrap(staging?.directory)
            let source = scratch.appendingPathComponent("requested.fastq.gz")
            let initial = Data("new extraction".utf8)
            try initial.write(to: source, options: .withoutOverwriting)

            let destination = try ReadExtractionService.availableBundleURL(
                sourceName: "requested", selectionDescription: "extract", in: parent
            )
            var serviceStage = try StagedReadExtractionBundle(destination: destination)
            let retained = serviceStage.directory
            try serviceStage.movePayloads([source])

            // A late claimant owns the final bundle. In the second case another file
            // also appeared at the original path, so rollback must leave it alone.
            let fm = FileManager.default
            let marker = destination.appendingPathComponent("winner")
            try fm.createDirectory(at: destination, withIntermediateDirectories: false)
            try Data("first".utf8).write(to: marker, options: .withoutOverwriting)
            let other = Data("other owner".utf8)
            if occupied { try other.write(to: source, options: .withoutOverwriting) }
            do {
                defer { staging?.discard() }
                _ = try await ReadIDBundleStaging.publish(retainingOnRecovery: &staging) {
                    do {
                        try serviceStage.publish()
                        return destination
                    } catch {
                        try serviceStage.restore(after: error)
                    }
                }
                XCTFail("Expected the late claimant to keep the destination")
            } catch let recovery as ScientificPublicationRecoveryRequired {
                XCTAssertTrue(occupied)
                XCTAssertEqual(recovery.recoveryURLs, [retained])
            } catch LungfishWorkflow.ExtractionError.bundleCreationFailed(let reason) {
                XCTAssertFalse(occupied)
                XCTAssertFalse(reason.isEmpty)
            }

            XCTAssertEqual(try Data(contentsOf: marker), Data("first".utf8))
            if occupied {
                XCTAssertEqual(try Data(contentsOf: source), other)
                XCTAssertEqual(try Data(contentsOf: retained.appendingPathComponent(source.lastPathComponent)), initial)
            } else {
                XCTAssertFalse(fm.fileExists(atPath: scratch.path))
                XCTAssertFalse(fm.fileExists(atPath: retained.path))
            }
        }
    }
}
