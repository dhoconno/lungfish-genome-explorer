// FASTQIndependentCopyTests.swift - Save Independent Copy and Materialize in Place (bundle panel L9)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A virtual barcode is a read list over its run. Save Independent Copy writes it as a full bundle outside the project,
// rooted at itself, so it reads with the project gone. Materialize in Place gives the barcode its own reads where it
// is. Both rebuild through the shared materializer, which checks the root digest (L8), so a replaced root is refused
// in L8's words. The fixture keeps a lungfish-trim-v2 table, so the rebuild is pure Swift and runs no tool.

import CryptoKit
import Foundation
import XCTest
import LungfishIO
import LungfishOperations
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class FASTQIndependentCopyTests: XCTestCase {
    private var folder: URL!
    private var project: URL!
    private var outside: URL!
    private var work: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "independent-copy")
        project = folder.appendingPathComponent("Project.lungfish", isDirectory: true)
        outside = folder.appendingPathComponent("Elsewhere", isDirectory: true)
        work = folder.appendingPathComponent("work", isDirectory: true)
        for url in [project!, outside!, work!] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    override func tearDown() {
        TestTempDirectory.cleanup(folder)
    }

    // MARK: - Fixture

    private static func fastq(_ reads: [(String, String)]) -> String {
        reads.map { "@\($0.0)\n\($0.1)\n+\n\(String(repeating: "I", count: $0.1.count))\n" }.joined()
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static let runReads = [("r1", "AAAACCCCGG"), ("r2", "TTTTGGGGAA"), ("r3", "ACGTACGTAC"), ("r4", "GGGGCCCCAA")]
    private static let sameSizeOtherReads = [("r1", "AAAACCCCGT"), ("r2", "TTTTGGGGAA"), ("r3", "ACGTACGTAC"), ("r4", "GGGGCCCCAA")]
    /// L8's refusal, word for word.
    private static let refusal = "The reads of “barcode01” cannot be rebuilt: its source “run” has changed since "
        + "demultiplexing. Demultiplex the run again, or restore the original file."

    private var rootReads: URL { project.appendingPathComponent("run.lungfishfastq/reads.fastq") }

    /// A run with one virtual barcode (r1 and r3, each without its first two bases) that records the run's digest, and a
    /// Nanopore platform and the run's own download source on the run's reads.
    private func makeBarcode() throws -> URL {
        try FileManager.default.createDirectory(at: rootReads.deletingLastPathComponent(), withIntermediateDirectories: true)
        let rootBytes = Data(Self.fastq(Self.runReads).utf8)
        try rootBytes.write(to: rootReads)
        FASTQMetadataStore.save(
            PersistedFASTQMetadata(downloadSource: "run-origin", sequencingPlatform: .oxfordNanopore), for: rootReads
        )
        let barcode = project.appendingPathComponent("run.lungfishfastq/demux/barcode01.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: barcode, withIntermediateDirectories: true)
        try "r1\nr3\n".write(to: barcode.appendingPathComponent("read-ids.txt"), atomically: true, encoding: .utf8)
        try Self.fastq([Self.runReads[0], Self.runReads[2]])
            .write(to: barcode.appendingPathComponent("preview.fastq"), atomically: true, encoding: .utf8)
        try FASTQTrimPositionFile.write([
            FASTQTrimRecord(readID: "r1", trimStart: 2, trimEnd: 10),
            FASTQTrimRecord(readID: "r3", trimStart: 2, trimEnd: 10),
        ], to: barcode.appendingPathComponent("trim-positions.tsv"))
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "cutadapt")
        try FASTQBundle.saveDerivedManifest(FASTQDerivedBundleManifest(
            name: "barcode01",
            parentBundleRelativePath: "@/run.lungfishfastq",
            rootBundleRelativePath: "@/run.lungfishfastq",
            rootFASTQFilename: "reads.fastq",
            payload: .demuxedVirtual(
                barcodeID: "barcode01", readIDListFilename: "read-ids.txt",
                previewFilename: "preview.fastq", trimPositionsFilename: "trim-positions.tsv"
            ),
            lineage: [operation], operation: operation, cachedStatistics: .empty, pairingMode: .singleEnd
        ), in: barcode)
        let manifestURL = barcode.appendingPathComponent(FASTQBundle.derivedManifestFilename)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        object["rootDigest"] = [
            "algorithm": "sha256",
            "files": [["path": "reads.fastq", "byteCount": rootBytes.count, "value": Self.sha256(rootBytes)]],
        ]
        try JSONSerialization.data(withJSONObject: object).write(to: manifestURL)
        return barcode
    }

    private func materializer() -> FASTQCLIMaterializer { FASTQCLIMaterializer(runner: NativeToolRunner.shared) }

    /// The SHA-256 of the reads the shared materializer rebuilds for `bundle`, which is what a person reads today.
    private func readsDigest(of bundle: URL) async throws -> String {
        let scratch = work.appendingPathComponent("digest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let output = try await materializer().materialize(bundleURL: bundle, tempDirectory: scratch)
        return Self.sha256(try Data(contentsOf: output))
    }

    private func replaceRootWithSameSizeOtherReads() throws {
        try Data(Self.fastq(Self.sameSizeOtherReads).utf8).write(to: rootReads)
    }

    private func entries(_ url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    // MARK: - Save Independent Copy

    func testACopyOfAVirtualBarcodeReadsWithItsProjectMovedAway() async throws {
        let barcode = try makeBarcode()
        let expected = try await readsDigest(of: barcode)
        let copy = outside.appendingPathComponent("Barcode One.lungfishfastq", isDirectory: true)

        let made = try await FASTQIndependentCopyService().saveIndependentCopy(of: barcode, to: copy)
        XCTAssertEqual(made.standardizedFileURL, copy.standardizedFileURL)
        XCTAssertEqual(try entries(outside), ["Barcode One.lungfishfastq"], "no staging folder is left beside the copy")

        // The project goes away. Nothing the copy reads may live in it.
        try FileManager.default.moveItem(at: project, to: folder.appendingPathComponent("Moved.lungfish"))

        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: copy))
        guard case .full(let filename) = manifest.payload else { return XCTFail("payload is \(manifest.payload)") }
        XCTAssertEqual(manifest.rootBundleRelativePath, ".", "a full child is rooted at itself (L5)")
        XCTAssertEqual(manifest.rootFASTQFilename, filename)
        XCTAssertNil(manifest.rootDigest, "the digest belongs to a virtual child's source, which the copy no longer reads")
        XCTAssertEqual(manifest.name, "Barcode One")
        XCTAssertTrue(manifest.isMaterialized)
        XCTAssertEqual(manifest.lineage.map(\.kind), [.demultiplex], "the lineage is kept")
        let reads = copy.appendingPathComponent(filename)
        XCTAssertEqual(manifest.payloadChecksums?.checksums, [filename: Self.sha256(try Data(contentsOf: reads))])
        XCTAssertEqual(manifest.materializationState, .materialized(checksum: Self.sha256(try Data(contentsOf: reads))))
        XCTAssertEqual(FASTQLongReadRule.recordedPlatform(of: copy), .oxfordNanopore,
                       "the platform is copied, so losing the run cannot change how the reads are read")

        let afterwards = try await readsDigest(of: copy)
        XCTAssertEqual(afterwards, expected, "the copy's reads equal the source's materialized reads")

        // `provenance verify` needs a signature, as in L5's relocation test.
        let record = copy.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: record.path), "the copy records itself")
        _ = try LocalProvenanceSigningProvider(privateKey: "l9-copy-throwaway-key").sign(provenanceURL: record)
        try await ProvenanceCommand.VerifySubcommand.parse([copy.path]).run()
    }

    func testAReplacedRootIsRefusedInL8sWordsAndNothingIsWritten() async throws {
        let barcode = try makeBarcode()
        try replaceRootWithSameSizeOtherReads()
        let copy = outside.appendingPathComponent("Barcode One.lungfishfastq", isDirectory: true)
        do {
            _ = try await FASTQIndependentCopyService().saveIndependentCopy(of: barcode, to: copy)
            XCTFail("copied a barcode whose root was replaced")
        } catch {
            XCTAssertEqual(error.localizedDescription, Self.refusal)
        }
        XCTAssertEqual(try entries(outside), [], "no copy and no staging folder")
    }

    func testACopyNeverOverwritesAnExistingBundle() async throws {
        let barcode = try makeBarcode()
        let copy = outside.appendingPathComponent("Barcode One.lungfishfastq", isDirectory: true)
        try await FASTQIndependentCopyService().saveIndependentCopy(of: barcode, to: copy)
        let before = try Data(contentsOf: copy.appendingPathComponent(FASTQBundle.derivedManifestFilename))
        do {
            try await FASTQIndependentCopyService().saveIndependentCopy(of: barcode, to: copy)
            XCTFail("overwrote a bundle")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("already"), error.localizedDescription)
        }
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent(FASTQBundle.derivedManifestFilename)), before)
        XCTAssertEqual(try entries(outside), ["Barcode One.lungfishfastq"])
    }

    func testACopyNeverLandsInsideItsSource() async throws {
        let barcode = try makeBarcode()
        let inside = barcode.appendingPathComponent("derivatives/Copy.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: inside.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try await FASTQIndependentCopyService().saveIndependentCopy(of: barcode, to: inside)
            XCTFail("wrote a copy inside its source")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("outside"), error.localizedDescription)
        }
        XCTAssertEqual(try entries(inside.deletingLastPathComponent()), [])
    }

    // MARK: - Materialize in Place

    func testMaterializeInPlaceGivesTheSameReadsAndMovesThroughTheStates() async throws {
        let barcode = try makeBarcode()
        let expected = try await readsDigest(of: barcode)
        XCTAssertEqual(try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: barcode)).resolvedState, .virtual)

        let seen = StateLog()
        try await FASTQIndependentCopyService().materializeInPlace(barcode) { _ in
            seen.record(FASTQBundle.loadDerivedManifest(in: barcode)?.materializationState)
        }

        XCTAssertTrue(seen.states.contains { if case .materializing? = $0 { return true } else { return false } },
                      "the manifest says materializing while the reads are written")
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: barcode))
        guard case .full(let filename) = manifest.payload else { return XCTFail("payload is \(manifest.payload)") }
        XCTAssertTrue(manifest.isMaterialized)
        XCTAssertEqual(manifest.rootBundleRelativePath, ".")
        XCTAssertEqual(manifest.parentBundleRelativePath, "@/run.lungfishfastq", "the child stays where it is")
        XCTAssertEqual(manifest.lineage.map(\.kind), [.demultiplex])
        let reads = barcode.appendingPathComponent(filename)
        XCTAssertEqual(manifest.payloadChecksums?.checksums, [filename: Self.sha256(try Data(contentsOf: reads))])
        let afterwards = try await readsDigest(of: barcode)
        XCTAssertEqual(afterwards, expected, "the same reads, now stored in the bundle")

        // The run can go: the child no longer reads it.
        try FileManager.default.removeItem(at: project.appendingPathComponent("run.lungfishfastq/reads.fastq"))
        let withoutRun = try await readsDigest(of: barcode)
        XCTAssertEqual(withoutRun, expected)
    }

    func testAReplacedRootRefusesMaterializeInPlaceAndLeavesTheVirtualChildAsItWas() async throws {
        let barcode = try makeBarcode()
        try replaceRootWithSameSizeOtherReads()
        let manifestBefore = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: barcode))
        let entriesBefore = try entries(barcode)
        do {
            try await FASTQIndependentCopyService().materializeInPlace(barcode)
            XCTFail("materialized a barcode whose root was replaced")
        } catch {
            XCTAssertEqual(error.localizedDescription, Self.refusal)
        }
        XCTAssertEqual(FASTQBundle.loadDerivedManifest(in: barcode), manifestBefore, "the manifest is as it was")
        XCTAssertEqual(try entries(barcode), entriesBefore, "no reads, no scratch")
        XCTAssertEqual(try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: barcode)).resolvedState, .virtual)
    }

    func testMaterializeInPlaceRefusesABundleThatAlreadyHoldsItsReads() async throws {
        let barcode = try makeBarcode()
        try await FASTQIndependentCopyService().materializeInPlace(barcode)
        do {
            try await FASTQIndependentCopyService().materializeInPlace(barcode)
            XCTFail("materialized twice")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("already holds its reads"), error.localizedDescription)
        }
    }

    // MARK: - What travels with the reads (BIO review B1, SF1, SF2)

    func testMaterializeInPlaceKeepsThePlatformWhenTheRunIsGone() async throws {
        let barcode = try makeBarcode()
        try await FASTQIndependentCopyService().materializeInPlace(barcode)
        FASTQMetadataStore.delete(for: rootReads)
        try FileManager.default.removeItem(at: rootReads)
        XCTAssertEqual(FASTQLongReadRule.recordedPlatform(of: barcode), .oxfordNanopore,
                       "a Nanopore barcode stays long-read with its run gone, so it is never paired")
    }

    /// A subset of a merge bundle that holds one unmerged pair and one merged read. Its trim table keeps the whole
    /// reads, so the rebuild runs in Swift. `FASTQIndependentCopyMixedRolesConformanceTests` runs it through seqkit.
    func testACopyAndAnInPlaceResultKeepTheRolesOfAChildOfAMixedBundle() async throws {
        try await assertRolesOfAMixedChildTravel(project: project, work: work, outside: outside, trimTable: true)
    }

    func testACopyTakesOnlyThePlatformFactsOfItsRunsSidecar() async throws {
        let barcode = try makeBarcode()
        let copy = outside.appendingPathComponent("Barcode One.lungfishfastq", isDirectory: true)
        try await FASTQIndependentCopyService().saveIndependentCopy(of: barcode, to: copy)
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: copy))
        guard case .full(let filename) = manifest.payload else { return XCTFail("payload is \(manifest.payload)") }
        let sidecar = try XCTUnwrap(FASTQMetadataStore.load(for: copy.appendingPathComponent(filename)))
        XCTAssertNil(sidecar.downloadSource, "the run's download source describes the run's file, not the copy's reads")
        XCTAssertEqual(sidecar.sequencingPlatform, .oxfordNanopore)
    }

    func testACopyOfAPairedBundleRecordsNoCommandThatWritesOneFile() async throws {
        let paired = project.appendingPathComponent("pairs.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: paired, withIntermediateDirectories: true)
        try Self.fastq([("p1/1", "ACGTACGTAC"), ("p2/1", "GGGGCCCCAA")])
            .write(to: paired.appendingPathComponent("R1.fastq"), atomically: true, encoding: .utf8)
        try Self.fastq([("p1/2", "TTTTGGGGAA"), ("p2/2", "AAAACCCCGG")])
            .write(to: paired.appendingPathComponent("R2.fastq"), atomically: true, encoding: .utf8)
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "cutadapt")
        try FASTQBundle.saveDerivedManifest(FASTQDerivedBundleManifest(
            name: "pairs", parentBundleRelativePath: ".", rootBundleRelativePath: ".", rootFASTQFilename: "R1.fastq",
            payload: .fullPaired(r1Filename: "R1.fastq", r2Filename: "R2.fastq"),
            lineage: [operation], operation: operation, cachedStatistics: .empty, pairingMode: .pairedEnd
        ), in: paired)
        let copy = outside.appendingPathComponent("Pairs.lungfishfastq", isDirectory: true)
        try await FASTQIndependentCopyService().saveIndependentCopy(of: paired, to: copy)

        let envelope = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: copy))
        XCTAssertFalse(envelope.reproducibleCommand.contains("fastq materialize"),
                       "fastq materialize writes one interleaved file, not R1 and R2: \(envelope.reproducibleCommand)")
        XCTAssertEqual(Set(envelope.outputs.map { URL(fileURLWithPath: $0.path).lastPathComponent }), ["R1.fastq", "R2.fastq"])
    }
}

