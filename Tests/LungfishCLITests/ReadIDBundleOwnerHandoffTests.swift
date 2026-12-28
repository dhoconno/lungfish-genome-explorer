// ReadIDBundleOwnerHandoffTests.swift - A changed destination must never inherit the incoming selection
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishCLI

final class ReadIDBundleOwnerHandoffTests: XCTestCase {
    private func request(
        _ label: String, ids: [String], project: URL, output: URL
    ) throws -> (command: ExtractReadsSubcommand, selection: URL) {
        let input = project.appendingPathComponent("\(label).fastq")
        let selection = project.appendingPathComponent("\(label).txt")
        let records = ids.map { "@\($0)\nNNNN\n+\n!!!!\n" }.joined()
        try Data(records.utf8).write(to: input, options: .withoutOverwriting)
        try Data((ids.joined(separator: "\n") + "\n").utf8).write(to: selection, options: .withoutOverwriting)
        let command = try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", selection.path, "--source", input.path, "--quiet",
            "--bundle-name", "Fixture", "--output", output.appendingPathComponent("x.fastq").path
        ])
        return (command, selection)
    }

    // Include hidden provenance, signing companions, marker, layout and metadata.
    private func snapshot(_ directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: directory.path) {
            let item = directory.appendingPathComponent(path)
            let values = try item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey])
            guard values.isSymbolicLink != true else { throw CocoaError(.fileReadUnknown) }
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true else { throw CocoaError(.fileReadUnknown) }
            result[path] = try Data(contentsOf: item)
        }
        return result
    }

    private func recordURLs(_ payload: URL) throws -> [URL] {
        let bundle = payload.deletingLastPathComponent()
        return [
            bundle.appendingPathComponent(ProvenanceWriter.provenanceFilename),
            bundle.appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName)
                .appendingPathComponent(ProvenanceWriter.bundleRollupFilename),
            try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(for: payload, inBundle: bundle)),
            ProvenanceRecorder.fileSidecarURL(for: payload)
        ]
    }

    private func checkRecords(
        _ urls: [URL], against canonical: ProvenanceEnvelope, checksum: String,
        intended: URL, count: Int, requireSigned: Bool
    ) throws {
        var keys = Set<String>()
        let signed = requireSigned || !canonical.signatures.isEmpty
        for url in urls {
            let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: url))
            XCTAssertTrue(record.id == canonical.id && record.output?.checksumSHA256 == checksum)
            XCTAssertTrue(record.output?.path == intended.standardizedFileURL.path)
            XCTAssertTrue(record.options.explicit["readCount"] == .integer(count))
            XCTAssertTrue(record.argv == canonical.argv && record.durableReplayArgv == canonical.argv)
            let signature = ProvenanceSigningConfiguration.signatureURL(for: url)
            let key = ProvenanceSigningConfiguration.publicKeyURL(for: url)
            guard signed else {
                XCTAssertTrue(record.signatures.isEmpty)
                XCTAssertFalse(FileManager.default.fileExists(atPath: signature.path))
                XCTAssertFalse(FileManager.default.fileExists(atPath: key.path))
                continue
            }
            let verified = try ProvenanceSignatureVerifier.verify(provenanceURL: url)
            XCTAssertTrue(verified.isValid)
            keys.insert(verified.publicKeySHA256)
            XCTAssertEqual(record.signatures, [ProvenanceSignatureReference(
                provider: ProvenanceSigningConfiguration.localProviderID, provenanceSHA256: verified.provenanceSHA256,
                signaturePath: signature.lastPathComponent, publicKeyPath: key.lastPathComponent
            )])
        }
        XCTAssertEqual(keys.count, signed ? 1 : 0)
    }

    /// Requires managed SeqKit. A missing control or missed handoff is a failed probe.
    func testReplacingJustPublishedBundleDoesNotRelabelTheOtherOwnersReads() async throws {
        try await exercise(atRename: true, fallback: false)
    }

    func testReplacementImmediatelyAfterFallbackRenameDoesNotRelabelTheOtherOwnersReads() async throws {
        try await exercise(atRename: true, fallback: true)
    }

    func testCompetingOwnerDuringIncomingSelectionDigestIsPreserved() async throws {
        try await exercise(atRename: false, fallback: false)
    }

    private func exercise(atRename: Bool, fallback: Bool) async throws {
        let root = try TestTempDirectory.make(prefix: "read-owner-handoff")
        defer { TestTempDirectory.cleanup(root) }
        let project = root.resolvingSymlinksInPath().appendingPathComponent("Fixture.lungfish", isDirectory: true)
        let output = project.appendingPathComponent("Exports", isDirectory: true)
        let bundle = output.appendingPathComponent("Fixture-extract.lungfishfastq", isDirectory: true)
        let parked = project.appendingPathComponent("Parked.lungfishfastq", isDirectory: true)
        let displaced = project.appendingPathComponent("Displaced.lungfishfastq", isDirectory: true)
        let payload = bundle.appendingPathComponent("x.fastq.gz")
        let marker = bundle.appendingPathComponent("owner-marker")
        let proof = project.appendingPathComponent("handoff-observed")
        let fm = FileManager.default
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let original = try request("owner", ids: ["owner-1", "owner-2"], project: project, output: output)
        let incoming = try request("incoming", ids: ["incoming-1"], project: project, output: output)

        // Build the other owner's valid records at their actual destination, then put the tree aside intact.
        let control = try await original.command.extract()
        let originalRecord = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: bundle))
        let digest = try ProvenanceFileHasher.sha256(of: payload)
        let originalFocus = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: payload))
        guard control.outputs == [bundle.path], control.readCount == 2,
              originalRecord.options.explicit["readCount"] == .integer(2),
              originalRecord.output?.checksumSHA256 == digest, originalFocus.envelope.id == originalRecord.id,
              originalRecord.argv.contains(where: { ($0 as NSString).lastPathComponent == "owner.txt" }) else {
            return XCTFail("The original bundle did not establish the two-read control")
        }
        // Sign only the existing two-read control, without changing the command's provider.
        let ownerURLs = try recordURLs(payload)
        let writer = ProvenanceWriter(signingProvider: LocalProvenanceSigningProvider(privateKey: UUID().uuidString))
        for url in ownerURLs {
            let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(fromSidecar: url))
            try writer.write(record, toSidecar: url)
        }
        try Data("keep".utf8).write(to: marker, options: .withoutOverwriting)
        let before = try snapshot(bundle)
        let originalOwner = try FileSystemObjectIdentity.noFollow(bundle)
        try fm.moveItem(at: bundle, to: parked)

        let digestProof = project.appendingPathComponent("private-selection-digest")
        let trigger = incoming.selection.canonicalFilePath
        // Keep the original digest-time substitution on a vulnerable build. A safe build still
        // has a private stage at that point, so an intervening owner wins the empty name.
        let placeOwner: @Sendable () -> Void = {
            let files = FileManager.default
            do {
                if files.fileExists(atPath: bundle.path) {
                    try files.moveItem(at: bundle, to: displaced)
                }
                try files.moveItem(at: parked, to: bundle)
                try Data("observed".utf8).write(to: proof, options: .withoutOverwriting)
            } catch {
                XCTFail("The synthetic handoff did not complete")
            }
        }
        let observe: @Sendable (URL) -> Void = { url in
            let files = FileManager.default
            guard url.canonicalFilePath == trigger, files.fileExists(atPath: parked.path),
                  !files.fileExists(atPath: digestProof.path) else { return }
            if !files.fileExists(atPath: bundle.path) {
                do {
                    try Data("private".utf8).write(to: digestProof, options: .withoutOverwriting)
                } catch {
                    XCTFail("Could not witness recording before publication")
                }
            }
            if !atRename { placeOwner() }
        }

        // For the second intervention point, let the actual rename succeed, then substitute
        // the two-read owner before the caller resumes. Never synthesize a successful syscall.
        let normal = fallback ? PortableRename.Operations.unsupportedFlags : PortableRename.Operations.darwin
        var racing = normal
        racing.nativeRename = { fromFD, from, toFD, to, flags in
            let status = normal.nativeRename(fromFD, from, toFD, to, flags)
            if status == 0 && atRename && String(cString: to) == bundle.path { placeOwner() }
            return status
        }
        racing.ordinaryRename = { fromFD, from, toFD, to in
            let status = normal.ordinaryRename(fromFD, from, toFD, to)
            if status == 0 && atRename && String(cString: to) == bundle.path { placeOwner() }
            return status
        }
        let outcome: Result<ExtractReadsOutcome, any Error>
        do {
            let run = try await PortableRename.$overrideOperations.withValue(racing) {
                try await ProvenanceFileHasher.$readObserver.withValue(observe) {
                    try await ProvenanceDigestCache.scoped(ProvenanceDigestCache()) {
                        try await incoming.command.extract()
                    }
                }
            }
            outcome = .success(run)
        } catch {
            outcome = .failure(error)
        }

        guard fm.fileExists(atPath: proof.path), !fm.fileExists(atPath: parked.path),
              try FileSystemObjectIdentity.noFollow(bundle) == originalOwner else {
            return XCTFail("Missed the controlled handoff. This run cannot establish safety.")
        }
        let observed = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: bundle))
        let focused = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: payload))
        let incomingSelection = observed.argv.contains(where: { ($0 as NSString).lastPathComponent == "incoming.txt" })
        XCTAssertFalse(observed.output?.checksumSHA256 == digest && incomingSelection,
                       "The original payload digest now accompanies the incoming ID selection")
        XCTAssertTrue(observed.id == originalRecord.id && focused.envelope.id == originalRecord.id,
                      "The other owner's canonical or focused record changed")
        XCTAssertTrue(observed.options.explicit["readCount"] == .integer(2), "The two-read owner's count changed")
        XCTAssertTrue(try snapshot(bundle) == before, "Files inside the replacement bundle changed")
        try checkRecords(ownerURLs, against: originalRecord, checksum: digest, intended: payload, count: 2, requireSigned: true)
        switch outcome {
        case .success:
            XCTFail("The incoming run claimed a path now owned by a different result")
        case .failure(let error):
            XCTAssertFalse(error is CancellationError, "A directory replacement is not a cancellation")
            XCTAssertTrue(CLIFailureWords.describe(error).contains(bundle.lastPathComponent),
                          "The conflict should identify the bundle that changed")
        }
        XCTAssertTrue(fm.fileExists(atPath: digestProof.path), "The ID digest must precede publication")
        guard atRename else {
            XCTAssertFalse(fm.fileExists(atPath: displaced.path), "The incoming tree was already public at ID digest")
            return
        }

        // The displaced directory was complete at the instant of publication. All four
        // records must describe the incoming bytes and the intended output, never the stage.
        let displacedPayload = displaced.appendingPathComponent("x.fastq.gz")
        let checksum = try ProvenanceFileHasher.sha256(of: displacedPayload)
        XCTAssertTrue(checksum != digest)
        let canonical = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: displaced))
        let bytes = try GzipInputStream(url: displacedPayload).readAllSync()
        XCTAssertEqual(bytes, "@incoming-1\nNNNN\n+\n!!!!\n")
        XCTAssertTrue(canonical.id != originalRecord.id)
        XCTAssertTrue(canonical.argv.contains { ($0 as NSString).lastPathComponent == "incoming.txt" })
        XCTAssertFalse(canonical.argv.contains { $0.contains(".staging") || $0.contains(".extract-bundle-") })
        try checkRecords(
            recordURLs(displacedPayload), against: canonical, checksum: checksum,
            intended: payload, count: 1, requireSigned: false
        )
    }
}
