// AlignmentTrackStatsReadGroupFilterTests.swift - The read groups a mapping row filters by, from the stats database
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO

/// RG-FILTER-UNTAGGED-RECORDS (W7-7 ruling, "BIO no-SM" section 3). The rows, the view and
/// extraction now leave out records with no RG tag whenever they filter by read group, as
/// consensus does. A track whose read groups carry no SM gets one row, "All alignments", so
/// that row must filter by nothing and keep every record, untagged ones too.
final class AlignmentTrackStatsReadGroupFilterTests: XCTestCase {
    func testATrackWhoseReadGroupsCarryNoSampleFiltersByNoReadGroup() async throws {
        let stats = try await snapshot(readGroups: [("a", nil), ("b", nil)])
        XCTAssertEqual(stats.sampleReadGroups.count, 1)
        XCTAssertNil(stats.sampleReadGroups.first?.sampleID)
        XCTAssertEqual(stats.sampleReadGroups.first?.readGroupIDs, [], "the All alignments row filtered by every header read group")
    }

    func testSamplesKeepTheirReadGroupsAndUnmatchedGroupsKeepTheirs() async throws {
        let stats = try await snapshot(readGroups: [("a", "A"), ("b", "B"), ("c", nil)])
        XCTAssertEqual(stats.sampleReadGroups.map { $0.sampleID }, ["A", "B", nil])
        XCTAssertEqual(stats.sampleReadGroups.map { $0.readGroupIDs }, [["a"], ["b"], ["c"]])
    }

    func testATrackWithNoReadGroupsFiltersByNone() async throws {
        let stats = try await snapshot(readGroups: [])
        XCTAssertEqual(stats.sampleReadGroups.count, 1)
        XCTAssertNil(stats.sampleReadGroups.first?.sampleID)
        XCTAssertEqual(stats.sampleReadGroups.first?.readGroupIDs, [])
    }

    private func snapshot(readGroups: [(id: String, sample: String?)]) async throws -> AlignmentTrackStatsSnapshot {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("track-stats-rg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let databaseURL = folder.appendingPathComponent("track.stats.db")
        do {
            let database = try AlignmentMetadataDatabase.create(at: databaseURL)
            for group in readGroups { database.addReadGroup(id: group.id, sample: group.sample) }
        }
        let track = AlignmentTrackInfo(
            id: "track", name: "Track", sourcePath: "alignments/track.sorted.bam",
            indexPath: "alignments/track.sorted.bam.bai", metadataDBPath: "alignments/track.stats.db"
        )
        return await AlignmentTrackStatsSnapshot.read(track: track, databaseURL: databaseURL)
    }
}