/// The same roles check through the materializer's seqkit path (no trim table), which needs managed seqkit.
final class FASTQIndependentCopyMixedRolesConformanceTests: XCTestCase {
    func testACopyAndAnInPlaceResultKeepTheRolesOfAChildOfAMixedBundleThroughSeqkit() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed seqkit is not installed (subsets are materialized with it)")
        }
        let folder = try TestTempDirectory.make(prefix: "independent-copy-roles")
        defer { TestTempDirectory.cleanup(folder) }
        let project = folder.appendingPathComponent("Project.lungfish", isDirectory: true)
        let outside = folder.appendingPathComponent("Elsewhere", isDirectory: true)
        let work = folder.appendingPathComponent("work", isDirectory: true)
        for url in [project, outside, work] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try await assertRolesOfAMixedChildTravel(project: project, work: work, outside: outside, trimTable: false)
    }
}

/// The read roles the shared materializer records beside the rebuilt reads of a child of a merge bundle travel to a
/// copy and to an in-place result, named for the reads file there (BIO review B1). Without them a file that holds its
/// pairs first looks interleaved to the layout scan, and a pair tool pairs the merged reads with each other.
private func assertRolesOfAMixedChildTravel(
    project: URL, work: URL, outside: URL, trimTable: Bool, file: StaticString = #filePath, line: UInt = #line
) async throws {
    let fixture = try MergeBundleOverRawRootFixture(project: project)
    func child(_ name: String) throws -> URL {
        let subset = try fixture.legacySubset(named: name, readIDs: ["x2", "u1"])
        if trimTable {
            try FASTQTrimPositionFile.write([
                FASTQTrimRecord(readID: "u1", trimStart: 0, trimEnd: MergeBundleOverRawRootFixture.mateSequence.count),
                FASTQTrimRecord(readID: "x2", trimStart: 0, trimEnd: MergeBundleOverRawRootFixture.mergedSequence.count),
            ], to: subset.appendingPathComponent(FASTQBundle.trimPositionFilename))
        }
        return subset
    }
    let copied = try child("copied")
    let scratch = work.appendingPathComponent("roles-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    let rebuilt = try await FASTQCLIMaterializer(runner: .shared).materialize(bundleURL: copied, tempDirectory: scratch)
    let expected = try XCTUnwrap(FASTQMetadataStore.load(for: rebuilt)?.readClassification,
                                 "the materializer roles the rebuilt reads", file: file, line: line)

    let copy = outside.appendingPathComponent("Copied.lungfishfastq", isDirectory: true)
    try await FASTQIndependentCopyService().saveIndependentCopy(of: copied, to: copy)
    let inPlace = try child("in-place")
    try await FASTQIndependentCopyService().materializeInPlace(inPlace)

    for (label, bundle) in [("copy", copy), ("in place", inPlace)] {
        guard let roles = FASTQMixedLayoutHint.recordedRoles(of: bundle) else {
            XCTFail("the \(label) result lost the read roles of its reads", file: file, line: line)
            continue
        }
        XCTAssertEqual(roles.files.map(\.role), expected.files.map(\.role), label, file: file, line: line)
        XCTAssertEqual(roles.files.map(\.readCount), expected.files.map(\.readCount), label, file: file, line: line)
        XCTAssertEqual(Set(roles.files.map(\.filename)), ["reads.fastq"], label, file: file, line: line)
    }
}

/// The materialization states a progress callback saw. The service calls back on its own task.
private final class StateLog: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [MaterializationState?] = []
    var states: [MaterializationState?] { lock.lock(); defer { lock.unlock() }; return log }
    func record(_ state: MaterializationState?) { lock.lock(); log.append(state); lock.unlock() }
}
