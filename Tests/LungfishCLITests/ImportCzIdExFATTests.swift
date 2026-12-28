// ImportCzIdExFATTests.swift - A completed import wins on an actual ExFAT volume
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import CryptoKit
import Darwin
import Foundation
import LungfishCore
import LungfishIO
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ImportCzIdExFATTests: XCTestCase {
    func testExFATPreservesCompleteWinnerAfterLatePublicationConflict() async throws {
        guard let volume = ProcessInfo.processInfo.environment["LUNGFISH_EXFAT_TEST_ROOT"], !volume.isEmpty else {
            throw XCTSkip("Use scripts/testing/exfat-tests.sh ImportCzIdExFATTests to supply an ExFAT scratch volume.")
        }
        try XCTSkipIf(ProcessInfo.processInfo.environment["LUNGFISH_SIMULATE_UNSUPPORTED_RENAME_FLAGS"] == "1",
                      "This case requires actual volume behavior.")
        try XCTSkipIf(ProvenanceSigningConfiguration.defaultProvider() != nil, "Use an unsigned test environment.")
        guard volume.hasPrefix("/"), volume != "/" else { throw CocoaError(.fileReadInvalidFileName) }
        let parent = Darwin.open(volume, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { Darwin.close(parent) }
        var fs = statfs()
        guard Darwin.fstatfs(parent, &fs) == 0 else { throw CocoaError(.fileReadUnknown) }
        let format = withUnsafeBytes(of: fs.f_fstypename) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard format == "exfat" else { throw XCTSkip("LUNGFISH_EXFAT_TEST_ROOT must be on ExFAT.") }

        let name = "czid-publication-\(UUID().uuidString)"
        let root = URL(fileURLWithPath: volume, isDirectory: true).appendingPathComponent(name, isDirectory: true)
        guard Darwin.mkdirat(parent, name, 0o700) == 0 else { throw CocoaError(.fileWriteUnknown) }
        var made = stat()
        guard Darwin.fstatat(parent, name, &made, AT_SYMLINK_NOFOLLOW) == 0,
              made.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileReadUnknown) }
        let child = Darwin.openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard child >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { Darwin.close(child) }
        var held = stat(), base = stat()
        guard Darwin.fstat(parent, &base) == 0, Darwin.fstat(child, &held) == 0,
              held.st_dev == made.st_dev, held.st_ino == made.st_ino,
              held.st_dev == base.st_dev, held.st_ino != base.st_ino else { throw CocoaError(.fileReadUnknown) }
        func owned() -> Bool {
            var entry = stat(), visible = stat()
            return Darwin.fstatat(parent, name, &entry, AT_SYMLINK_NOFOLLOW) == 0
                && Darwin.lstat(root.path, &visible) == 0
                && entry.st_mode & S_IFMT == S_IFDIR
                && entry.st_dev == held.st_dev && entry.st_ino == held.st_ino
                && visible.st_dev == held.st_dev && visible.st_ino == held.st_ino
        }
        guard owned(), try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty else {
            throw CocoaError(.fileReadUnknown)
        }
        defer {
            // Never remove a supplied parent or a replacement. Retain an ambiguous fixture for investigation.
            let allowed = Set(["Trial.lungfish", "other.tsv", "parked"])
            if owned(), let entries = try? FileManager.default.contentsOfDirectory(atPath: root.path),
               entries.allSatisfy({ allowed.contains($0) || $0.hasPrefix("._") }), owned() {
                let result = Darwin.removefileat(parent, name, nil, UInt32(REMOVEFILE_RECURSIVE))
                XCTAssertEqual(result, 0, "Could not remove this case's scratch directory")
            } else {
                XCTFail("Scratch identity or contents changed. Cleanup was withheld.")
            }
        }
        try await exercise(in: root.standardizedFileURL)
    }

    private func exercise(in root: URL) async throws {
        let project = root.appendingPathComponent("Trial.lungfish", isDirectory: true)
        let source = project.appendingPathComponent("Export", isDirectory: true)
        let report = source.appendingPathComponent("taxon_report.tsv")
        let other = root.appendingPathComponent("other.tsv")
        let fm = FileManager.default
        try fm.createDirectory(at: project, withIntermediateDirectories: false)
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        let header = "tax_id\tname\trank\tnt_count\n"
        let winner = Data((header + "1\troot\troot\t7\n900000001\tWinner\tspecies\t7\n").utf8)
        let rival = Data((header + "1\troot\troot\t3\n900000002\tOther\tspecies\t3\n").utf8)
        try winner.write(to: report, options: .withoutOverwriting)
        try rival.write(to: other, options: .withoutOverwriting)
        func command(_ input: URL) throws -> ImportCommand.CzIdSubcommand {
            try ImportCommand.CzIdSubcommand.parse([
                input.path, "--project", project.path, "--sample-name", "Shared Sample", "--quiet",
            ])
        }

        try await command(source).run()
        let folder = project.appendingPathComponent("Classifications", isDirectory: true)
        let bundle = folder.appendingPathComponent("Shared-Sample.lungfishtax", isDirectory: true)
        let identity = try FileSystemObjectIdentity.noFollow(bundle)
        let runID = try verify(bundle, winner: winner)
        let before = try snapshot(root)
        let parked = root.appendingPathComponent("parked", isDirectory: true)
        try fm.moveItem(at: bundle, to: parked)
        do {
            try await command(other).run(recheckVacancy: { url in
                try ImportCommand.CzIdSubcommand.requireVacantBundle(url)
                guard url.path == bundle.path else { throw CocoaError(.fileWriteUnknown) }
                // Restore the complete winner at its original address after the final successful check.
                try FileManager.default.moveItem(at: parked, to: url)
            })
            XCTFail("A late competitor replaced an already published result.")
        } catch let code as ExitCode {
            XCTAssertEqual(code.rawValue, 4)
        }
        XCTAssertFalse(fm.fileExists(atPath: parked.path))
        XCTAssertEqual(try FileSystemObjectIdentity.noFollow(bundle), identity)
        let after = try snapshot(root)
        XCTAssertEqual(after.keys.sorted(), before.keys.sorted())
        for (name, bytes) in before {
            XCTAssertTrue(after[name] == bytes, "Missing or changed entry: \(name)")
        }
        XCTAssertEqual(try verify(bundle, winner: winner), runID)
    }

    private func verify(_ bundle: URL, winner: Data) throws -> UUID {
        let parent = bundle.deletingLastPathComponent()
        let siblings = try FileManager.default.contentsOfDirectory(atPath: parent.path)
        XCTAssertEqual(siblings.filter { !$0.hasPrefix("._") }, [bundle.lastPathComponent])
        let payload = bundle.appendingPathComponent("classification.czid.tsv")
        XCTAssertEqual(try Data(contentsOf: payload), winner)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let stored = try decoder.decode(PersistedClassificationResult.self,
            from: Data(contentsOf: bundle.appendingPathComponent("classification-result.json")))
        let manifest = try decoder.decode(CzIdImportManifest.self,
            from: Data(contentsOf: bundle.appendingPathComponent("cz-id-manifest.json")))
        XCTAssertEqual(stored.reportPath, "classification.kreport")
        XCTAssertEqual(stored.outputPath, payload.lastPathComponent)
        XCTAssertEqual(stored.config.inputFiles.map(\.path), [payload.path])
        XCTAssertEqual(stored.config.outputDirectory.path, bundle.path)
        XCTAssertEqual(stored.config.databasePath.path, bundle.path)
        XCTAssertEqual(manifest.sourceFiles.map(\.path), [payload.path])
        XCTAssertEqual(manifest.sampleName, "Shared Sample")

        let outputs = ["classification.kreport", "classification.czid.tsv", "cz-id-manifest.json", "classification-result.json"]
            .map { bundle.appendingPathComponent($0) }
        let root = bundle.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let rollup = bundle.appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName)
            .appendingPathComponent(ProvenanceWriter.bundleRollupFilename)
        let run = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: root))
        let project = parent.deletingLastPathComponent()
        let source = project.appendingPathComponent("Export", isDirectory: true)
        let argv = ["lungfish-cli", "import", "cz-id", source.path, "--project", project.path, "--sample-name", "Shared Sample"]
        func check(_ sidecar: URL, files: [URL]) throws {
            let bytes = try Data(contentsOf: sidecar)
            XCTAssertNil(bytes.range(of: Data(".cz-id-".utf8)), "A recorded path still points inside staging")
            let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: sidecar))
            XCTAssertEqual(record.id, run.id)
            XCTAssertEqual(record.status, .completed)
            XCTAssertEqual(record.argv, argv)
            XCTAssertEqual(record.durableReplayArgv, argv)
            XCTAssertEqual(record.outputs.map(\.path).sorted(), files.map(\.path).sorted())
            XCTAssertEqual(record.steps.flatMap { $0.outputs.map(\.path) }.sorted(), files.map(\.path).sorted())
            XCTAssertEqual(record.options.resolvedDefaults["outputDirectory"]?.fileValue?.path, bundle.path)
            XCTAssertEqual(record.options.resolvedDefaults["reportPayload"]?.fileValue?.path, payload.path)
            for file in files {
                let recordFile = try XCTUnwrap(record.outputs.first { $0.path == file.path })
                let data = try Data(contentsOf: file)
                XCTAssertFalse(data.isEmpty)
                let digest = CryptoKit.SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                XCTAssertEqual(recordFile.checksumSHA256, digest)
                XCTAssertEqual(recordFile.fileSize, UInt64(data.count))
            }
        }
        try check(root, files: outputs)
        try check(rollup, files: outputs)
        for output in outputs {
            let focused = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(for: output, inBundle: bundle))
            try check(focused, files: [output])
        }
        let result = try ClassificationResult.load(from: bundle)
        XCTAssertEqual(result.tree.node(taxId: 900000001)?.readsDirect, 7)
        XCTAssertNil(result.tree.node(taxId: 900000002))
        return run.id
    }

    private func snapshot(_ root: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for name in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
            let item = root.appendingPathComponent(name)
            let info = try item.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            guard info.isSymbolicLink != true else { throw CocoaError(.fileReadUnknown) }
            if info.isDirectory == true {
                files[name + "/"] = Data()
            } else {
                guard info.isRegularFile == true else { throw CocoaError(.fileReadUnknown) }
                if item.lastPathComponent.hasPrefix("._") { continue }
                files[name] = try Data(contentsOf: item)
            }
        }
        return files
    }
}
