// SPDX-License-Identifier: MIT
import CryptoKit
import Foundation
@testable import LungfishIO
import LungfishTestSupport
import XCTest

final class PanReadEvidenceTests: XCTestCase {
    func testEvictedGraphPagesAreVerifiedAgainOnReload() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let url = area.appendingPathComponent("pages.bin")
        let first = Data(repeating: 17, count: 1 << 20)
        let tail = Data(repeating: 31, count: 64)
        try (first + tail).write(to: url)
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let hashes = [first, tail].map { Data(SHA256.hash(data: $0)) }
        let reader = try GBZReader(handle, pages: hashes, pageLimit: 1)
        XCTAssertEqual(try reader.byte(0), 17)
        XCTAssertEqual(try reader.byte(first.count + 63), 31)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Data([99]))
        XCTAssertThrowsError(try reader.byte(0))
    }

    /// vg-fragments.gbz has a repeated node, two phases of sample, an opposite
    /// traversal, two separated ref fragments and an alternating tandem repeat.
    private func fixture(_ area: URL) throws -> PanGBZ {
        let source = try XCTUnwrap(Bundle.module.url(
            forResource: "vg-fragments", withExtension: "gbz", subdirectory: "Resources/Pangenome"
        ))
        let project = area.appendingPathComponent("Test.lungfish")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        try Data(#"{"name":"Test"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        let bundle = try PangenomeBundle.importFile(source, into: project)
        guard case .gbz(let gbz) = try PangenomeBundle.read(bundle).content else {
            throw PanError("Expected synthetic GBZ.")
        }
        return gbz
    }

    private func analyze(_ text: String) throws -> (PanReadEvidence.Summary, [[String]]) {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let gaf = area.appendingPathComponent("input.gaf")
        let tsv = area.appendingPathComponent("evidence.tsv")
        try Data(text.utf8).write(to: gaf)
        let result = try PanReadEvidence.summarize(gaf: gaf, gbz: fixture(area), tsv: tsv)
        let lines = try String(contentsOf: tsv, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, result.alignments + 1)
        let rows = lines.dropFirst().map { $0.components(separatedBy: "\t") }
        XCTAssertTrue(rows.allSatisfy { $0.count == 16 })
        return (result, rows)
    }

    func testSignedWalksFragmentsPhasesAndRepeatedVisits() throws {
        let (result, rows) = try analyze("""
        @HD\tVN:Z:1.0
        @RN\tabcd
        repeat\t10\t0\t10\t+\t>1>2>3>2>4<5\t10\t0\t10\t10\t10\t60\ttp:A:P
        reverse\t10\t0\t10\t-\t>5<4<2<3<2<1\t10\t0\t10\t10\t10\t60
        shared\t7\t0\t7\t+\t>1>2>4<5\t7\t0\t7\t7\t7\t60
        phase2\t7\t0\t7\t+\t>1>6>4<5\t7\t0\t7\t7\t7\t0
        tandem\t4\t0\t4\t+\t>9>10>9>10\t4\t0\t4\t4\t4\t255
        bridge\t4\t0\t4\t+\t<5>7\t4\t0\t4\t4\t4\t60
        wrongSign\t3\t0\t3\t+\t>2<4\t3\t0\t3\t3\t3\t60
        throughRepeat\t4\t0\t4\t+\t>2>3>2\t4\t0\t4\t4\t4\t60
        falseJoin\t5\t0\t5\t+\t>3>2>3\t5\t0\t5\t5\t5\t60
        """)
        XCTAssertEqual(result, .init(
            alignments: 9, secondary: 0, mapped: 9, unmapped: 0, singleAssembly: 5,
            multipleAssemblies: 1, partial: 3, unresolved: 0, clipped: 0,
            assemblies: [.init(sample: "opposite", phase: 1, exclusive: 0, shared: 1),
                         .init(sample: "ref", phase: 0, exclusive: 4, shared: 0),
                         .init(sample: "sample", phase: 1, exclusive: 0, shared: 1),
                         .init(sample: "sample", phase: 2, exclusive: 1, shared: 0)]
        ))
        XCTAssertEqual(rows[2][15], #"[["opposite",1],["sample",1]]"#)
        XCTAssertEqual(rows[4][15], #"[["ref",0]]"#)
        XCTAssertEqual(rows[5][13], "partial")
        XCTAssertEqual(rows[6][13], "partial")
        XCTAssertEqual(rows[8][13], "partial") // Both edges occur but never in this order.
        XCTAssertEqual(result.assemblies[1].reportedPhase, 0)
        XCTAssertNil(PanReadEvidence.Assembly(sample: "x", phase: Int(UInt32.max),
                                               exclusive: 1, shared: 0).reportedPhase)
    }

    func testTerminalInsertionsAndBothMatesCountSeparately() throws {
        let (result, _) = try analyze("""
        pair/1\t4\t0\t4\t+\t>3\t2\t0\t2\t2\t4\t60\tcs:Z::2+GG\tfn:Z:pair/2\tpd:b:1\ttp:A:P
        pair/2\t4\t0\t4\t+\t<3\t2\t0\t2\t2\t4\t60\tcs:Z:+CC:2\tfp:Z:pair/1\tpd:b:1\ttp:A:P
        internal\t4\t0\t4\t+\t>3\t2\t0\t2\t2\t4\t60\tcs:Z::1+GG:1\tcg:Z:1M2I1M
        soft\t4\t0\t4\t+\t>3\t2\t0\t2\t2\t4\t60\tcg:Z:2M2S
        """)
        XCTAssertEqual(result.alignments, 4)
        XCTAssertEqual(result.clipped, 3)
        XCTAssertEqual(result.assemblies, [.init(sample: "ref", phase: 0, exclusive: 4, shared: 0)])
    }

    func testAllUnmappedIsValid() throws {
        let (result, _) = try analyze("""
        @HD\tVN:Z:1.0
        @RN\tabcd
        pair/1\t150\t0\t150\t*\t*\t*\t*\t*\t*\t*\t0\ttp:A:P
        pair/2\t150\t0\t150\t*\t*\t*\t*\t*\t*\t*\t0\ttp:A:P
        """)
        XCTAssertEqual(result.alignments, 2)
        XCTAssertEqual(result.unmapped, 2)
        XCTAssertEqual(result.mapped, 0)
        XCTAssertTrue(result.assemblies.isEmpty)
    }

    func testRestrictionsToAlignedOffsetsAndSecondaryRecords() throws {
        let (result, rows) = try analyze("""
        duplicate\t8\t3\t6\t+\t>1>2>3>2>4<5\t10\t5\t8\t3\t3\t60\tAS:i:3\ttp:A:P
        duplicate\t2\t0\t2\t+\t>3\t2\t0\t2\t2\t2\t60\ttp:A:S\tAS:i:2
        duplicate\t2\t0\t2\t+\t>1\t2\t0\t2\t2\t2\t60
        nohit\t150\t0\t150\t*\t*\t*\t*\t*\t*\t*\t0\tcs:Z:+NNN\ttp:A:P
        unknown\t2\t0\t2\t+\t>1>999\t3\t0\t2\t2\t2\t30
        stable\t1\t0\t1\t+\tchr1\t2\t1\t2\t1\t1\t30
        length\t1\t0\t1\t+\t>1\t20\t0\t1\t1\t1\t60
        """.replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(result.alignments, 7)
        XCTAssertEqual(result.secondary, 1)
        XCTAssertEqual(result.unmapped, 1)
        XCTAssertEqual(result.mapped, 5)
        XCTAssertEqual(result.clipped, 1)
        XCTAssertEqual(result.multipleAssemblies, 2)
        XCTAssertEqual(result.unresolved, 3)
        XCTAssertEqual(result.assemblies.map(\.exclusive), [0, 0, 0, 0])
        XCTAssertEqual(result.assemblies.map(\.shared), [2, 2, 2, 1])
        XCTAssertEqual(rows[0][15], #"[["opposite",1],["ref",0],["sample",1]]"#)
        XCTAssertEqual(rows[1][12], "1")
        XCTAssertEqual(rows[1][15], #"[["ref",0]]"#)
        XCTAssertEqual(rows[3][13], "unmapped")
        XCTAssertTrue(rows.suffix(3).allSatisfy { $0[13] == "unresolved" && $0[15] == "[]" })
    }

    func testMalformedInputLeavesNoPartialTableAndExistingOutputIsPreserved() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let graph = try fixture(area)
        let gaf = area.appendingPathComponent("input.gaf")
        let tsv = area.appendingPathComponent("evidence.tsv")
        let row = "ok\t2\t0\t2\t+\t>1\t2\t0\t2\t2\t2\t60"
        for text in ["", "@HD\tVN:Z:1.0", row + "\ntruncated", row + "0",
                     row + "\ttp:A:S\ttp:A:P", row.replacingOccurrences(of: ">1\t2", with: ">1\t1")] {
            try Data(text.utf8).write(to: gaf)
            XCTAssertThrowsError(try PanReadEvidence.summarize(gaf: gaf, gbz: graph, tsv: tsv))
            XCTAssertFalse(FileManager.default.fileExists(atPath: tsv.path))
        }
        var oversize = Data((row + "\tzz:Z:").utf8)
        oversize.append(Data(repeating: 65, count: 16 << 20))
        try oversize.write(to: gaf)
        XCTAssertThrowsError(try PanReadEvidence.summarize(gaf: gaf, gbz: graph, tsv: tsv))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tsv.path))
        try Data(row.utf8).write(to: gaf)
        try Data("keep".utf8).write(to: tsv)
        XCTAssertThrowsError(try PanReadEvidence.summarize(gaf: gaf, gbz: graph, tsv: tsv))
        XCTAssertEqual(try String(contentsOf: tsv, encoding: .utf8), "keep")
    }

    func testCrossChunkInputAndUnsafeQueryLabels() throws {
        let tag = String(repeating: "A", count: 1 << 20)
        let (result, rows) = try analyze("""
        =1+2%\t2\t0\t2\t+\t>3\t2\t0\t2\t2\t2\t30\tzz:Z:\(tag)\ttp:A:S
        @HD\t2\t0\t2\t+\t>3\t2\t0\t2\t2\t2\t30
        """)
        XCTAssertEqual(result.alignments, 2)
        XCTAssertEqual(result.secondary, 1)
        XCTAssertEqual(rows.map { $0[0] }, ["%3D1+2%25", "%40HD"])
    }
}
