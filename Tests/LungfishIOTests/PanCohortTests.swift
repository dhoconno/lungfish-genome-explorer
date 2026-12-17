// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest

final class PanCohortTests: XCTestCase {
    private let header = """
    ##fileformat=VCFv4.3
    ##contig=<ID=chr7,length=100000>
    ##contig=<ID=chr8,length=100000>
    ##INFO=<ID=NOTE,Number=1,Type=String,Description="Fixture annotation">
    ##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">
    ##FORMAT=<ID=PS,Number=1,Type=Integer,Description="Phase set">
    #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tFirst\tSecond
    """ + "\n"

    private func importRows(_ rows: String, in area: URL) throws -> URL {
        let project = area.appendingPathComponent("Cohort.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        try Data(#"{"name":"Cohort"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        let source = area.appendingPathComponent("Calls.vcf")
        try Data((header + rows).utf8).write(to: source)
        return try PangenomeBundle.importFile(source, into: project)
    }

    private func open(_ bundle: URL) throws -> PanCohort {
        guard case .cohort(let vcf) = try PangenomeBundle.read(bundle).content else {
            throw PanError("Expected a cohort VCF.")
        }
        return vcf
    }

    func testInclusiveQueriesPreserveEveryRecordAtPageBoundaries() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        // Cross two 2,048-row boundaries and a 1 MiB verification page. Positions
        // 2,048 and 4,096 each appear on both sides of the respective row boundary.
        var rows = ""
        let note = String(repeating: "A", count: 250)
        for index in 1...4100 {
            let pos = index == 2049 || index == 4097 ? index - 1 : index
            rows += "chr7\t\(pos)\tid\(index)\tA\tG,C\t50\tPASS\tNOTE=\(note)\tGT:PS\t0|2:123\t./.\n"
        }
        rows += "chr8\t2048\tlast\tC\tT\t.\t.\t.\tGT\t1\t0/0\n"
        let bundle = try importRows(rows, in: area)
        let bytes = try Data(contentsOf: bundle.appendingPathComponent("dataset.pan"))
        XCTAssertEqual(bytes, Data((header + rows).utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundle.appendingPathComponent("loci.json").path))
        try FileManager.default.removeItem(at: area.appendingPathComponent("Calls.vcf"))
        let vcf = try open(bundle)
        for pos in [4096, 2048] {
            let hits = try vcf.query(contig: "chr7", start: pos, end: pos, limit: 1001)
            XCTAssertEqual(hits.map(\.name), ["id\(pos)", "id\(pos + 1)"])
            XCTAssertEqual(Set(hits.map(\.id)).count, 2)
            let first = try XCTUnwrap(hits.first)
            XCTAssertEqual(first.calls.map(\.gt), ["0|2", "./."])
            XCTAssertEqual(first.calls.first?.phaseSet, "123")
            let span = try vcf.query(contig: "chr7", start: pos - 1, end: pos + 2, limit: 10)
            XCTAssertEqual(span.map(\.pos), [pos - 1, pos, pos, pos + 2])
            XCTAssertEqual(span.dropFirst().first?.id, first.id)
            XCTAssertTrue(try vcf.query(contig: "chr7", start: pos + 1, end: pos + 1, limit: 1).isEmpty)
        }
        XCTAssertEqual(try vcf.query(contig: "chr7", start: 1, end: 4100, limit: 1001).count, 1001)
        XCTAssertThrowsError(try vcf.query(contig: "chr7", start: 1, end: 4100, limit: 1002))
        XCTAssertThrowsError(try vcf.query(contig: "chr7", start: 0, end: 4100, limit: 10))
        XCTAssertThrowsError(try vcf.query(contig: "chr7", start: 22, end: 21, limit: 10))
        XCTAssertThrowsError(try vcf.query(contig: "unknown", start: 1, end: 20, limit: 10))
        let other = try vcf.query(contig: "chr8", start: 2048, end: 2048, limit: 1)
        XCTAssertEqual(other.map(\.name), ["last"])
        XCTAssertEqual(other.first?.calls.map(\.gt), ["1", "0/0"])
    }

    func testSameSizeMutationIsDetectedAtOpenOrQuery() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let row = "chr7\t99\tv\tC\tT\t50\tPASS\t.\tGT\t0/1\t0/0\n"
        let bundle = try importRows(row, in: area)
        let modified = header + row.replacingOccurrences(of: "0/1", with: "1/1")
        try Data(modified.utf8).write(to: bundle.appendingPathComponent("dataset.pan"))
        XCTAssertThrowsError(try open(bundle).query(contig: "chr7", start: 99, end: 99, limit: 1))
    }

