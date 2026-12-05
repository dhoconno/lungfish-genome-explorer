// VariantDeletionManifestCountTests.swift - A variant deletion keeps the manifest's stored variant count true
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// VDCNT (S1, preview-2026-11-24 ruling items 2 to 4). `lungfish-cli variants delete` and the Variants tab both run
// `VariantDeletionMutationService`, which wrote the record but never the manifest's `variant_count`, so the Inspector
// and `bundle info` read 9 for a track holding 8, and 9 for one holding 0. The service now recounts each edited track
// and saves the count in manifest.json inside the edit's rollback cover, and the record names the post-edit manifest.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class VariantDeletionManifestCountTests: XCTestCase {
    private static let trackID = "w4-impact"
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "variant-deletion-manifest-count")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(scratch)
    }

    func testDeletingOneRowThenEveryRowWritesTheCountToTheManifest() throws {
        let (bundleURL, databaseURL) = try makeNineVariantBundle()
        let service = VariantDeletionMutationService(toolName: "lungfish-cli", toolKind: "cli")
        let firstID = try XCTUnwrap(VariantDatabase(url: databaseURL).queryForTable().compactMap(\.id).min())

        let one = try service.deleteVariants(
            idsByTrack: [Self.trackID: [firstID]], bundleURL: bundleURL, targets: [target(databaseURL)]
        )
        XCTAssertEqual(one.totalDeleted, 1)
        XCTAssertEqual(try storedCount(in: bundleURL), 8, "the manifest must read the database's 8 after one row is deleted")

        let all = try service.deleteAllVariants(bundleURL: bundleURL, targets: [target(databaseURL)])
        XCTAssertEqual(all.totalDeleted, 8)
        XCTAssertEqual(try storedCount(in: bundleURL), 0, "the manifest must read 0 once every row is deleted")
    }

    func testTheRecordNamesThePostEditManifestAsAnOutput() throws {
        let (bundleURL, databaseURL) = try makeNineVariantBundle()
        let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename)
        let before = try ProvenanceFileDescriptor.file(url: manifestURL, format: .json, role: .input).checksumSHA256

        _ = try VariantDeletionMutationService(toolName: "lungfish-cli", toolKind: "cli")
            .deleteAllVariants(bundleURL: bundleURL, targets: [target(databaseURL)])

        let after = try ProvenanceFileDescriptor.file(url: manifestURL, format: .json, role: .output).checksumSHA256
        XCTAssertNotEqual(before, after)
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        let recorded = envelope.outputs.filter { $0.path.hasSuffix("/" + BundleManifest.filename) }
        XCTAssertEqual(recorded.map(\.checksumSHA256), [after], "the record must name manifest.json's post-edit digest")
        XCTAssertEqual(
            envelope.steps.last?.outputs.filter { $0.path.hasSuffix("/" + BundleManifest.filename) }.map(\.checksumSHA256),
            [after], "the edit's step must name manifest.json's post-edit digest"
        )
        XCTAssertTrue(
            envelope.files.contains { $0.role == .input && $0.path.hasSuffix("/" + BundleManifest.filename) && $0.checksumSHA256 == before },
            "manifest.json stays a context input at its pre-edit digest"
        )
    }

    func testAFailedRecordWriteLeavesTheOldManifestByteForByte() throws {
        let (bundleURL, databaseURL) = try makeNineVariantBundle()
        let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename)
        let original = try Data(contentsOf: manifestURL)
        let service = VariantDeletionMutationService(toolName: "lungfish-cli", toolKind: "cli") { _, _ in
            throw IntentionalManifestCountFailure.write
        }

        XCTAssertThrowsError(try service.deleteAllVariants(bundleURL: bundleURL, targets: [target(databaseURL)])) { error in
            XCTAssertTrue(error is IntentionalManifestCountFailure, "the rollback must finish and rethrow, not ask for recovery: \(error)")
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), original, "a failed edit must leave the old manifest byte for byte")
        XCTAssertEqual(try VariantDatabase(url: databaseURL).totalCount(), 9)
    }

    func testAFailedRecordPublicationLeavesTheOldManifestByteForByte() throws {
        let (bundleURL, databaseURL) = try makeNineVariantBundle()
        let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename)
        let recordURL = bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let original = try Data(contentsOf: manifestURL)
        let writer = ProvenanceWriter(publicationMutationDidOccur: { mutation in
            if mutation.affectedURLs.contains(recordURL) { throw IntentionalManifestCountFailure.write }
        }, signingProvider: nil)

        XCTAssertThrowsError(
            try VariantDeletionMutationService(toolName: "lungfish-cli", toolKind: "cli", provenanceWriter: writer)
                .deleteAllVariants(bundleURL: bundleURL, targets: [target(databaseURL)])
        ) { error in
            // The writer wraps the observer's error (ProvenanceWriterMutationAcceptedError).
            XCTAssertFalse(error is ScientificPublicationRecoveryRequired, "the rollback must finish and rethrow, not ask for recovery: \(error)")
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), original, "a failed edit must leave the old manifest byte for byte")
        XCTAssertEqual(try VariantDatabase(url: databaseURL).totalCount(), 9)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent("provenance/manifest.json.lungfish-provenance.json").path),
            "a failed edit must not leave the manifest's sidecar record"
        )
    }

    func testAFailedManifestSidecarPublicationRemovesTheSidecarAndKeepsTheOldManifest() throws {
        let (bundleURL, databaseURL) = try makeNineVariantBundle()
        let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename)
        let sidecarURL = bundleURL.appendingPathComponent("provenance/manifest.json.lungfish-provenance.json")
        let original = try Data(contentsOf: manifestURL)
        let writer = ProvenanceWriter(publicationMutationDidOccur: { mutation in
            if mutation.affectedURLs.contains(sidecarURL) { throw IntentionalManifestCountFailure.write }
        }, signingProvider: nil)

        XCTAssertThrowsError(
            try VariantDeletionMutationService(toolName: "lungfish-cli", toolKind: "cli", provenanceWriter: writer)
                .deleteAllVariants(bundleURL: bundleURL, targets: [target(databaseURL)])
        ) { error in
            XCTAssertFalse(error is ScientificPublicationRecoveryRequired, "the rollback must finish and rethrow, not ask for recovery: \(error)")
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), original, "a failed edit must leave the old manifest byte for byte")
        XCTAssertEqual(try VariantDatabase(url: databaseURL).totalCount(), 9)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecarURL.path), "a failed edit must not leave the manifest's sidecar record")
    }

    // MARK: - Fixture

    private func target(_ databaseURL: URL) -> VariantDeletionMutationTarget {
        VariantDeletionMutationTarget(trackId: Self.trackID, databaseURL: databaseURL, trackName: "W4 impact")
    }

    private func storedCount(in bundleURL: URL) throws -> Int? {
        try BundleManifest.load(from: bundleURL).variants.first { $0.id == Self.trackID }?.variantCount
    }

    /// One reference bundle whose manifest lists one variant track of nine variants, with `variant_count` 9 as import
    /// writes it.
    private func makeNineVariantBundle() throws -> (bundleURL: URL, databaseURL: URL) {
        let bundleURL = scratch.appendingPathComponent("w4.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(
            at: bundleURL.appendingPathComponent("variants", isDirectory: true), withIntermediateDirectories: true
        )
        let vcfURL = scratch.appendingPathComponent("w4.vcf")
        let rows = (1...9).map { "chr1\t\($0 * 100)\t.\tA\tG\t50\tPASS\tDP=10\tGT\t0/1" }
        try (["##fileformat=VCFv4.2", "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tSAMPLE_A"] + rows)
            .joined(separator: "\n").appending("\n").write(to: vcfURL, atomically: true, encoding: .utf8)
        let databaseURL = bundleURL.appendingPathComponent("variants/w4-impact.db")
        try VariantDatabase.createFromVCF(
            vcfURL: vcfURL, outputURL: databaseURL, parseGenotypes: true, sourceFile: "w4.vcf", progressHandler: nil
        )
        XCTAssertEqual(try VariantDatabase(url: databaseURL).totalCount(), 9)
        try BundleManifest(
            name: "w4",
            identifier: "org.lungfish.test.vdcnt",
            source: SourceInfo(organism: "Test", assembly: "w4"),
            variants: [VariantTrackInfo(
                id: Self.trackID, name: "W4 impact", path: "variants/w4-impact.db", indexPath: "variants/w4-impact.db",
                databasePath: "variants/w4-impact.db", variantType: .snp, variantCount: 9
            )]
        ).save(to: bundleURL)
        XCTAssertEqual(try storedCount(in: bundleURL), 9)
        return (bundleURL, databaseURL)
    }
}

private enum IntentionalManifestCountFailure: Error {
    case write
}
