// FASTQAutoBundleOwnershipTests.swift
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishOperations
import LungfishTestSupport
import LungfishWorkflow

final class FASTQAutoBundleOwnershipTests: XCTestCase {
    // Immutable hook. Both writers run synchronously, and the competing writer uses its own manager.
    private final class PublishAfterMove: FileManager, @unchecked Sendable {
        let trigger: URL
        let publish: @Sendable () throws -> Void

        init(trigger: URL, publish: @escaping @Sendable () throws -> Void) {
            self.trigger = trigger.standardizedFileURL
            self.publish = publish
            super.init()
        }

        override func moveItem(at srcURL: URL, to dstURL: URL) throws {
            try super.moveItem(at: srcURL, to: dstURL)
            if srcURL.standardizedFileURL == trigger { try publish() }
        }
    }

    func testLateSiblingPreservesWinnerAndRestoresOnlyOurLooseReadsAndMetadata() throws {
        try checkLateSibling(reusing: nil)
    }

    func testLateSiblingAndNewLooseMetadataKeepOriginalPairTogetherForRecovery() throws {
        try checkLateSibling(reusing: .metadata)
    }

    func testLateSiblingAndNewLooseReadsKeepOriginalPairTogetherForRecovery() throws {
        try checkLateSibling(reusing: .reads)
    }

    private enum ReusedPath { case metadata, reads }

    private func checkLateSibling(reusing path: ReusedPath?) throws {
        let root = try TestTempDirectory.make(prefix: "AutoBundleOwnership")
        defer { TestTempDirectory.cleanup(root) }
        let donor = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: donor, withIntermediateDirectories: false)
        let source = root.appendingPathComponent("sample.fastq")
        let competing = donor.appendingPathComponent(source.lastPathComponent)
        let metadata = FASTQMetadataStore.metadataURL(for: source)
        let bundle = root.appendingPathComponent("sample.\(FASTQBundle.directoryExtension)", isDirectory: true)
        let originalReads = Data("@first\nACGT\n+\nIIII\n".utf8)
        let winningReads = Data("@other\nTGCA\n+\nIIII\n".utf8)
        let originalMetadata = Data(#"{"sample":"first"}"#.utf8)
        let winningMetadata = Data(#"{"sample":"other"}"#.utf8)
        try originalReads.write(to: source)
        try originalMetadata.write(to: metadata)
        try winningReads.write(to: competing)
        try winningMetadata.write(to: FASTQMetadataStore.metadataURL(for: competing))

        // Both originals have entered staging. Publish the same filenames at the contested URL
        // before the outer workflow attempts its real final move. No simulated move error.
        let witness = root.appendingPathComponent("winner-record.json")
        let replacement: (url: URL, bytes: Data)?
        switch path {
        case .metadata:
            let foreign = PersistedFASTQMetadata(downloadSource: "third")
            replacement = (metadata, try JSONEncoder().encode(foreign))
        case .reads:
            replacement = (source, Data("@third\nAAAA\n+\nIIII\n".utf8))
        case nil:
            replacement = nil
        }
        let manager = PublishAfterMove(trigger: metadata) {
            let winner = try FASTQAutoBundleWorkflow.wrapNakedFASTQ(
                sourceURL: competing, bundleURL: bundle, runtimeIdentity: .fixture(),
                provenanceWriter: ProvenanceWriter(signingProvider: nil)
            )
            try Data(contentsOf: winner.provenanceURL).write(to: witness, options: .withoutOverwriting)
            // A third writer now owns exactly one vacated path before rollback begins.
            if let replacement {
                try replacement.bytes.write(to: replacement.url, options: .withoutOverwriting)
            }
        }

        var recovery: ScientificPublicationRecoveryRequired?
        XCTAssertThrowsError(try FASTQAutoBundleWorkflow.wrapNakedFASTQ(
            sourceURL: source, bundleURL: bundle, runtimeIdentity: .fixture(),
            fileManager: manager, provenanceWriter: ProvenanceWriter(signingProvider: nil)
        )) { recovery = $0 as? ScientificPublicationRecoveryRequired }
        let record = try Data(contentsOf: witness)
        XCTAssertFalse(record.isEmpty)
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent(source.lastPathComponent)), winningReads)
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent(metadata.lastPathComponent)), winningMetadata)
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent(ProvenanceWriter.provenanceFilename)), record)
        guard let replacement else {
            XCTAssertEqual(try Data(contentsOf: source), originalReads)
            XCTAssertEqual(try Data(contentsOf: metadata), originalMetadata)
            return
        }

        XCTAssertEqual(try Data(contentsOf: replacement.url), replacement.bytes)
        let vacant = replacement.url == source ? metadata : source
        let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertFalse(entries.contains(vacant.lastPathComponent), "Never pair an original with a new occupant")
        let locations = try XCTUnwrap(recovery).recoveryURLs
        XCTAssertEqual(locations.count, 1, "Both originals must stay together in private recovery")
        let stage = try XCTUnwrap(locations.first)
        guard stage.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path,
              stage.standardizedFileURL.path != bundle.standardizedFileURL.path else {
            XCTFail("Expected a private sibling for recovery")
            return
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: stage.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            XCTFail("The reported recovery directory is missing or unsafe")
            return
        }
        let mode = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue & 0o077, 0)
        XCTAssertEqual(try Data(contentsOf: stage.appendingPathComponent(source.lastPathComponent)), originalReads)
        XCTAssertEqual(try Data(contentsOf: stage.appendingPathComponent(metadata.lastPathComponent)), originalMetadata)
    }
}
