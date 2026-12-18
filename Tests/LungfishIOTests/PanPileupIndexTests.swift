// SPDX-License-Identifier: MIT
import CryptoKit
import Foundation
@testable import LungfishIO
import LungfishTestSupport
import XCTest

final class PanPileupIndexTests: XCTestCase {
    private let rows = """
    @HD\tVN:Z:1.0
    %pair\t10\t0\t10\t+\t>1>2>3>2>4<5\t10\t0\t10\t10\t10\t60\tcs:Z::10
    %pair\t7\t0\t7\t-\t>5<4<2<1\t7\t0\t7\t7\t7\t255\tcs:Z::7
    %pair\t2\t0\t2\t+\t>3\t2\t0\t2\t2\t2\t33\ttp:A:S
    bridge\t4\t0\t4\t+\t<5>7\t4\t0\t4\t4\t4\t0
    missing\t1\t0\t1\t+\t>1>999\t3\t0\t1\t1\t1\t40
    unknown\t9\t0\t9\t*\t*\t*\t*\t*\t*\t*\t0
    """

    private func fixture(_ folder: URL, _ text: String) throws -> (PanGBZ, PanReadMappingRecord) {
        let source = try XCTUnwrap(Bundle.module.url(forResource: "vg-fragments", withExtension: "gbz",
                                                    subdirectory: "Resources/Pangenome"))
        let project = folder.appendingPathComponent("Test.lungfish")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        try Data("{}".utf8).write(to: project.appendingPathComponent("metadata.json"))
        let bundle = try PangenomeBundle.importFile(source, into: project)
        guard case .gbz(let archive) = try PangenomeBundle.read(bundle).content else {
            throw PanError("Expected GBZ")
        }
        let gaf = folder.appendingPathComponent("alignments.gaf")
        try Data(text.utf8).write(to: gaf)
        let summary = try PanReadEvidence.summarize(
            gaf: gaf, gbz: archive, tsv: folder.appendingPathComponent("evidence.tsv"))
        let record = PanReadMappingRecord(graphSHA256: archive.index.digest, sample: "test", preset: "short",
                                          createdAt: Date(timeIntervalSince1970: 0), vgVersion: "test", summary: summary)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: folder.appendingPathComponent("mapping.json"))
        return (archive, record)
    }

    func testPrimaryEndsCompatibilityAndRepeatedPostings() async throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let (archive, record) = try fixture(folder, rows)
        let index = try await PanPileupIndex.load(folder: folder, record: record, archive: archive)
        XCTAssertEqual(index.graphSHA256, record.graphSHA256)
        XCTAssertEqual(index.copies.map(\.sample), ["opposite", "ref", "sample", "sample"])
        XCTAssertEqual(index.copies.map(\.phase), [1, 0, 1, 2])
        XCTAssertEqual(index.reads.map(\.name), ["%pair", "%pair", "bridge", "missing"])
        XCTAssertEqual(index.reads.map(\.compatible), [[1], [0, 2], [], nil])
        XCTAssertEqual(index.reads[0].nodes.map(\.handle), [2, 4, 6, 4, 8, 11])
        XCTAssertEqual(index.reads[0].cs, ":10")
        XCTAssertTrue(index.reads[1].reverse)
        XCTAssertEqual(index.reads[1].mapq, 255)
        XCTAssertEqual(index.candidates(nodeID: 2), [0, 1])
        XCTAssertEqual(index.candidates(nodeID: 3), [0])
        XCTAssertEqual(index.candidates(nodeID: 5), [0, 1, 2])
        XCTAssertTrue(index.reads[3].nodes.isEmpty)
        XCTAssertEqual(index.candidates(nodeID: 1), [0, 1])
    }

    func testOffsetsClipInTraversalDirectionAndOmitFlankingNodes() async throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let text = "clipped\t6\t1\t5\t+\t>1>2>3>2>4<5\t10\t5\t9\t4\t4\t25"
        let (archive, record) = try fixture(folder, text)
        let index = try await PanPileupIndex.load(folder: folder, record: record, archive: archive)
        let read = try XCTUnwrap(index.reads.first)
        XCTAssertEqual(read.length, 6)
        XCTAssertEqual(read.nodes.map(\.handle), [4, 8, 11])
        XCTAssertEqual(read.nodes.map(\.offsets), [0..<1, 0..<2, 0..<1])
        XCTAssertTrue(index.candidates(nodeID: 3).isEmpty)
        XCTAssertNil(read.cs)
    }

    func testRejectsTruncationForeignGraphAndLinkedGAF() async throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let (archive, record) = try fixture(folder, rows)
        func expectFailure(_ selected: PanReadMappingRecord) async {
            do {
                _ = try await PanPileupIndex.load(folder: folder, record: selected, archive: archive)
                XCTFail("Opened invalid mapping")
            } catch {}
        }
        await expectFailure(.init(graphSHA256: String(repeating: "0", count: 64), sample: record.sample,
                                  preset: record.preset, createdAt: record.createdAt, vgVersion: record.vgVersion,
                                  summary: record.summary))
        let gaf = folder.appendingPathComponent("alignments.gaf")
        try Data(rows.split(separator: "\n").dropLast().joined(separator: "\n").utf8).write(to: gaf)
        await expectFailure(record)
        let target = folder.appendingPathComponent("other.gaf")
        try Data(rows.utf8).write(to: target)
        try FileManager.default.removeItem(at: gaf)
        try FileManager.default.createSymbolicLink(at: gaf, withDestinationURL: target)
        await expectFailure(record)
    }

    func testReceiptRejectsSubstitutionEvenWhenCountsMatch() async throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let (archive, record) = try fixture(folder, rows)
        let digest = SHA256.hash(data: Data(rows.utf8)).map { String(format: "%02x", $0) }.joined()
        let receipt = #"{"outputs":[{"path":"@/old/alignments.gaf","checksumSHA256":"\#(digest)"}]}"#
        try Data(receipt.utf8).write(to: folder.appendingPathComponent(".lungfish-provenance.json"))
        _ = try await PanPileupIndex.load(folder: folder, record: record, archive: archive)
        try Data(rows.replacingOccurrences(of: "%pair", with: "other").utf8)
            .write(to: folder.appendingPathComponent("alignments.gaf"))
        do {
            _ = try await PanPileupIndex.load(folder: folder, record: record, archive: archive)
            XCTFail("Expected checksum mismatch")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("checksum"))
        }
    }

    func testIndexedResultPreservesAllPrimaryRowsAndCopyMatches() async throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let (archive, initial) = try fixture(folder, rows)
        let baseline = try await PanPileupIndex.load(folder: folder, record: initial, archive: archive)
        let mapped = rows.split(separator: "\n").dropLast().joined(separator: "\n")
        let gaf = folder.appendingPathComponent("alignments.gaf")
        let indexFile = folder.appendingPathComponent("pileup.bin")
        let mapping = folder.appendingPathComponent("mapping.json")
        try Data(mapped.utf8).write(to: gaf)
        let summary = try PanReadEvidence.summarizeIndexed(
            gaf: gaf, gbz: archive, tsv: folder.appendingPathComponent("mapped.tsv"),
            pileup: indexFile, omittedUnmapped: 1)
        XCTAssertEqual(summary, initial.summary)
        func save(_ omitted: Int) throws {
            let encoded = PanReadMappingRecord(graphSHA256: initial.graphSHA256, sample: initial.sample,
                                               preset: initial.preset, createdAt: initial.createdAt, vgVersion: "test",
                                               summary: summary, omittedUnmapped: omitted)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(encoded).write(to: mapping)
        }
        try save(2)
        XCTAssertThrowsError(try PanReadMappingRecord.load(from: folder))
        try save(1)
        let record = try PanReadMappingRecord.load(from: folder)
        XCTAssertEqual(record.omittedUnmapped, 1)
        let fallback = try await PanPileupIndex.load(folder: folder, record: record, archive: archive)
        XCTAssertEqual(fallback.reads.map(\.name), baseline.reads.map(\.name))
        func receipt() throws {
            let outputs = try [gaf, indexFile].map { url -> [String: String] in
                let digest = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
                return ["path": url.lastPathComponent, "checksumSHA256": digest]
            }
            try JSONSerialization.data(withJSONObject: ["outputs": outputs])
                .write(to: folder.appendingPathComponent(".lungfish-provenance.json"))
        }
        try receipt()
        let index = try await PanPileupIndex.load(folder: folder, record: record, archive: archive)
        XCTAssertEqual(index.reads.map(\.name), baseline.reads.map(\.name))
        XCTAssertEqual(index.reads.map(\.compatible), baseline.reads.map(\.compatible))
        XCTAssertEqual(index.reads.map(\.nodes), baseline.reads.map(\.nodes))
        XCTAssertEqual(index.reads.map(\.cs), baseline.reads.map(\.cs))
        XCTAssertEqual(index.reads.map(\.reverse), baseline.reads.map(\.reverse))
        XCTAssertEqual(index.reads.map(\.mapq), baseline.reads.map(\.mapq))
        XCTAssertEqual(index.candidates(nodeID: 2), [0, 1])
        let original = try Data(contentsOf: indexFile)
        func expectFailure() async {
            do {
                _ = try await PanPileupIndex.load(folder: folder, record: record, archive: archive)
                XCTFail("Opened an invalid index")
            } catch {}
        }
        try original.dropLast().write(to: indexFile)
        await expectFailure()
        try receipt()
        await expectFailure()
        var invalid = original
        // Malformed variable length with a matching receipt.
        invalid[PanPileupWriter.header + 7] = 0xFF
        try invalid.write(to: indexFile)
        try receipt()
        await expectFailure()
        try original.write(to: indexFile)
        try Data(mapped.replacingOccurrences(of: "%pair", with: "other").utf8).write(to: gaf)
        try receipt()
        await expectFailure()
        // A live viewport retains checked bytes after a project file changes.
        XCTAssertEqual(index.reads.first?.name, "%pair")
    }

    func testOptionalIndexLimitPreservesFullEvidenceAndStrictWriterStillFails() throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        // A declared query length one above UInt32 exercises the format limit
        // without writing a gigabyte. Put it between other mapped records.
        let long = rows.replacingOccurrences(of: "bridge\t4\t", with: "bridge\t4294967296\t")
        let (archive, baseline) = try fixture(folder, long)
        let gaf = folder.appendingPathComponent("alignments.gaf")
        let tsv = folder.appendingPathComponent("indexed.tsv")
        let pileup = folder.appendingPathComponent("pileup.bin")
        XCTAssertThrowsError(try PanReadEvidence.summarizeIndexed(gaf: gaf, gbz: archive, tsv: tsv, pileup: pileup)) {
            XCTAssertTrue($0 is PanPileupWriter.CapacityExceeded)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: tsv.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pileup.path))
        let result = try PanReadEvidence.summarizeForMapping(gaf: gaf, gbz: archive, tsv: tsv, pileup: pileup)
        XCTAssertFalse(result.indexed)
        XCTAssertEqual(result.summary, baseline.summary)
        XCTAssertEqual(try Data(contentsOf: tsv), try Data(contentsOf: folder.appendingPathComponent("evidence.tsv")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pileup.path))
    }

    func testOptionalIndexNeverSilencesMalformedInputOrOverwritesExistingFiles() throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let (archive, _) = try fixture(folder, rows)
        let gaf = folder.appendingPathComponent("alignments.gaf")
        let tsv = folder.appendingPathComponent("indexed.tsv")
        let pileup = folder.appendingPathComponent("pileup.bin")
        let saved = Data("occupied".utf8)
        try saved.write(to: pileup)
        XCTAssertThrowsError(try PanReadEvidence.summarizeForMapping(gaf: gaf, gbz: archive, tsv: tsv, pileup: pileup))
        XCTAssertEqual(try Data(contentsOf: pileup), saved)
        try FileManager.default.removeItem(at: pileup)
        try Data((rows + "\nbroken\n").utf8).write(to: gaf)
        XCTAssertThrowsError(try PanReadEvidence.summarizeForMapping(gaf: gaf, gbz: archive, tsv: tsv, pileup: pileup))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tsv.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pileup.path))
    }

    func testMappedOnlyWriterRejectsUnmappedInputAndDoesNotPublish() throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let (archive, _) = try fixture(folder, rows)
        let tsv = folder.appendingPathComponent("mapped.tsv")
        let pileup = folder.appendingPathComponent("pileup.bin")
        XCTAssertThrowsError(try PanReadEvidence.summarizeIndexed(
            gaf: folder.appendingPathComponent("alignments.gaf"), gbz: archive,
            tsv: tsv, pileup: pileup, omittedUnmapped: 1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tsv.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pileup.path))
    }
}
