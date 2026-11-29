// VariantGenePlainKeyListTests.swift - A plain GENE or SYMBOL key that holds a comma-joined list is compared by member
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row GENE-PLAIN-KEY-LIST (S3, BIO-c ruling, lane W8-3). In a VCF INFO value a comma separates list items, and a record
// with several transcripts can carry `SYMBOL=GENEC,GENEB`, the form `bcftools +split-vep -c SYMBOL` writes. The gene alias
// reads the plain keys GENE and SYMBOL beside the list keys ANN_Gene and CSQ_SYMBOL, but it compared a plain key by its
// whole value, so `gene=GENEB` missed that record and `gene!=GENEB` listed it. A plain gene key is a list key now. A value
// that holds a comma is still a whole joined list and keeps the whole-value compare.

import XCTest
@testable import LungfishIO
@testable import LungfishApp

@MainActor
final class VariantGenePlainKeyListTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-gene-plain-list-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    // MARK: - Fixture

    /// A file whose only gene key is the plain `key`. Position 150 lists GENEC then GENEB, 250 names GENEA, 350 names
    /// GENEB alone and 450 lists GENEB2 then GENEC.
    private static func vcf(key: String) -> String {
        let genes: [(pos: Int, value: String)] = [(150, "GENEC,GENEB"), (250, "GENEA"), (350, "GENEB"), (450, "GENEB2,GENEC")]
        var lines = [
            "##fileformat=VCFv4.2",
            "##contig=<ID=chr1,length=1000>",
            "##INFO=<ID=\(key),Number=.,Type=String,Description=\"Gene symbols of the record\">",
            "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO",
        ]
        for gene in genes {
            lines.append("chr1\t\(gene.pos)\trs\(gene.pos)\tA\tG\t40\tPASS\t\(key)=\(gene.value)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Tests

    /// The ruling's case. With `SYMBOL=GENEC,GENEB` on one record, `gene=GENEB` counts it and `gene!=GENEB` drops it.
    func testAPlainGeneKeyThatHoldsAListIsComparedByItsMembers() throws {
        for key in ["SYMBOL", "GENE"] {
            let database = try VariantDatabase(url: try importDatabase(Self.vcf(key: key), name: "plain-\(key)"))
            XCTAssertEqual(
                typedPositions("gene=GENEB", in: database), [150, 350], "\(key): gene=GENEB counts the record that lists GENEB")
            XCTAssertEqual(typedPositions("gene!=GENEB", in: database), [250, 450], "\(key): gene!=GENEB drops it")
            XCTAssertEqual(typedPositions("gene=GENEC", in: database), [150, 450], "\(key): gene=GENEC")
            XCTAssertEqual(typedPositions("gene!=GENEC", in: database), [250, 350], "\(key): gene!=GENEC")
            // A member is a whole symbol, so GENEB2 is not GENEB.
            XCTAssertEqual(typedPositions("gene=GENEB2", in: database), [450], "\(key): gene=GENEB2")
        }
    }

    /// A plain key typed in full is a list key too, and a value that holds a comma is a whole joined list.
    func testATypedPlainGeneKeyAndAJoinedListValue() throws {
        let database = try VariantDatabase(url: try importDatabase(Self.vcf(key: "SYMBOL"), name: "typed-symbol"))
        XCTAssertEqual(typedPositions("SYMBOL=GENEB", in: database), [150, 350], "SYMBOL=GENEB")
        XCTAssertEqual(typedPositions("SYMBOL!=GENEB", in: database), [250, 450], "SYMBOL!=GENEB")

        let joined = VariantDatabase.InfoFilter(key: "SYMBOL", op: .eq, value: "GENEC,GENEB")
        let found = database.queryForTable(infoFilters: [joined]).map(\.position).map { $0 + 1 }.sorted()
        XCTAssertEqual(found, [150], "a value that holds a comma is compared whole")
    }

    // MARK: - Helpers

    /// The positions the filter bar finds for `text` in `database`.
    private func typedPositions(_ text: String, in database: VariantDatabase) -> [Int] {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.infoColumnKeys = database.infoKeys().map { (key: $0.key, type: $0.type, description: $0.description) }
        return database.queryForTable(infoFilters: drawer.parseVariantFilterText(text).infoFilters)
            .map(\.position).map { $0 + 1 }.sorted()
    }

    private func importDatabase(_ vcf: String, name: String) throws -> URL {
        let vcfURL = directory.appendingPathComponent("\(name).vcf")
        try vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        let dbURL = directory.appendingPathComponent("\(name).db")
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL)
        return dbURL
    }
}
