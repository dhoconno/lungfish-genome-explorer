// DemultiplexRootDigestTests.swift - A virtual barcode knows its root, and a changed root is refused (bundle panel L8)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A virtual barcode is a read list over its root, rebuilt each time it is read. A root replaced by a file of the same
// name holding other reads rebuilt a wrong sample with no word (backlog-later.tsv:86, PLAN.md Q2). Demultiplexing now
// records the size and SHA-256 of each root reads file in the barcode's manifest (`rootDigest`), and the materializer
// compares the sizes, then the digests, and refuses a changed root in words with no reads written. A manifest from
// before this change has no digest and rebuilds as it did.
//
// The rebuild fixtures keep a lungfish-trim-v2 table, so the rebuild is pure Swift and runs no tool. The digest is added
// to their manifests as JSON, so the fixtures are the same at the base. The writer tests run the exact-bare route,
// which runs no tool either.

import CryptoKit
import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexRootDigestTests: XCTestCase {
    private var root: URL!
    private var project: URL!
    private var work: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-root-digest")
        project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        work = root.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    // MARK: - Fixture

    private static func fastq(_ reads: [(String, String)]) -> String {
        reads.map { "@\($0.0)\n\($0.1)\n+\n\(String(repeating: "I", count: $0.1.count))\n" }.joined()
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static let runReads = [("r1", "AAAACCCCGG"), ("r2", "TTTTGGGGAA"), ("r3", "ACGTACGTAC"), ("r4", "GGGGCCCCAA")]
    /// The bytes of `runReads` with one base of r1 changed: the same size and read names, other reads.
    private static let sameSizeOtherReads = [("r1", "AAAACCCCGT"), ("r2", "TTTTGGGGAA"), ("r3", "ACGTACGTAC"), ("r4", "GGGGCCCCAA")]
    private static let otherSample = [("r1", "CATGCATGCATG"), ("r3", "TTTTAAAACCGG")]
    private static let refusal = "The reads of “barcode01” cannot be rebuilt: its source “run” has changed since "
        + "demultiplexing. Demultiplex the run again, or restore the original file."

    private var rootReads: URL { project.appendingPathComponent("run.lungfishfastq/reads.fastq") }

    private func writeRoot(_ reads: [(String, String)]) throws {
        try FileManager.default.createDirectory(at: rootReads.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.fastq(reads).write(to: rootReads, atomically: true, encoding: .utf8)
    }

    /// Barcode 01 of the run, reads r1 and r3, with the digest of `runReads` when `withDigest`.
    private func makeBarcode(withDigest: Bool) throws -> URL {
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
                barcodeID: "barcode01",
                readIDListFilename: "read-ids.txt",
                previewFilename: "preview.fastq",
                trimPositionsFilename: "trim-positions.tsv"
            ),
            lineage: [operation],
            operation: operation,
            cachedStatistics: .empty,
            pairingMode: .singleEnd
        ), in: barcode)
        if withDigest {
            let bytes = Data(Self.fastq(Self.runReads).utf8)
            try editManifest(of: barcode) {
                $0["rootDigest"] = [
                    "algorithm": "sha256",
                    "files": [["path": "reads.fastq", "byteCount": bytes.count, "value": Self.sha256(bytes)]],
                ]
            }
        }
        return barcode
    }

    private func manifestObject(of bundle: URL) throws -> [String: Any] {
        let url = bundle.appendingPathComponent(FASTQBundle.derivedManifestFilename)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func editManifest(of bundle: URL, _ edit: (inout [String: Any]) -> Void) throws {
        var object = try manifestObject(of: bundle)
        edit(&object)
        try JSONSerialization.data(withJSONObject: object)
            .write(to: bundle.appendingPathComponent(FASTQBundle.derivedManifestFilename))
    }

    private func materialize(_ bundle: URL) async throws -> URL {
        try await FASTQCLIMaterializer(runner: NativeToolRunner.shared).materialize(bundleURL: bundle, tempDirectory: work)
    }

    private func refusalWords(_ bundle: URL, file: StaticString = #filePath, line: UInt = #line) async -> String? {
        do {
            let output = try await materialize(bundle)
            XCTFail("rebuilt \(output.lastPathComponent) from a changed root", file: file, line: line)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func writtenReads() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: work.path).filter { $0.hasSuffix(".fastq") }
    }

    /// r1 and r3 of `reads`, each without its first two bases, as the trim table says.
    private static func rebuilt(from reads: [(String, String)]) -> String {
        fastq(reads.filter { $0.0 == "r1" || $0.0 == "r3" }.map { ($0.0, String($0.1.dropFirst(2))) })
    }

    // MARK: - A rebuild checks the root

    func testARootReplacedByOtherReadsOfTheSameSizeIsRefusedInWordsAndNoReadsAreWritten() async throws {
        try writeRoot(Self.runReads)
        let barcode = try makeBarcode(withDigest: true)
        try writeRoot(Self.sameSizeOtherReads)

        let words = await refusalWords(barcode)

        XCTAssertEqual(words, Self.refusal)
        XCTAssertEqual(try writtenReads(), [], "the rebuilt reads are discarded")
    }

    func testARootReplacedByAFileOfAnotherSizeIsRefusedBeforeAnyRebuild() async throws {
        try writeRoot(Self.runReads)
        let barcode = try makeBarcode(withDigest: true)
        try writeRoot(Self.otherSample)

        let words = await refusalWords(barcode)

        XCTAssertEqual(words, Self.refusal)
        XCTAssertEqual(try writtenReads(), [])
    }

    func testAnUnchangedRootRebuildsTheSameBytesAsAManifestWithoutADigest() async throws {
        try writeRoot(Self.runReads)
        let barcode = try makeBarcode(withDigest: true)

        let checked = try String(contentsOf: try await materialize(barcode), encoding: .utf8)
        try editManifest(of: barcode) { $0["rootDigest"] = nil }
        let unchecked = try String(contentsOf: try await materialize(barcode), encoding: .utf8)

        XCTAssertEqual(checked, Self.rebuilt(from: Self.runReads))
        XCTAssertEqual(checked, unchecked)
    }

    func testAManifestFromBeforeThisChangeRebuildsAsToday() async throws {
        try writeRoot(Self.runReads)
        let barcode = try makeBarcode(withDigest: false)
        try writeRoot(Self.sameSizeOtherReads)

        let output = try String(contentsOf: try await materialize(barcode), encoding: .utf8)

        XCTAssertEqual(output, Self.rebuilt(from: Self.sameSizeOtherReads), "no digest, no check, as before")
    }

    /// Review L8 SWIFT SF1. A root whose reads file is a link to the original is sized by the original, as the digest
    /// was taken through the link. The link's own size refused an unchanged root as changed.
    func testASymlinkedRootFileIsCheckedByItsTargetNotByTheLink() async throws {
        let original = root.appendingPathComponent("original.fastq")
        try Self.fastq(Self.runReads).write(to: original, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: rootReads.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: rootReads, withDestinationURL: original)
        let barcode = try makeBarcode(withDigest: true)

        let output = try String(contentsOf: try await materialize(barcode), encoding: .utf8)
        XCTAssertEqual(output, Self.rebuilt(from: Self.runReads), "an unchanged root behind a link rebuilds")

        try FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try Self.fastq(Self.sameSizeOtherReads).write(to: original, atomically: true, encoding: .utf8)
        let words = await refusalWords(barcode)
        XCTAssertEqual(words, Self.refusal, "a changed original behind the link is still refused")
        XCTAssertEqual(try writtenReads(), [])
    }

    /// Review L8 BIO SF3. A root file that is gone, deleted or on a drive that is not connected, has not changed, and
    /// demultiplexing again is the wrong advice for it. The words say which file cannot be found.
    func testAMissingRootFileIsReportedAsMissingNotAsChanged() async throws {
        try writeRoot(Self.runReads)
        let barcode = try makeBarcode(withDigest: true)
        try FileManager.default.removeItem(at: rootReads)

        let words = await refusalWords(barcode)

        XCTAssertEqual(
            words,
            "The reads of “barcode01” cannot be rebuilt: the file “reads.fastq” of its source “run” cannot be found. "
                + "Connect the drive that holds it, or restore the file."
        )
        XCTAssertEqual(try writtenReads(), [])
    }

    /// A link whose original is gone, as on a drive that is not connected, is a missing file too.
    func testARootFileLinkedToAnOriginalThatIsGoneIsReportedAsMissing() async throws {
        let original = root.appendingPathComponent("original.fastq")
        try Self.fastq(Self.runReads).write(to: original, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: rootReads.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: rootReads, withDestinationURL: original)
        let barcode = try makeBarcode(withDigest: true)
        try FileManager.default.removeItem(at: original)

        let words = await refusalWords(barcode)

        XCTAssertEqual(
            words,
            "The reads of “barcode01” cannot be rebuilt: the file “reads.fastq” of its source “run” cannot be found. "
                + "Connect the drive that holds it, or restore the file."
        )
    }

    func testTheDigestSurvivesDecodingAndEncodingAndAnOlderManifestHasNone() async throws {
        try writeRoot(Self.runReads)
        let withDigest = try makeBarcode(withDigest: true)
        let recorded = try XCTUnwrap(try manifestObject(of: withDigest)["rootDigest"] as? [String: Any])

        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: withDigest))
        try FASTQBundle.saveDerivedManifest(manifest, in: withDigest)
        let saved = try XCTUnwrap(try manifestObject(of: withDigest)["rootDigest"] as? [String: Any], "the digest was dropped")
        XCTAssertEqual(saved as NSDictionary, recorded as NSDictionary)

        try editManifest(of: withDigest) { $0["rootDigest"] = nil }
        let older = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: withDigest))
        try FASTQBundle.saveDerivedManifest(older, in: withDigest)
        XCTAssertNil(try manifestObject(of: withDigest)["rootDigest"], "an older manifest gains no key")
    }

    /// The same checks on an ExFAT volume, where most external SSDs are formatted (EXTERNAL-VOLUMES.md). Run by
    /// `scripts/testing/exfat-tests.sh DemultiplexRootDigest`.
    func testExFATRootReplacedOnTheVolumeIsRefusedAndAnUnchangedOneRebuilds() async throws {
        guard let volume = ProcessInfo.processInfo.environment["LUNGFISH_EXFAT_TEST_ROOT"], !volume.isEmpty else {
            throw XCTSkip("Set LUNGFISH_EXFAT_TEST_ROOT to an ExFAT volume root to run this test.")
        }
        var information = statfs()
        guard statfs(volume, &information) == 0 else { throw XCTSkip("LUNGFISH_EXFAT_TEST_ROOT does not name a mounted volume.") }
        let typeName = withUnsafeBytes(of: information.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard typeName == "exfat" else { throw XCTSkip("LUNGFISH_EXFAT_TEST_ROOT is \(typeName), not exfat.") }
        let base = URL(fileURLWithPath: volume, isDirectory: true)
            .appendingPathComponent("demux-root-digest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        project = base.appendingPathComponent("Project.lungfish", isDirectory: true)
        work = base.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        try writeRoot(Self.runReads)
        let barcode = try makeBarcode(withDigest: true)
        let output = try String(contentsOf: try await materialize(barcode), encoding: .utf8)
        XCTAssertEqual(output, Self.rebuilt(from: Self.runReads))

        try FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try writeRoot(Self.sameSizeOtherReads)
        let words = await refusalWords(barcode)
        XCTAssertEqual(words, Self.refusal)
        XCTAssertEqual(try writtenReads(), [])
    }

    // MARK: - Demultiplexing records the digest (exact-bare route)

    private static let bareBC01 = "ACGGTCTAGCAT"
    private static let bareBC02 = "TGCATCCGGATA"

    private static func bareReads(prefix: String) -> String {
        var reads: [(String, String)] = []
        for index in 0..<3 {
            reads.append(("\(prefix)bc01-\(index)", bareBC01 + String(repeating: "ACGT", count: 6 + index)))
            reads.append(("\(prefix)bc02-\(index)", bareBC02 + String(repeating: "TTGA", count: 7 + index)))
            reads.append(("\(prefix)none-\(index)", String(repeating: "CAGT", count: 9 + index)))
        }
        return fastq(reads)
    }

    private func runBare(rootFiles: [String: String], rootFASTQFilename: String) async throws -> [URL] {
        let bundle = project.appendingPathComponent("bare.lungfishfastq", isDirectory: true)
        for (name, text) in rootFiles {
            let url = bundle.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        if rootFiles.count > 1 {
            try FASTQSourceFileManifest(files: rootFiles.keys.sorted().map {
                .init(filename: $0, originalPath: "/orig/\($0)", sizeBytes: 1, isSymlink: false)
            }).save(to: bundle)
        }
        let kitCSV = root.appendingPathComponent("kit.csv")
        try "id,sequence\nBC01,\(Self.bareBC01)\nBC02,\(Self.bareBC02)\n".write(to: kitCSV, atomically: true, encoding: .utf8)
        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: bundle.appendingPathComponent(rootFASTQFilename),
                sourceBundleURL: bundle,
                barcodeKit: try BarcodeKitRegistry.loadCustomKit(from: kitCSV, name: "kit"),
                outputDirectory: bundle.appendingPathComponent("demux", isDirectory: true),
                threads: 1,
                engine: .exactBareBarcode,
                rootBundleURL: bundle,
                rootFASTQFilename: rootFASTQFilename,
                inputSequenceFormat: .fastq
            ),
            progress: { _, _ in }
        )
        let unassigned = try XCTUnwrap(result.unassignedBundleURL, "the unassigned reads are kept")
        XCTAssertEqual(result.outputBundleURLs.count, 2)
        return result.outputBundleURLs + [unassigned]
    }

    private func assertRecordsDigest(of files: [(path: String, text: String)], in bundles: [URL]) throws {
        let expected: [[String: Any]] = files.map {
            let bytes = Data($0.text.utf8)
            return ["path": $0.path, "byteCount": bytes.count, "value": Self.sha256(bytes)]
        }
        for bundle in bundles {
            let digest = try XCTUnwrap(try manifestObject(of: bundle)["rootDigest"] as? [String: Any], bundle.lastPathComponent)
            XCTAssertEqual(digest["algorithm"] as? String, "sha256", bundle.lastPathComponent)
            XCTAssertEqual(
                (digest["files"] as? [[String: Any]])?.map { $0 as NSDictionary },
                expected.map { $0 as NSDictionary },
                bundle.lastPathComponent
            )
        }
    }

    func testTheExactBareRouteRecordsTheRootDigestInEveryBarcodeAndTheUnassignedReads() async throws {
        let text = Self.bareReads(prefix: "r")
        let bundles = try await runBare(rootFiles: ["reads.fastq": text], rootFASTQFilename: "reads.fastq")

        try assertRecordsDigest(of: [("reads.fastq", text)], in: bundles)
    }

    func testAMultiFileRootRecordsEveryFileInOrder() async throws {
        let first = Self.bareReads(prefix: "c0-")
        let second = Self.bareReads(prefix: "c1-long-")
        let bundles = try await runBare(
            rootFiles: ["chunks/run_0.fastq": first, "chunks/run_1.fastq": second],
            rootFASTQFilename: "chunks/run_0.fastq"
        )

        try assertRecordsDigest(of: [("chunks/run_0.fastq", first), ("chunks/run_1.fastq", second)], in: bundles)
    }

    // MARK: - Demultiplexing records the digest (exact route, review L8 BIO SF2)

    /// The exact route writes its barcodes (`DemultiplexingPipeline.swift`, the sample manifests) and its unassigned
    /// reads apart from the exact-bare route, so each writer is held here. The kit and reads are those of
    /// `DemultiplexStoredStatisticsTests.testTheExactRouteStoresTheCountedStatisticsOfEverySampleAndTheUnassignedReads`.
    func testTheExactRouteRecordsTheRootDigestInEveryBarcodeAndTheUnassignedReads() async throws {
        typealias Fixture = DemultiplexStoredStatisticsTests
        let forwardA = "ACGTTCAGGATCCTAGCATGCGAT", reverseA = "TTGACCGGTAACGTCAGTCAGGCA"
        let forwardB = "GATCCAGTTGCAAGTCGGATCTAG", reverseB = "CCTAGGTTCAAGCTGACTGGATCC"
        let rc = PlatformAdapters.reverseComplement
        var reads: [(id: String, sequence: String)] = []
        for (index, insert) in [40, 50, 60].enumerated() {
            reads.append(("a\(index)", forwardA + Fixture.bases(insert, seed: index) + rc(reverseA)))
            reads.append(("b\(index)", forwardB + Fixture.bases(insert + 5, seed: 10 + index) + rc(reverseB)))
            reads.append(("u\(index)", Fixture.bases(90 + 6 * index, seed: 20 + index)))
        }
        let text = Fixture.fastq(reads)
        let bundle = project.appendingPathComponent("exact.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try text.write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        let kit = BarcodeKitDefinition(
            id: "root-digest-asymmetric", displayName: "Root digest asymmetric", vendor: "pacbio", platform: .pacbio,
            kitType: .custom, isDualIndexed: true, pairingMode: .fixedDual,
            barcodes: [
                BarcodeEntry(id: "bcA", i7Sequence: forwardA, i5Sequence: reverseA),
                BarcodeEntry(id: "bcB", i7Sequence: forwardB, i5Sequence: reverseB),
            ]
        )
        let assignments = [
            FASTQSampleBarcodeAssignment(
                sampleID: "SampleA", sampleName: "Sample A", forwardBarcodeID: "bcA", forwardSequence: forwardA,
                reverseBarcodeID: nil, reverseSequence: reverseA, metadata: [:]
            ),
            FASTQSampleBarcodeAssignment(
                sampleID: "SampleB", sampleName: "Sample B", forwardBarcodeID: "bcB", forwardSequence: forwardB,
                reverseBarcodeID: nil, reverseSequence: reverseB, metadata: [:]
            ),
        ]

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: bundle.appendingPathComponent("reads.fastq"),
                sourceBundleURL: bundle,
                barcodeKit: kit,
                outputDirectory: project.appendingPathComponent("exact-out", isDirectory: true),
                symmetryMode: .asymmetric,
                sampleAssignments: assignments,
                rootBundleURL: bundle,
                rootFASTQFilename: "reads.fastq",
                inputSequenceFormat: .fastq,
                minimumInsert: 20
            ),
            progress: { _, _ in }
        )

        XCTAssertEqual(result.outputBundleURLs.count, 2, "one bundle for each sample")
        let unassigned = try XCTUnwrap(result.unassignedBundleURL, "the unassigned reads are kept")
        try assertRecordsDigest(of: [("reads.fastq", text)], in: result.outputBundleURLs + [unassigned])
    }
}