    func testUnsortedOrNoncontiguousContigsAreRejected() throws {
        let a = "chr7\t11\ta\tC\tT\t50\tPASS\t.\tGT\t1\t0\n"
        let b = "chr7\t12\tb\tC\tG\t50\tPASS\t.\tGT\t1\t0\n"
        let c = "chr8\t11\tc\tC\tG\t50\tPASS\t.\tGT\t0\t1\n"
        for rows in [b + a, a + c + b] {
            let area = try TestTempDirectory.make()
            defer { TestTempDirectory.cleanup(area) }
            XCTAssertThrowsError(try importRows(rows, in: area))
        }
    }

    func testSyntheticBGZFMultiSampleAndDamagedBlock() throws {
        // bgzip -c of a synthetic, single-site VCFv4.3 with GT:PS:LAA. No external tools at test time.
        let encoded = """
        H4sIBAAAAAAA/wYAQkMCAN8Afc3Ba8IwFMfx8/OvEHstUtlgl2WQWeMC0XZttntWnm0gJpK+Cf73VsWDPXh78OXzfkmysw53
        Ie4Nsd+lOL7OXyZJ0gRPtmXvMmdNF99Sh76lji2yLPsYsiiqDdfXvNbp9n//h5EtUn06IKspWt+mOfZNtAeywbPZGn2gIc5G
        uKxHWHrCFuOjLjvT47RHGnPF+d3Pn3gVGuOmxhFGbwiHy6HD/vJt+VUVGyiLGmQO1UoAVxq+f7gCIZVeVSC3ooDbJHD4nJwB
        h3MhVjABAAAfiwgEAAAAAAD/BgBCQwIATQBLzigy5zQy5NTjdOd01gnhNDXgDHAMDgbxQ6wCgq18HB05DWqMrIwMrYw49fQN
        rfSsDLkALbHx6TUAAAAfiwgEAAAAAAD/BgBCQwIAGwADAAAAAAAAAAAA
        """
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let project = area.appendingPathComponent("Test.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        try Data(#"{"name":"Test"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        let source = area.appendingPathComponent("Calls.msVCF.gz")
        var bytes = try XCTUnwrap(Data(base64Encoded: encoded, options: .ignoreUnknownCharacters))
        try bytes.write(to: source)
        let cohort = try open(PangenomeBundle.importFile(source, into: project))
        let hits = try cohort.query(contig: "chr7", start: 21, end: 21, limit: 10)
        let row = try XCTUnwrap(hits.first)
        XCTAssertEqual(row.alt, "C,T")
        XCTAssertEqual(row.calls.map(\.gt), ["0|2", "./1"])
        XCTAssertEqual(row.calls.map(\.phaseSet), ["21", nil])
        XCTAssertTrue(row.calls[1].hasAlternate)
        XCTAssertFalse(row.calls[1].isComplete)
        try bytes.prefix(100).write(to: source)
        XCTAssertThrowsError(try PangenomeBundle.importFile(source, into: project))
        bytes[bytes.count - 36] ^= 1 // CRC32 before the 28-byte BGZF EOF member
        try bytes.write(to: source)
        XCTAssertThrowsError(try PangenomeBundle.importFile(source, into: project))
    }
}
