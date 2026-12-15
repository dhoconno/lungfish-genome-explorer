// DemultiplexRootDigestConformanceTests.swift - The cutadapt route records the root digest (review L8 BIO SF2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import XCTest
@testable import LungfishWorkflow
import LungfishIO
import LungfishTestSupport

/// The cutadapt route, which most real runs take, writes each barcode's manifest and its unassigned reads' manifest
/// with the root digest of the run (bundle panel L8). A writer that passed no digest would compile, and its barcodes
/// would then rebuild unchecked with no word. `DemultiplexRootDigestTests` holds the exact and exact-bare writers,
/// which run no tool, as the default stand-in.
///
/// A real-tool suite. Its name puts it in the conformance tier, and it skips when managed cutadapt or seqkit is
/// missing, or fails under LUNGFISH_REQUIRE_TOOLS=1.
final class DemultiplexRootDigestConformanceTests: XCTestCase {

    private var root: URL!

    /// The cutadapt route writes only inside a project.
    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-root-digest-cutadapt")
            .appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root.deletingLastPathComponent())
    }

    private static let barcode01 = "ACGGTCTAGCATGTCA"
    private static let barcode02 = "TGCATCCGGATAACGT"

    func testTheCutadaptRouteRecordsTheRootDigestInEveryBarcodeAndTheUnassignedReads() async throws {
        try await requireManagedTools([.cutadapt, .seqkit])
        let (rootBundle, text) = try writeRootBundle()
        let kitCSV = root.appendingPathComponent("kit.csv")
        try "id,sequence\nBC01,\(Self.barcode01)\nBC02,\(Self.barcode02)\n"
            .write(to: kitCSV, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: rootBundle.appendingPathComponent("reads.fastq"),
                sourceBundleURL: rootBundle,
                barcodeKit: try BarcodeKitRegistry.loadCustomKit(from: kitCSV, name: "kit"),
                outputDirectory: root.appendingPathComponent("virtual", isDirectory: true),
                barcodeLocation: .fivePrime,
                trimBarcodes: false,
                threads: 2,
                rootBundleURL: rootBundle,
                rootFASTQFilename: "reads.fastq",
                inputSequenceFormat: .fastq,
                captureTrimsForChaining: false
            ),
            progress: { _, _ in }
        )

        XCTAssertEqual(result.outputBundleURLs.count, 2, "one bundle for each barcode")
        let unassigned = try XCTUnwrap(result.unassignedBundleURL, "the unassigned reads are kept")
        let bytes = Data(text.utf8)
        let expected = FASTQRootDigest(files: [
            .init(path: "reads.fastq", byteCount: Int64(bytes.count), value: Self.sha256(bytes)),
        ])
        for bundle in result.outputBundleURLs + [unassigned] {
            let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: bundle), bundle.lastPathComponent)
            XCTAssertEqual(manifest.rootDigest, expected, bundle.lastPathComponent)
        }
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Four BC01 reads, three BC02 reads and three reads with no barcode, as in
    /// `DemultiplexCutadaptStoredStatisticsConformanceTests`.
    private func writeRootBundle() throws -> (URL, String) {
        typealias Fixture = DemultiplexStoredStatisticsTests
        var reads: [(id: String, sequence: String)] = []
        for (index, insert) in [80, 91, 102, 113].enumerated() {
            reads.append(("bc01-\(index)", Self.barcode01 + Fixture.bases(insert, seed: 100 + index)))
        }
        for (index, insert) in [85, 96, 107].enumerated() {
            reads.append(("bc02-\(index)", Self.barcode02 + Fixture.bases(insert, seed: 110 + index)))
        }
        for (index, length) in [94, 105, 116].enumerated() {
            reads.append(("none-\(index)", Fixture.bases(length, seed: 120 + index)))
        }
        let bundle = root.appendingPathComponent("root.\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let text = Fixture.fastq(reads)
        try text.write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        return (bundle, text)
    }

    private func requireManagedTools(_ tools: [NativeTool]) async throws {
        for tool in tools {
            guard (try? await NativeToolRunner.shared.toolPath(for: tool)) != nil else {
                try ToolAvailability.skipOrFail("Managed \(tool.rawValue) is not available")
                throw XCTSkip("unreachable")
            }
        }
    }
}
