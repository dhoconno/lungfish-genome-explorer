// FASTQCLIMaterializerMovedRootRecoveryTests.swift - A moved root is recovered only when one bundle holds the child's reads
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// When a virtual child's root path no longer resolves, the materializer searched the project's top level for a bundle
// holding a file of the root's name, took the first in directory order and rewrote the child's root to it. Chunked ONT
// bundles share names like `chunks/run_0.fastq`, so a wrong sample's reads could be rebuilt and recorded as the
// child's (L5 BIO review, backlog 5, F4). Recovery now takes a bundle only when it is the one bundle that holds the
// name, and its bytes agree with the recorded root digest or, for an older child, it holds the child's first read.
//
// Every child here keeps a lungfish-trim-v2 table, so its rebuild is pure Swift and runs no tool.

import CryptoKit
import Foundation
import XCTest
import LungfishIO
@testable import LungfishWorkflow

final class FASTQCLIMaterializerMovedRootRecoveryTests: XCTestCase {
    private var root: URL!
    private var project: URL!
    private var work: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("moved-root-recovery-\(UUID().uuidString)", isDirectory: true)
        project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        work = root.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: project.appendingPathComponent("Results"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixture

    private static func fastq(_ reads: [(String, String)]) -> String {
        reads.map { "@\($0.0)\n\($0.1)\n+\n\(String(repeating: "I", count: $0.1.count))\n" }.joined()
    }

    private static let sampleAReads = [("a1", "AAAACCCCGG"), ("a2", "TTTTGGGGAA"), ("a3", "ACGTACGTAC")]
    private static let sampleBReads = [("b1", "GGGGCCCCAA"), ("b2", "TTTTAAAACC"), ("b3", "CATGCATGCA")]

    /// A top-level root bundle holding `run_0.fastq`.
    @discardableResult
    private func makeRoot(_ name: String, reads: [(String, String)]) throws -> URL {
        let bundle = project.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Self.fastq(reads).write(to: bundle.appendingPathComponent("run_0.fastq"), atomically: true, encoding: .utf8)
        return bundle
    }

    /// A virtual barcode of sample A's reads a1 and a2, whose root path no longer resolves. `digestOf` adds the root
    /// digest the demultiplexer records, as JSON, so the fixture is the same at the base.
    private func makeChild(digestOf digestReads: [(String, String)]? = nil) throws -> URL {
        let child = project.appendingPathComponent("Results/child.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try "a1\na2\n".write(to: child.appendingPathComponent("read-ids.txt"), atomically: true, encoding: .utf8)
        try Self.fastq(Array(Self.sampleAReads.prefix(2)))
            .write(to: child.appendingPathComponent("preview.fastq"), atomically: true, encoding: .utf8)
        try FASTQTrimPositionFile.write([
            FASTQTrimRecord(readID: "a1", mate: 0, trimStart: 0, trimEnd: 10),
            FASTQTrimRecord(readID: "a2", mate: 0, trimStart: 0, trimEnd: 10),
        ], to: child.appendingPathComponent("trim-positions.tsv"))
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "cutadapt")
        let manifest = FASTQDerivedBundleManifest(
            name: "child",
            parentBundleRelativePath: "../../moved-away.lungfishfastq",
            rootBundleRelativePath: "../../moved-away.lungfishfastq",
            rootFASTQFilename: "run_0.fastq",
            payload: .demuxedVirtual(
                barcodeID: "child",
                readIDListFilename: "read-ids.txt",
                previewFilename: "preview.fastq",
                trimPositionsFilename: "trim-positions.tsv"
            ),
            lineage: [operation],
            operation: operation,
            cachedStatistics: .empty,
            pairingMode: .singleEnd
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: child)
        if let digestReads {
            let bytes = Data(Self.fastq(digestReads).utf8)
            let value = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            let manifestURL = child.appendingPathComponent(FASTQBundle.derivedManifestFilename)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
            object["rootDigest"] = [
                "algorithm": "sha256",
                "files": [["path": "run_0.fastq", "byteCount": bytes.count, "value": value]],
            ]
            try JSONSerialization.data(withJSONObject: object).write(to: manifestURL)
        }
        return child
    }

    private func materialize(_ child: URL) async throws -> URL {
        try await FASTQCLIMaterializer(runner: NativeToolRunner.shared).materialize(bundleURL: child, tempDirectory: work)
    }

    private func refusal(_ child: URL, file: StaticString = #filePath, line: UInt = #line) async -> String? {
        do {
            let output = try await materialize(child)
            XCTFail("rebuilt \(output.lastPathComponent) from a root it could not trust", file: file, line: line)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func writtenReads() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: work.path).filter { $0.hasSuffix(".fastq") }
    }

    private func recordedRoot(_ child: URL) throws -> String {
        try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: child)).rootBundleRelativePath
    }

    // MARK: - Tests

    func testTwoBundlesHoldingTheRootFileNameAreRefusedInWordsAndNothingIsWritten() async throws {
        try makeRoot("sampleB", reads: Self.sampleBReads)
        try makeRoot("sampleA", reads: Self.sampleAReads)
        let child = try makeChild()

        let words = await refusal(child)

        XCTAssertEqual(
            words,
            "The reads of “child” cannot be rebuilt: its source has moved, and 2 bundles in this project hold a file "
                + "named “run_0.fastq”, so which one is its source is not known. Move the source back to where it was, "
                + "or make “child” again from its source."
        )
        XCTAssertEqual(try writtenReads(), [])
        XCTAssertEqual(try recordedRoot(child), "../../moved-away.lungfishfastq")
    }

    func testTheOneBundleHoldingTheNameButNotTheChildsReadsIsRefusedAndNotRecorded() async throws {
        try makeRoot("sampleB", reads: Self.sampleBReads)
        let child = try makeChild()

        let words = await refusal(child)

        XCTAssertEqual(
            words,
            "The reads of “child” cannot be rebuilt: its source has moved, and “sampleB”, the one bundle in this "
                + "project that holds a file named “run_0.fastq”, holds other reads. Move the source back to where it "
                + "was, or make “child” again from its source."
        )
        XCTAssertEqual(try writtenReads(), [])
        XCTAssertEqual(try recordedRoot(child), "../../moved-away.lungfishfastq")
    }

    func testTheOneBundleWhoseBytesDifferFromTheRecordedDigestIsRefused() async throws {
        // The same read names, one base changed: the first read is found, and only the digest tells them apart.
        try makeRoot("sampleA", reads: [("a1", "AAAACCCCGT"), ("a2", "TTTTGGGGAA"), ("a3", "ACGTACGTAC")])
        let child = try makeChild(digestOf: Self.sampleAReads)

        let words = await refusal(child)

        XCTAssertEqual(
            words,
            "The reads of “child” cannot be rebuilt: its source has moved, and “sampleA”, the one bundle in this "
                + "project that holds a file named “run_0.fastq”, holds other reads. Move the source back to where it "
                + "was, or make “child” again from its source."
        )
        XCTAssertEqual(try writtenReads(), [])
        XCTAssertEqual(try recordedRoot(child), "../../moved-away.lungfishfastq")
    }

    func testTheOneBundleHoldingTheChildsReadsIsRecoveredAndRecorded() async throws {
        try makeRoot("sampleA", reads: Self.sampleAReads)
        let child = try makeChild()

        let output = try await materialize(child)

        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), Self.fastq(Array(Self.sampleAReads.prefix(2))))
        XCTAssertEqual(try recordedRoot(child), "@/sampleA.lungfishfastq")
    }

    func testTheOneBundleMatchingTheRecordedDigestIsRecoveredAndKeepsTheDigest() async throws {
        try makeRoot("sampleA", reads: Self.sampleAReads)
        let child = try makeChild(digestOf: Self.sampleAReads)

        let output = try await materialize(child)

        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), Self.fastq(Array(Self.sampleAReads.prefix(2))))
        XCTAssertEqual(try recordedRoot(child), "@/sampleA.lungfishfastq")
        let manifestURL = child.appendingPathComponent(FASTQBundle.derivedManifestFilename)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        XCTAssertNotNil(object["rootDigest"], "the repaired manifest dropped the root digest")
    }
}
