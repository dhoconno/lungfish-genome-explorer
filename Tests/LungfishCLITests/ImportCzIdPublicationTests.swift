// ImportCzIdPublicationTests.swift - A completed import wins a late project name collision
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import CryptoKit
import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ImportCzIdPublicationTests: XCTestCase {
    private let sample = "Shared Sample"

    /// Publish a real, distinguishable result through folder discovery, including all its records.
    private func publishWinner(in root: URL) async throws -> URL {
        let project = root.appendingPathComponent("Trial.lungfish", isDirectory: true)
        let source = project.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let report = "tax_id\tname\trank\tnt_count\n1\troot\troot\t7\n900000001\tWinner\tspecies\t7\n"
        try Data(report.utf8).write(to: source.appendingPathComponent("taxon_report.tsv"), options: .withoutOverwriting)
        let command = try ImportCommand.CzIdSubcommand.parse([
            source.path, "--project", project.path, "--sample-name", sample, "--quiet",
        ])
        try await command.run()
        let folder = project.appendingPathComponent("Classifications", isDirectory: true)
        let bundle = folder.appendingPathComponent("Shared-Sample.lungfishtax", isDirectory: true)
        let entries = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(entries.filter { !$0.hasPrefix("._") }, [bundle.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent("classification.czid.tsv")), Data(report.utf8))
        let loaded = try ClassificationResult.load(from: bundle)
        XCTAssertEqual(loaded.tree.node(taxId: 900000001)?.readsDirect, 7)
        return bundle
    }

    func testFolderImportRecordsOnlyPublishedPaths() async throws {
        let root = try TestTempDirectory.make(prefix: "czid-publication").standardizedFileURL
        defer { TestTempDirectory.cleanup(root) }
        let bundle = try await publishWinner(in: root)
        let payload = bundle.appendingPathComponent("classification.czid.tsv")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // Decode the saved URLs directly. Loading via ClassificationResult can relocate a stale URL in memory.
        let stored = try decoder.decode(
            PersistedClassificationResult.self,
            from: Data(contentsOf: bundle.appendingPathComponent("classification-result.json"))
        )
        XCTAssertEqual(stored.reportPath, "classification.kreport")
        XCTAssertEqual(stored.outputPath, payload.lastPathComponent)
        XCTAssertEqual(stored.config.inputFiles.map(\.path), [payload.path])
        XCTAssertEqual(stored.config.outputDirectory.path, bundle.path)
        XCTAssertEqual(stored.config.databasePath.path, bundle.path)
        let manifest = try decoder.decode(
            CzIdImportManifest.self,
            from: Data(contentsOf: bundle.appendingPathComponent("cz-id-manifest.json"))
        )
        XCTAssertEqual(manifest.sourceFiles.map(\.path), [payload.path])

        let names = [
            "classification.kreport", "classification.czid.tsv", "cz-id-manifest.json", "classification-result.json",
        ]
        let outputs = names.map { bundle.appendingPathComponent($0) }
        let run = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: bundle))
        let rollupURL = bundle.appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName)
            .appendingPathComponent(ProvenanceWriter.bundleRollupFilename)
        let rollup = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: rollupURL))
        XCTAssertEqual(run.id, rollup.id)
        for record in [run, rollup] {
            XCTAssertEqual(record.outputs.map(\.path).sorted(), outputs.map(\.path).sorted())
            XCTAssertEqual(record.options.resolvedDefaults["outputDirectory"]?.fileValue?.path, bundle.path)
            XCTAssertEqual(record.options.resolvedDefaults["reportPayload"]?.fileValue?.path, payload.path)
        }
        for url in outputs {
            let sidecar = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(for: url, inBundle: bundle))
            let focused = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: sidecar))
            XCTAssertEqual(focused.id, run.id)
            XCTAssertEqual(focused.outputs.map(\.path), [url.path])
            XCTAssertEqual(focused.steps.flatMap { $0.outputs.map(\.path) }, [url.path])
            let bytes = try Data(contentsOf: url)
            let digest = CryptoKit.SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(focused.output?.checksumSHA256, digest)
        }
    }

    func testCompletedRivalAfterSuccessfulVacancyCheckStaysIntact() async throws {
        let root = try TestTempDirectory.make(prefix: "czid-rival").standardizedFileURL
        defer { TestTempDirectory.cleanup(root) }
        let bundle = try await publishWinner(in: root)
        let folder = bundle.deletingLastPathComponent()
        let project = folder.deletingLastPathComponent()
        let owner = try FileSystemObjectIdentity.noFollow(bundle)
        let run = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: bundle))
        XCTAssertEqual(run.status, .completed)
        let original = try snapshot(folder)
        let parked = root.appendingPathComponent("parked", isDirectory: true)
        try FileManager.default.moveItem(at: bundle, to: parked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bundle.path))

        let other = root.appendingPathComponent("other.tsv")
        let report = "tax_id\tname\trank\tnt_count\n1\troot\troot\t3\n900000002\tOther\tspecies\t3\n"
        try Data(report.utf8).write(to: other, options: .withoutOverwriting)
        let command = try ImportCommand.CzIdSubcommand.parse([
            other.path, "--project", project.path, "--sample-name", sample, "--quiet",
        ])
        do {
            try await command.run(recheckVacancy: { url in
                try ImportCommand.CzIdSubcommand.requireVacantBundle(url)
                // A competing import publishes after the last successful check, at its original address.
                guard url.path == bundle.path else { throw CocoaError(.fileWriteUnknown) }
                try FileManager.default.moveItem(at: parked, to: url)
            })
            XCTFail("A second command reported success for a completed import's name")
        } catch let code as ExitCode {
            XCTAssertEqual(code.rawValue, 4)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: parked.path))
        XCTAssertEqual(try FileSystemObjectIdentity.noFollow(bundle), owner)
        let after = try snapshot(folder)
        XCTAssertEqual(after.keys.sorted(), original.keys.sorted())
        for (key, bytes) in original {
            XCTAssertTrue(after[key] == bytes, "Missing or changed: \(key)")
        }
        let retained = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: bundle))
        XCTAssertEqual(retained.id, run.id)
        let loaded = try ClassificationResult.load(from: bundle)
        XCTAssertEqual(loaded.tree.node(taxId: 900000001)?.readsDirect, 7)
        XCTAssertNil(loaded.tree.node(taxId: 900000002))
    }

    /// Include otherwise invisible records, empty folders and any unremoved temporary siblings.
    private func snapshot(_ folder: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for name in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            let item = folder.appendingPathComponent(name)
            let values = try item.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw CocoaError(.fileReadUnknown) }
            if values.isDirectory == true {
                files[name + "/"] = Data()
            } else {
                guard values.isRegularFile == true else { throw CocoaError(.fileReadUnknown) }
                // A companion can appear at any depth. Keep hidden records and all directories.
                if item.lastPathComponent.hasPrefix("._") { continue }
                files[name] = try Data(contentsOf: item)
            }
        }
        return files
    }
}
