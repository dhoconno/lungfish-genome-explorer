// DemultiplexSharedNameUnassignedConformanceTests.swift - A symmetric long-read run whose sheet gives one sample two barcodes keeps one Unassigned file
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane X2-1, DEMUX-SHARED-NAME-UNASSIGNED-TWO-FILES. A sheet that gives one sample two barcodes names the
/// sample on two lines of the adapter file, so Cutadapt writes plain outputs that are gzipped after pass 1. Pass 2 of a
/// symmetric long-read kit then added its one-end reads to the plain path `unassigned.fastq` beside the gzipped
/// `unassigned.fastq.gz`, and both files reached the Unassigned bundle. The tests run Cutadapt and seqkit.
final class DemultiplexSharedNameUnassignedConformanceTests: XCTestCase {
    var project: URL!
    var dir: URL!

    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemultiplexSharedNameUnassignedConformanceTests-\(UUID().uuidString).lungfish", isDirectory: true)
        dir = project.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let project { try? FileManager.default.removeItem(at: project) }
    }

    /// ONT Native Barcoding 24 with a sheet of one sample S1 on barcode13 and barcode14, error 0, overlap 20. Four reads:
    /// barcode13 at both ends (S1), barcode13 at the start only, barcode13 at the end only, and no barcode. Pass 1 leaves
    /// the read with no barcode in Unassigned and pass 2 sends the two one-end reads there, so Unassigned is one file of
    /// three reads, each once.
    func testASampleOnTwoBarcodesEndsWithOneUnassignedFileThatHoldsEachReadOnce() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
        }
        let kit = BarcodeKitRegistry.ontNativeBarcoding24
        let barcode = try XCTUnwrap(kit.barcodes.first { $0.id == "barcode13" })
        let context = ONTNativeAdapterContext()
        let insert = String(repeating: "GATTACA", count: 20)
        let five = context.fivePrimeSpec(barcodeSequence: barcode.i7Sequence)
        let three = context.threePrimeSpec(barcodeSequence: barcode.i7Sequence)
        let sequences = [five + insert + three, five + insert, insert + three, insert]
        let input = dir.appendingPathComponent("input.fastq")
        try sequences.enumerated()
            .map { "@read_\($0.offset)\n\($0.element)\n+\n\(String(repeating: "I", count: $0.element.count))\n" }
            .joined().write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input, barcodeKit: kit, outputDirectory: dir.appendingPathComponent("demux", isDirectory: true),
                barcodeLocation: .bothEnds, symmetryMode: .symmetric, errorRate: 0.0, minimumOverlap: 20,
                trimBarcodes: true, threads: 1,
                sampleAssignments: [
                    FASTQSampleBarcodeAssignment(sampleID: "S1", forwardBarcodeID: "barcode13"),
                    FASTQSampleBarcodeAssignment(sampleID: "S1", forwardBarcodeID: "barcode14"),
                ],
                // Four reads are too few for the chance check to judge, which is not what this test is about.
                keepsUncheckedSamples: true
            ),
            progress: { _, _ in }
        )

        let bundle = try XCTUnwrap(result.unassignedBundleURL)
        let files = try FileManager.default.contentsOfDirectory(atPath: bundle.path)
            .filter { $0.hasSuffix(".fastq") || $0.hasSuffix(".fastq.gz") }.sorted()
        var ids: [String] = []
        for name in files {
            for try await record in FASTQReader(validateSequence: false).records(from: bundle.appendingPathComponent(name)) {
                ids.append(record.identifier)
            }
        }
        print("SHAREDNAMEUNASSIGNED files \(files); ids \(ids.sorted()); unassigned \(result.manifest.unassigned.readCount); "
              + "barcodes \(result.manifest.barcodes.map { "\($0.barcodeID) \($0.readCount)" })")
        XCTAssertEqual(files.count, 1, "Unassigned is one file, not \(files)")
        XCTAssertEqual(ids.sorted(), ["read_1", "read_2", "read_3"], "each unassigned read once")
        XCTAssertEqual(result.manifest.unassigned.readCount, 3)
        XCTAssertEqual(result.manifest.barcodes.map(\.barcodeID), ["S1"])
        XCTAssertEqual(result.manifest.barcodes.first?.readCount, 1)
        XCTAssertEqual(result.manifest.inputReadCount, 4, "every input read is accounted for")
    }
}
