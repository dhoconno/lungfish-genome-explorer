// ExecutorRunAdoptionRecordedReadCountTests.swift - An adopted bundle's sidecar records the count and instrument of its stored
// reads, as an import's does (ruling ADOPT-PARITY steps 4 and 5)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishIO
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExecutorRunAdoptionRecordedReadCountTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionRecordedReadCount")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// The payload's Illumina mates and the single reads after them: 1,205 records, so a scan bounded at 1,000 reads pairs alone.
    private static let pairs = 600
    private static let singles = 5

    private static func payloadBytes() -> Data {
        var text = ""
        func record(_ name: String) { text += "@\(name)\nACGTACGTAC\n+\nIIIIIIIIII\n" }
        for index in 0..<pairs {
            record("A00123:8:HFWV2DSXX:1:1101:\(1000 + index):1000 1:N:0:ATCACG")
            record("A00123:8:HFWV2DSXX:1:1101:\(1000 + index):1000 2:N:0:ATCACG")
        }
        for index in 0..<singles { record("A00123:8:HFWV2DSXX:1:1102:\(1000 + index):2000 1:N:0:ATCACG") }
        return Data(text.utf8)
    }

    /// The returned folder of `ExecutorReturnedFolder` with this payload, gzip-compressed as a node writes it, and a record
    /// whose payload, Q20 and Q30 count and seqkit input name its bytes.
    private func returnedWithPairedPayload() async throws -> ExecutorReturnedFolder {
        var returned = try ExecutorReturnedFolder.make(root: root, clumping: .bbtools)
        let plain = root.appendingPathComponent("payload.fastq")
        try Self.payloadBytes().write(to: plain)
        let payloadURL = returned.folder.appendingPathComponent(ExecutorPlanEmitter.payloadPath)
        try FileManager.default.removeItem(at: payloadURL)
        try await SystemToolProbe.gzip(plain, to: payloadURL)
        let bytes = try Data(contentsOf: payloadURL)
        let own = ExecutorFileDigest(
            relativePath: ExecutorPlanEmitter.payloadPath, sha256: PortableDigest.sha256Hex(of: bytes), size: Int64(bytes.count)
        )
        let records = Int64(2 * Self.pairs + Self.singles)
        returned.record.payloads = [ExecutorPayloadRecord(
            relativePath: own.relativePath, sha256: own.sha256, size: own.size, recordCount: records, recordCountFile: own
        )]
        for index in returned.record.steps.indices {
            if returned.record.steps[index].qualityCounts != nil {
                returned.record.steps[index].qualityCounts = ExecutorQualityCounts(
                    baseCount: 10 * records, q20Count: 10 * records, q30Count: 10 * records, recordCount: records, file: own
                )
            }
            if returned.record.steps[index].kind == .statistics { returned.record.steps[index].inputFile = own }
        }
        try returned.write()
        return returned
    }

    /// Step 4: the adopt records the stored reads' count, size and instrument from one scan of the whole stored file, as
    /// `FASTQBatchImporter.recordCount(ofStored:...)` does on the Mac import, and a scan bounded at 1,000 records of the adopted
    /// file gives the layout of the whole-file count.
    func testAdoptedSidecarRecordsTheStoredReadsCountAndInstrument() async throws {
        let returned = try await returnedWithPairedPayload()
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let bundle = try await ExecutorRunAdoption.adopt(resultFolder: returned.folder, projectDirectory: project)
        let fastq = bundle.appendingPathComponent("S.fastq.gz")
        let metadata = try XCTUnwrap(FASTQMetadataStore.load(for: fastq))
        let scan = try FASTQReadLayoutClassifier.scanMates(in: fastq)
        XCTAssertTrue(scan.scannedWholeFile)
        XCTAssertEqual(scan.matePairs, Self.pairs)
        XCTAssertEqual(scan.unpairedRecords, Self.singles)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: fastq.path)[.size] as? NSNumber).int64Value
        XCTAssertNotNil(metadata.recordedReadCount, "the adopted sidecar records no read count")
        XCTAssertEqual(metadata.recordedReadCount?.pairedR1, Self.pairs)
        XCTAssertEqual(metadata.recordedReadCount?.unpaired, Self.singles)
        XCTAssertEqual(metadata.recordedReadCount?.storedSizeBytes, size)
        XCTAssertEqual(metadata.sequencerInstrument, scan.instrument)

        // The layout question of the ruling: S1 if the bounded answer differs from the whole-file count's.
        let hints = FASTQPairingMetadataHints()
        let bounded = FASTQReadLayoutClassifier.classifyFile(fastq, limit: 1000, metadata: hints, wholeFileScanOutranksTheMerge: true)
        let whole = FASTQReadLayoutClassifier.classify(
            scannedRecords: scan.scannedRecords, matePairs: scan.matePairs, unpairedRecords: scan.unpairedRecords,
            scannedWholeFile: true, metadata: hints, wholeFileScanOutranksTheMerge: true
        )
        XCTAssertEqual(bounded.layout, whole.layout, "S1: adopted layout wrong (\(bounded.reason))")
    }
}
