// ReadExtractionBundleCollisionTests.swift - A bundle name stays with its first owner
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

final class ReadExtractionBundleCollisionTests: XCTestCase {
    private static func makeBundle(_ files: [URL], in folder: URL, name: String = "Fixture") async throws -> URL {
        try await ReadExtractionService().createBundle(
            from: ExtractionResult(fastqURLs: files, readCount: files.count, pairedEnd: files.count == 2),
            sourceName: name, selectionDescription: "extract",
            metadata: ExtractionMetadata(sourceDescription: "synthetic", toolName: "test"), in: folder
        )
    }

    private func payload(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("\(name).fastq")
        try Data("@\(name)\nNNNN\n+\n!!!!\n".utf8).write(to: url, options: .withoutOverwriting)
        return url
    }

    private func contents(_ folder: URL) throws -> [String: Data] {
        var bytes: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            let file = folder.appendingPathComponent(path)
            if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                bytes[path] = try Data(contentsOf: file)
            }
        }
        return bytes
    }

    func testPrivateRecordFailureLocatesRestoredFASTQsAndRetainedMetadata() async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-record-recovery")
        defer { TestTempDirectory.cleanup(root) }
        let fm = FileManager.default
        let scratch = root.appendingPathComponent(".private-inputs", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
        let inputs = try [payload("one", in: scratch), payload("two", in: scratch)]
        let bytes = try inputs.map { try Data(contentsOf: $0) }
        do {
            _ = try await ReadExtractionService().createRecordedBundle(
                from: ExtractionResult(fastqURLs: inputs, readCount: 2, pairedEnd: true),
                sourceName: "Fixture", selectionDescription: "extract",
                metadata: ExtractionMetadata(sourceDescription: "synthetic", toolName: "test"),
                in: root, runClock: ProvenanceRunClock()
            ) { stage in
                try Data("retained".utf8).write(to: stage.directory.appendingPathComponent("partial"),
                                              options: .withoutOverwriting)
                throw CocoaError(.fileWriteOutOfSpace)
            }
            XCTFail("A failed record write must not publish the bundle")
        } catch let recovery as ScientificPublicationRecoveryRequired {
            let folder = try XCTUnwrap(recovery.recoveryURLs.first)
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("partial")), Data("retained".utf8))
            XCTAssertEqual(Set(recovery.recoveryURLs.dropFirst()), Set(inputs))
            for source in inputs { XCTAssertTrue(recovery.localizedDescription.contains(source.path)) }
        }
        XCTAssertEqual(try inputs.map { try Data(contentsOf: $0) }, bytes)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("Fixture-extract.lungfishfastq").path))
    }

    func testSecondPayloadCannotReplaceFirstBundleOrItsMarker() async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-collision")
        defer { TestTempDirectory.cleanup(root) }
        let first = try payload("probe-1", in: root)
        let bundle = try await Self.makeBundle([first], in: root)
        XCTAssertEqual(bundle.lastPathComponent, "Fixture-extract.lungfishfastq")
        try Data("mine".utf8).write(to: bundle.appendingPathComponent("test-only-marker.txt"))
        let owner = try FileSystemObjectIdentity.noFollow(bundle)
        let before = try contents(bundle)
        let second = try payload("probe-2", in: root)
        let incoming = try Data(contentsOf: second)
        for name in ["Fixture", "Fixture@"] {
            do {
                _ = try await Self.makeBundle([second], in: root, name: name)
                XCTFail("Expected a collision for \(name)")
            } catch LungfishWorkflow.ExtractionError.bundleCreationFailed(let message) {
                XCTAssertTrue(message.contains(bundle.lastPathComponent))
            }
            XCTAssertEqual(try FileSystemObjectIdentity.noFollow(bundle), owner)
            XCTAssertEqual(try contents(bundle), before)
            XCTAssertEqual(try Data(contentsOf: second), incoming)
        }
    }

    func testDanglingDestinationLinkReservesName() async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-link")
        defer { TestTempDirectory.cleanup(root) }
        let file = try payload("candidate", in: root)
        let destination = try ReadExtractionService.availableBundleURL(
            sourceName: "Fixture", selectionDescription: "extract", in: root
        )
        try FileManager.default.createSymbolicLink(atPath: destination.path, withDestinationPath: "absent")
        do {
            _ = try await Self.makeBundle([file], in: root)
            XCTFail("Expected a refusal")
        } catch LungfishWorkflow.ExtractionError.bundleCreationFailed(let message) {
            XCTAssertTrue(message.contains(destination.lastPathComponent))
        }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: destination.path), "absent")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testMissingSecondSourceRestoresFirst() async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-rollback")
        defer { TestTempDirectory.cleanup(root) }
        let file = try payload("source", in: root)
        let before = try Data(contentsOf: file)
        do {
            _ = try await Self.makeBundle([file, root.appendingPathComponent("missing.fastq")], in: root)
            XCTFail("Expected an incomplete group to fail")
        } catch LungfishWorkflow.ExtractionError.bundleCreationFailed(_) {}
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [file.lastPathComponent])
    }

    func testLateClaimBeforeNativeAndFallbackRenamePreservesWinnerAndRestoresPayload() async throws {
        try await checkLateClaim(fallback: false, reclaimSource: false)
        try await checkLateClaim(fallback: true, reclaimSource: false)
        try await checkLateClaim(fallback: true, reclaimSource: true)
    }

    private func checkLateClaim(fallback: Bool, reclaimSource: Bool) async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-late")
        defer { TestTempDirectory.cleanup(root) }
        let source = try payload("incoming", in: root)
        let initial = try Data(contentsOf: source)
        let destination = try ReadExtractionService.availableBundleURL(
            sourceName: "Fixture", selectionDescription: "extract", in: root
        )
        let marker = destination.appendingPathComponent("external")
        let other = Data("other writer".utf8)
        let normal = fallback ? PortableRename.Operations.unsupportedFlags : PortableRename.Operations.darwin
        var racing = normal
        racing.nativeRename = { fromFD, from, toFD, to, flags in
            if String(cString: to) == destination.path {
                do {
                    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                    try other.write(to: marker, options: .withoutOverwriting)
                    if reclaimSource { try other.write(to: source, options: .withoutOverwriting) }
                } catch {
                    errno = EIO
                    return -1
                }
            }
            return normal.nativeRename(fromFD, from, toFD, to, flags)
        }
        do {
            _ = try await PortableRename.$overrideOperations.withValue(racing) {
                try await Self.makeBundle([source], in: root)
            }
            XCTFail("The later owner should win")
        } catch let recovery as ScientificPublicationRecoveryRequired {
            XCTAssertTrue(reclaimSource)
            let retained = try XCTUnwrap(recovery.recoveryURLs.first)
            XCTAssertEqual(try Data(contentsOf: retained.appendingPathComponent(source.lastPathComponent)), initial)
        } catch LungfishWorkflow.ExtractionError.bundleCreationFailed(let message) {
            XCTAssertFalse(reclaimSource)
            XCTAssertTrue(message.contains(destination.lastPathComponent))
        }
        XCTAssertEqual(try contents(destination), ["external": other])
        XCTAssertEqual(try Data(contentsOf: source), reclaimSource ? other : initial)
    }

    func testChangedPrivateStageCannotBeDeletedDuringRecovery() throws {
        let root = try TestTempDirectory.make(prefix: "bundle-ownership")
        defer { TestTempDirectory.cleanup(root) }
        let destination = root.appendingPathComponent("owner.lungfishfastq")
        var stage = try StagedReadExtractionBundle(destination: destination)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        XCTAssertThrowsError(try stage.publish())
        let marker = stage.directory.appendingPathComponent("other-writer")
        let bytes = Data("unrelated".utf8)
        try bytes.write(to: marker, options: .withoutOverwriting)
        do {
            try stage.restore(after: CocoaError(.fileWriteFileExists))
        } catch let failure as ScientificPublicationRecoveryRequired {
            XCTAssertEqual(failure.recoveryURLs, [stage.directory])
        }
        XCTAssertEqual(try Data(contentsOf: marker), bytes)
    }

    func testFallbackPublishesLayoutPathsAndPayloadDigestsAtFinalLocation() async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-final")
        defer { TestTempDirectory.cleanup(root) }
        let source = try payload("primary", in: root)
        let bundle = try await PortableRename.simulatingUnsupportedFlags {
            try await Self.makeBundle([source], in: root)
        }
        let payloadURL = bundle.appendingPathComponent(source.lastPathComponent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(FASTQMetadataStore.load(for: payloadURL)?.downloadSource, "read-extraction")
        let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: bundle))
        let focused = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(for: payloadURL, inBundle: bundle))
        let one = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: focused))
        XCTAssertEqual(one.id, record.id)
        XCTAssertEqual(one.output?.path, payloadURL.path)
        XCTAssertEqual(record.outputs.count, 2)
        for descriptor in record.outputs {
            let output = URL(fileURLWithPath: descriptor.path)
            XCTAssertEqual(output.deletingLastPathComponent().path, bundle.path)
            XCTAssertEqual(descriptor.checksumSHA256, try ProvenanceFileHasher.sha256(of: output))
        }
        XCTAssertEqual(record.steps.first?.outputs, record.outputs)
    }
}
