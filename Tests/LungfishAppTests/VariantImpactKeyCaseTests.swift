// VariantImpactKeyCaseTests.swift - The impact cache tests impact keys without case
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row VARIANT-FILTER-EDGE-KEYS part 1 (S3, BIO-c ruling, lane W8-3). Every filter compares an INFO key without case, but
// the cache that builds the High Impact tables looked for an impact key by its exact spelling (IMPACT, impact, ANN_IMPACT
// or CSQ_IMPACT). A file whose only impact key is `Impact` built neither `_high_impact` nor `_tok_bio_hi`, so the High
// Impact chip showed no count. The cache compares the key without case now.
//
// The tables are built by `warmSmartTokenCaches`. The import has a builder of its own for the same tables
// (`VariantDatabase+CreateFromVCF.swift`, `createSmartTokenTables`), which this test does not reach: it warms the caches
// on a writable handle, as the cache API is meant to be used, and does not depend on what the import built.

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp
@testable import LungfishOperations

@MainActor
final class VariantImpactKeyCaseTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-impact-key-case-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    // MARK: - Fixture

    /// The only impact key of the file is `Impact`. Positions 100 and 300 are HIGH.
    private static let vcf = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=Impact,Number=1,Type=String,Description="Impact of the variant">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\trs100\tA\tG\t40\tPASS\tImpact=HIGH
        chr1\t200\trs200\tC\tT\t40\tPASS\tImpact=LOW
        chr1\t300\trs300\tG\tA\t40\tPASS\tImpact=HIGH
        chr1\t400\trs400\tT\tC\t40\tPASS\tImpact=MODERATE

        """

    // MARK: - Tests

    func testAFileWhoseOnlyImpactKeyIsMixedCaseBuildsTheHighImpactTableAndTheChipCounts() throws {
        let dbURL = try importDatabase(Self.vcf, name: "mixed-case-impact")
        do {
            let writable = try VariantDatabase(url: dbURL, readWrite: true)
            let keys = Set(writable.infoKeys().map(\.key))
            XCTAssertTrue(keys.contains("Impact"), "the file spells its impact key Impact: \(keys.sorted())")
            XCTAssertTrue(keys.isDisjoint(with: Set(VariantDatabase.impactInfoKeys)), "no known spelling of the impact key")

            writable.warmSmartTokenCaches(availableInfoKeys: keys)
            XCTAssertTrue(writable.highImpactCacheReady, "_high_impact is built")
            XCTAssertEqual(writable.tokenCacheState["highImpact"]?.count, 2, "_high_impact holds the two HIGH variants")
            XCTAssertEqual(writable.tokenCacheState["highImpactBiological"]?.count, 2, "_tok_bio_hi holds them too")
        }

        // The chip reads the tables the next time the track opens.
        let drawer = makeDrawer(databaseURL: dbURL)
        XCTAssertEqual(drawer.smartTokenCounts[SmartToken.highImpact.rawValue], 2, "the High Impact chip counts the two variants")
    }

    /// Guard. A file that spells the key as the cache always did still builds the table and counts.
    func testAFileWhoseImpactKeyIsInTheKnownSpellingStillBuildsTheTable() throws {
        let dbURL = try importDatabase(Self.vcf.replacingOccurrences(of: "Impact", with: "IMPACT"), name: "upper-case-impact")
        let writable = try VariantDatabase(url: dbURL, readWrite: true)
        writable.warmSmartTokenCaches(availableInfoKeys: Set(writable.infoKeys().map(\.key)))
        XCTAssertTrue(writable.highImpactCacheReady, "_high_impact is built")
        XCTAssertEqual(writable.tokenCacheState["highImpact"]?.count, 2, "_high_impact holds the two HIGH variants")
    }

    // MARK: - Helpers

    private func importDatabase(_ vcf: String, name: String) throws -> URL {
        let vcfURL = directory.appendingPathComponent("\(name).vcf")
        try vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        let dbURL = directory.appendingPathComponent("\(name).db")
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL)
        return dbURL
    }

    /// A drawer over a bundle in `directory` whose one variant track is the database given.
    private func makeDrawer(databaseURL: URL) -> AnnotationTableDrawerView {
        let track = VariantTrackInfo(
            id: "track", name: "track", path: "track.bcf", indexPath: "track.bcf.csi",
            databasePath: databaseURL.lastPathComponent
        )
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "One track",
            identifier: "test.w8-3.impact-key-case",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(path: "seq.fa.gz", indexPath: "seq.fa.gz.fai", totalLength: 1_000, chromosomes: []),
            variants: [track]
        )
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: ReferenceBundle(url: directory, manifest: manifest), chromosomes: [])
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        drawer.setSearchIndex(index)
        return drawer
    }
}
