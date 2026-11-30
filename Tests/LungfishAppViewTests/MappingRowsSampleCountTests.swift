// MappingRowsSampleCountTests.swift - A mapping result's sample rows count each read once (MAPPING-ROWS-SMLESS-SAMPLE-DOUBLE-COUNT)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
import LungfishTestSupport

/// Read group lines with no SM, in a result that declares one sample. The resolver gives that sample no groups, so its
/// row filters by none and holds the whole BAM, and it lists every group as unmatched, so a second row held the tagged
/// records again. The rows then summed to more than the BAM's records. The declared sample is the result's one sample,
/// so its row holds the whole BAM and the unmatched groups stay inside it.
@MainActor
final class MappingRowsSampleCountTests: XCTestCase {
    nonisolated(unsafe) private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapping_rows_sample_count_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
        super.tearDown()
    }

    /// The BAM holds 5 records on the one contig, 2 in read group a, 2 in b and 1 with no RG tag. No group list counts
    /// the whole BAM, and a list keeps only the records of its groups, as `samtools view -R list -n` does.
    private static func countedBySamtools(_ groups: Set<String>) -> Int {
        guard !groups.isEmpty else { return 5 }
        return groups.reduce(0) { $0 + (["a": 2, "b": 2][$1] ?? 0) }
    }

    func testRowsSumToTheRecordsWhenGroupsNameNoSampleAndTheResultDeclaresOne() async throws {
        let viewport = try openFixture(readGroups: [("a", nil), ("b", nil)], declaredSample: "S1") { _, _, groups in
            [Self.row(mappedReads: Self.countedBySamtools(groups))]
        }
        await viewport.mappingRowsRefreshTask?.value

        viewport.applyEmbeddedReadDisplaySettings([NotificationUserInfoKey.visibleAlignmentTrackID: ""])
        await viewport.mappingRowsRefreshTask?.value

        let rows = viewport.testContigTableView.displayedRows
        let shown = rows.map { "\($0.sampleID ?? "no sample") \($0.mappedReads)" }.joined(separator: ", ")
        XCTAssertEqual(rows.map(\.mappedReads).reduce(0, +), 5, "the BAM holds 5 records, and the rows show \(shown)")
        XCTAssertEqual(rows.map(\.sampleID), ["S1"], "the declared sample's row is the only one")
        let table = viewport.testContigTableView
        XCTAssertEqual(table.tableView.selectedRow, 0, "one read predicate, so the open selects its first row as a click does")
        XCTAssertEqual(table.displayedRows.first?.readGroupIDs, [], "the row filters by no group, so the viewer shows the whole BAM it counts")
    }

    /// The other direction. A group that names the sample and a group that names none are different sets of records, so
    /// the unmatched group keeps its own row beside the sample's.
    func testAnUnmatchedGroupBesideANamedGroupKeepsItsOwnRow() async throws {
        let stats = try await snapshot(readGroups: [("a", "S1"), ("c", nil)], declaredSample: "S1")
        XCTAssertEqual(stats.sampleReadGroups.map { $0.sampleID }, ["S1", nil])
        XCTAssertEqual(stats.sampleReadGroups.map { $0.readGroupIDs }, [["a"], ["c"]])
    }

    // MARK: - Fixture

    private static func row(mappedReads: Int) -> MappingContigSummary {
        MappingContigSummary(
            contigName: "fixture1", contigLength: 1000, mappedReads: mappedReads, mappedReadPercent: 100,
            meanDepth: 1, coverageBreadth: 0.5, medianMAPQ: 60, meanIdentity: 0.99
        )
    }

    private static var fixtureFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/mapping/supplementary-one-contig", isDirectory: true)
    }

    private func track(declaredSample: String) -> AlignmentTrackInfo {
        AlignmentTrackInfo(
            id: "fixture-track",
            name: "Original",
            sourcePath: "alignments/fixture-track.sorted.bam",
            indexPath: "alignments/fixture-track.sorted.bam.bai",
            metadataDBPath: "alignments/fixture-track.stats.db",
            mappedReadCount: 12,
            unmappedReadCount: 1,
            sampleNames: [declaredSample]
        )
    }

    /// The supplementary-one-contig fixture copied under the temporary folder, with read groups added to its stats
    /// database, a source path that is not the result's own BAM (so every row comes from the builder), and a viewer
    /// bundle manifest whose one track declares `declaredSample`.
    private func openFixture(
        readGroups: [(id: String, sample: String?)],
        declaredSample: String,
        builder: @escaping (URL, Int, Set<String>) async throws -> [MappingContigSummary]
    ) throws -> MappingResultViewController {
        let directory = tempDir.appendingPathComponent("supplementary-one-contig", isDirectory: true)
        try FileManager.default.copyItem(at: Self.fixtureFolder, to: directory)
        let bundleURL = directory.appendingPathComponent("fixture.lungfishref", isDirectory: true)
        let genomeURL = bundleURL.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genomeURL, withIntermediateDirectories: true)
        for name in ["sequence.fa.gz", "sequence.fa.gz.fai", "sequence.fa.gz.gzi"] {
            try Data().write(to: genomeURL.appendingPathComponent(name))
        }
        try BundleManifest(
            formatVersion: "1.0",
            name: "Fixture",
            identifier: "org.test.sample-count",
            source: SourceInfo(organism: "Test organism", assembly: "fixture"),
            genome: GenomeInfo(
                path: "genome/sequence.fa.gz",
                indexPath: "genome/sequence.fa.gz.fai",
                gzipIndexPath: "genome/sequence.fa.gz.gzi",
                totalLength: 1000,
                chromosomes: [ChromosomeInfo(name: "fixture1", length: 1000, offset: 0, lineBases: 80, lineWidth: 81)]
            ),
            alignments: [track(declaredSample: declaredSample)]
        ).save(to: bundleURL)
        // The fixture's own database names a read group with an SM tag, so a fresh one holds only the groups under test.
        let databaseURL = bundleURL.appendingPathComponent("alignments/fixture-track.stats.db")
        try FileManager.default.removeItem(at: databaseURL)
        let database = try AlignmentMetadataDatabase.create(at: databaseURL)
        database.setFileInfo("original_source_path", value: "/elsewhere/reads/other.sorted.bam")
        for group in readGroups { database.addReadGroup(id: group.id, sample: group.sample) }
        let result = try MappingResult.load(from: directory)
        let viewport = MappingResultViewController()
        _ = viewport.view
        viewport.setAlignmentTrackSummaryBuilderForTesting(builder)
        viewport.configureForTesting(result: result, resultDirectoryURL: directory)
        return viewport
    }

    private func snapshot(
        readGroups: [(id: String, sample: String?)], declaredSample: String
    ) async throws -> AlignmentTrackStatsSnapshot {
        let databaseURL = tempDir.appendingPathComponent("track.stats.db")
        do {
            let database = try AlignmentMetadataDatabase.create(at: databaseURL)
            for group in readGroups { database.addReadGroup(id: group.id, sample: group.sample) }
        }
        return await AlignmentTrackStatsSnapshot.read(track: track(declaredSample: declaredSample), databaseURL: databaseURL)
    }
}
