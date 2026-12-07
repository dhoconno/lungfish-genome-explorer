// BundleManifestTopologyTests.swift - the one reader of a record's topology, `BundleManifest.isCircularRecord`
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import SQLite3
@testable import LungfishCore

/// GENEIOUS-MULTI-RECORD-TOPOLOGY-UNREAD (S1, BIO; review C-GENEIOUS-2 ruling Q4 (d)). `isCircularRecord` reads, in this
/// order, the Record group's Topology of a bundle of one record, the GenBank record store's `record.LOCUS.TOPOLOGY`, and
/// the item of the `Sequence topology` group whose label is the record's name, and a record none of them names is linear.
/// A Geneious bundle of several sequences has the group only, so it read every record as linear before the group was read.
final class BundleManifestTopologyTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("manifest-topology-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - The Record group of a bundle of one record comes first and is not widened

    func testTheRecordGroupOfABundleOfOneRecordIsReadAheadOfTheSequenceTopologyGroup() {
        let one = manifest(chromosomes: ["only"], metadata: [
            MetadataGroup(name: "Record", items: [MetadataItem(label: "Topology", value: "circular")]),
            topologyGroup(["only": "linear"]),
        ])
        XCTAssertTrue(one.isCircularRecord(named: "only", inBundleAt: bundleURL))
    }

    func testTheRecordGroupOfABundleOfSeveralRecordsIsNotRead() {
        let two = manifest(chromosomes: ["a", "b"], metadata: [
            MetadataGroup(name: "Record", items: [MetadataItem(label: "Topology", value: "circular")]),
        ])
        XCTAssertFalse(two.isCircularRecord(named: "a", inBundleAt: bundleURL), "It would set every record's topology.")
        XCTAssertFalse(two.isCircularRecord(named: "b", inBundleAt: bundleURL))
    }

    // MARK: - The record store comes next and wins over a stray group

    func testTheRecordStoreWinsOverAStrayTopologyGroupAndALackedRecordFallsThroughToTheGroup() throws {
        let store = try writeRecordStore(["topo": "circular", "line": "linear"])
        let both = manifest(
            chromosomes: ["topo", "line", "orphan"],
            metadata: [topologyGroup(["topo": "linear", "line": "circular", "orphan": "circular"])],
            store: store
        )
        XCTAssertTrue(both.isCircularRecord(named: "topo", inBundleAt: bundleURL), "the store says circular, the group linear")
        XCTAssertFalse(both.isCircularRecord(named: "line", inBundleAt: bundleURL), "the store says linear, the group circular")
        XCTAssertTrue(
            both.isCircularRecord(named: "orphan", inBundleAt: bundleURL),
            "A record the store has no row for is read from the group, as the group is the next place."
        )
    }

    // MARK: - The Sequence topology group comes last, one item to a record, and a record with no item is linear

    func testAGroupAndNoStoreGivesEachRecordItsOwnItemAndAnUnnamedRecordIsLinear() {
        let several = manifest(
            chromosomes: ["pCirc", "pLin", "pNone", "pSpaced"],
            metadata: [topologyGroup(["pCirc": "circular", "pLin": "linear", "pSpaced": " Circular "])]
        )
        XCTAssertTrue(several.isCircularRecord(named: "pCirc", inBundleAt: bundleURL))
        XCTAssertFalse(several.isCircularRecord(named: "pLin", inBundleAt: bundleURL))
        XCTAssertFalse(several.isCircularRecord(named: "pNone", inBundleAt: bundleURL), "no item, so linear")
        XCTAssertFalse(several.isCircularRecord(named: "absent", inBundleAt: bundleURL), "a name the bundle lacks")
        XCTAssertTrue(several.isCircularRecord(named: "pSpaced", inBundleAt: bundleURL), "the value is read as the Record group's is")
    }

    func testTheLabelIsMatchedExactlyWithNoCaseFoldingOrTrimming() {
        let several = manifest(chromosomes: ["pCirc", "pLin"], metadata: [topologyGroup(["pCirc": "circular"])])
        XCTAssertTrue(several.isCircularRecord(named: "pCirc", inBundleAt: bundleURL))
        XCTAssertFalse(several.isCircularRecord(named: "pcirc", inBundleAt: bundleURL))
        XCTAssertFalse(several.isCircularRecord(named: "pCirc ", inBundleAt: bundleURL))
        XCTAssertFalse(several.isCircularRecord(named: "pCir", inBundleAt: bundleURL))
        XCTAssertFalse(
            manifest(chromosomes: ["pCirc", "pLin"], metadata: nil).isCircularRecord(named: "pCirc", inBundleAt: bundleURL),
            "a bundle with no metadata at all is linear"
        )
    }

    /// The import that writes the group and the reader share one name. A test that names the constant cannot build at the
    /// base, which has none, so this pin joins the reader's fix.
    func testTheGroupNameIsTheOneConstantTheGeneiousImportWritesAndTheReaderReads() {
        XCTAssertEqual(BundleManifest.sequenceTopologyGroupName, "Sequence topology")
    }

    // MARK: - Fixtures

    private var bundleURL: URL { root.appendingPathComponent("Topology.lungfishref", isDirectory: true) }

    private func topologyGroup(_ topologies: [String: String]) -> MetadataGroup {
        MetadataGroup(
            name: "Sequence topology",
            items: topologies.sorted { $0.key < $1.key }.map { MetadataItem(label: $0.key, value: $0.value) }
        )
    }

    private func manifest(chromosomes names: [String], metadata: [MetadataGroup]?, store: String? = nil) -> BundleManifest {
        BundleManifest(
            name: "Topology",
            identifier: "org.lungfish.tests.manifest-topology",
            source: SourceInfo(organism: "Test organism", assembly: "t"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(names.count * 100),
                chromosomes: names.enumerated().map { index, name in
                    ChromosomeInfo(name: name, length: 100, offset: Int64(index * 110), lineBases: 100, lineWidth: 101)
                }
            ),
            metadata: metadata,
            recordStore: store.map {
                ReferenceRecordStoreInfo(schemaVersion: 1, format: "genbank-sqlite", databasePath: $0, recordCount: 1)
            }
        )
    }

    /// A record store with the two tables the reader asks: each record's name and its `record.LOCUS.TOPOLOGY` value. The
    /// path it returns is relative to the bundle, as the manifest keeps it.
    private func writeRecordStore(_ topologies: [String: String]) throws -> String {
        let relative = "metadata/genbank_records.sqlite"
        let url = bundleURL.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        var sql = "CREATE TABLE records (id INTEGER PRIMARY KEY, sequence_name TEXT); "
            + "CREATE TABLE field_values (record_id INTEGER, field_key TEXT, value_ordinal INTEGER, value TEXT); "
        for (index, entry) in topologies.sorted(by: { $0.key < $1.key }).enumerated() {
            sql += "INSERT INTO records VALUES (\(index + 1), '\(entry.key)'); "
            sql += "INSERT INTO field_values VALUES (\(index + 1), 'record.LOCUS.TOPOLOGY', 0, '\(entry.value)'); "
        }
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
        return relative
    }
}
