import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

final class CoverageRegionsTests: XCTestCase {
    private let depths = [0, 0, 2, 3, 4, 9, 10, 0]

    func testStrictCutoffsAndZeroSplittingAreIndependentOfChunkSize() throws {
        let criteria = try CoverageCriteria(low: 3, high: 9, separateZero: true)
        for chunkSize in 1...8 {
            var scan = CoverageScan(criteria: criteria)
            for start in stride(from: 0, to: depths.count, by: chunkSize) {
                try scan.consume("one", start: start, depths: depths[start..<min(start + chunkSize, depths.count)])
            }
            scan.endSpan()
            XCTAssertEqual(scan.bases, 8)
            XCTAssertEqual(scan.atLeast(3), 4)
            XCTAssertEqual(scan.intervals.map(\.kind), [.zero, .low, .high, .zero])
            XCTAssertEqual(scan.intervals.map(\.display), ["one:1-2", "one:3-3", "one:7-7", "one:8-8"])
            XCTAssertEqual(scan.intervals.map(\.length), [2, 1, 1, 1])
            XCTAssertEqual(scan.intervals[2].bed, "one\t6\t7\thigh")
            try scan.consume("two", start: 0, depths: [0, 0, 0])
            scan.endSpan()
            XCTAssertEqual(scan.intervals.last?.display, "two:1-3")
            XCTAssertEqual(scan.bases, 11)
            XCTAssertEqual(scan.atLeast(3), 4)
        }
    }

    func testFilteringFollowsSplittingAndSummariesUseTrueDepths() throws {
        var scan = CoverageScan(criteria: try CoverageCriteria(
            low: 3, high: 9, separateZero: true, lowLength: 2, highLength: 2, zeroLength: 2
        ))
        try scan.consume("one", start: 0, depths: depths)
        scan.endSpan()
        XCTAssertEqual(scan.intervals.map(\.display), ["one:1-2"])
        XCTAssertEqual(scan.atLeast(3), 4)
        var merged = CoverageScan(criteria: try CoverageCriteria(low: 3, high: 9))
        try merged.consume("one", start: 10, depths: depths)
        merged.endSpan()
        let first = try XCTUnwrap(merged.intervals.first)
        XCTAssertEqual(first.display, "one:11-13")
        XCTAssertEqual(first.minimum, 0)
        XCTAssertEqual(first.median, 0)
        XCTAssertEqual(first.maximum, 2)
        XCTAssertEqual(first.mean, 2.0 / 3.0, accuracy: 1e-10)
        try merged.consume("one", start: 18, depths: [1, 2, 500_000, 600_000])
        merged.endSpan()
        XCTAssertEqual(merged.intervals.suffix(2).map(\.median), [1.5, 550_000])
        XCTAssertEqual(merged.intervals.last?.maximum, 600_000)
    }

    func testRegistrationCreatesDistinctRelativeTracksWithExactBED() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var scan = CoverageScan(criteria: try CoverageCriteria(low: 3, high: 9, separateZero: true))
        try scan.consume("one", start: 0, depths: depths)
        scan.endSpan()
        let tracks = try CoverageTrackWriter.stage(
            intervals: scan.intervals, criteria: scan.criteria, source: "reads", name: "Example",
            id: UUID(), in: folder
        )
        XCTAssertEqual(Set(tracks.map(\.id)).count, 3)
        XCTAssertEqual(tracks.map(\.featureCount), [1, 1, 2])
        let zero = try XCTUnwrap(tracks.last)
        XCTAssertTrue(zero.path.hasPrefix("annotations/coverage-"))
        let bed = folder.appendingPathComponent((zero.path as NSString).lastPathComponent)
        let lines = try String(contentsOf: bed, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.map { $0.split(separator: "\t").prefix(4).joined(separator: "\t") },
                       ["one\t0\t2\tzero", "one\t7\t8\tzero"])
        XCTAssertTrue(lines.allSatisfy { $0.contains("\tcoverage_region\tminimum=0;") })
        let db = try XCTUnwrap(zero.databasePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent((db as NSString).lastPathComponent).path))
    }

    func testPreviewUsesAllSelectedBasesAndTheSameIntervalsAsSave() throws {
        let criteria = try CoverageCriteria(low: 3, high: 9, separateZero: true)
        var scan = CoverageScan(criteria: criteria)
        try scan.consume("one", start: 0, depths: depths)
        scan.endSpan()
        let report = CoverageRegionWorkflow.Report(
            version: 1, track: "reads", alignmentSHA256: "example", criteria: criteria,
            rules: CoverageRegionWorkflow.rules, spans: [.init(name: "one", range: 0..<8)],
            bases: scan.bases, histogram: scan.histogram, intervals: scan.intervals
        )
        XCTAssertTrue(report.preview.contains("4 intervals across 8 bases"))
        XCTAssertTrue(report.preview.contains("4/8 bases"))
        XCTAssertTrue(report.preview.contains("low · one:3-3 · 1 bp"))
        XCTAssertTrue(report.breadth.contains("3\t4\t8\t50.0"))
        XCTAssertTrue(report.table.contains("one\t7\t7\t1\thigh"))
    }

    func testTableNavigationConvertsInclusiveCoordinatesAndUsesVisibleSourceIDs() throws {
        let table = try ReportTable(headers: ["Reference", "Start", "End"], rows: [
            ["r", "1", "2"], ["r", "7", "7"], ["other", "1", "2"], ["r", "8", "3"]
        ])
        XCTAssertEqual(table.coveragePosition(row: 0), .init(contig: "r", start: 0, end: 2))
        XCTAssertEqual(table.coveragePosition(row: 1), .init(contig: "r", start: 6, end: 7))
        XCTAssertNil(table.coveragePosition(row: 3))
        XCTAssertNil(table.coveragePosition(row: -1))
        let position = AlignmentCoordinateSelection(contig: "r", start: 1, end: 2)
        XCTAssertEqual(table.overlappingRow(position, visible: [2, 1, 0]), 0)
        XCTAssertNil(table.overlappingRow(position, visible: [2, 1]))
        XCTAssertNil(table.overlappingRow(.init(contig: "r", start: 2, end: 6), visible: [0, 1, 2]))
    }

    func testCoverageSettingsPreserveRequestedScopeAndValidateWhenReused() throws {
        let criteria = try CoverageCriteria(low: 3, high: 9, separateZero: true, lowLength: 6, highLength: 4, zeroLength: 2)
        let all = try SavedCoverageReport.Settings(criteria: criteria, reference: nil, start: nil, end: nil)
        XCTAssertEqual(all.scope, "All references")
        let whole = try SavedCoverageReport.Settings(criteria: criteria, reference: "one", start: nil, end: nil)
        XCTAssertEqual(whole.scope, "Entire reference one")
        let one = try SavedCoverageReport.Settings(criteria: criteria, reference: "one", start: 1, end: 1)
        XCTAssertEqual(one.scope, "one:1-1")
        for scope in [all, whole, one] {
            let report = SavedCoverageReport(name: "Saved", source: "reads", digest: "sha", settings: scope)
            let decoded = try JSONDecoder().decode(SavedCoverageReport.self, from: JSONEncoder().encode(report))
            XCTAssertEqual(decoded.settings, scope)
        }
        let legacy = Data(#"{"name":"Legacy","source":"reads","digest":"sha"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(SavedCoverageReport.self, from: legacy).settings)
        let bad = String(decoding: try JSONEncoder().encode(one), as: UTF8.self)
            .replacingOccurrences(of: #""lowLength":6"#, with: #""lowLength":0"#)
        XCTAssertThrowsError(try JSONDecoder().decode(SavedCoverageReport.Settings.self, from: Data(bad.utf8)))
        XCTAssertThrowsError(try SavedCoverageReport.Settings(criteria: criteria, reference: nil, start: 1, end: 2))
        XCTAssertThrowsError(try SavedCoverageReport.Settings(criteria: criteria, reference: "one", start: 5, end: 3))
        XCTAssertThrowsError(try SavedCoverageReport.Settings(criteria: criteria, reference: "one", start: nil, end: 1))
    }

    func testSavedReportSurvivesMoveAndDetectsChangedSource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("before")
        let moved = root.appendingPathComponent("after")
        let generation = "coverage-" + UUID().uuidString
        let folder = old.appendingPathComponent("annotations/\(generation)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = old.appendingPathComponent("example.bam")
        try Data("original".utf8).write(to: file)
        let record = SavedCoverageReport(name: "Example", source: "reads", digest: try ProvenanceFileHasher.sha256(of: file))
        try JSONEncoder().encode(record).write(to: folder.appendingPathComponent("summary.json"))
        try FileManager.default.moveItem(at: old, to: moved)
        let summary = moved.appendingPathComponent("annotations/\(generation)/summary.json")
        let expected = try ProvenanceFileHasher.sha256(of: summary)
        let saved = try SavedCoverageReport.open(generation: generation, in: moved, expectedDigest: expected)
        let changed = SavedCoverageReport(name: "Different", source: "reads", digest: record.digest)
        try JSONEncoder().encode(changed).write(to: summary)
        XCTAssertThrowsError(try SavedCoverageReport.open(generation: generation, in: moved, expectedDigest: expected))
        let current = moved.appendingPathComponent("example.bam")
        XCTAssertTrue(try saved.matches(track: "reads", alignment: current))
        XCTAssertFalse(try saved.matches(track: "other", alignment: current))
        try Data("replaced".utf8).write(to: current)
        XCTAssertFalse(try saved.matches(track: "reads", alignment: current))
        XCTAssertThrowsError(try SavedCoverageReport.open(generation: "../outside", in: moved))
    }

    func testBadCriteriaGapsAndTruncatedOrMalformedDepthFail() throws {
        XCTAssertThrowsError(try CoverageCriteria(low: 10, high: 9))
        XCTAssertThrowsError(try CoverageCriteria(low: nil, high: nil))
        XCTAssertThrowsError(try CoverageCriteria(low: 1, high: nil, lowLength: 0))
        var scan = CoverageScan(criteria: try CoverageCriteria(low: 4, high: nil))
        try scan.consume("a", start: 0, depths: [0, 0])
        XCTAssertThrowsError(try scan.consume("a", start: 3, depths: [1]))
        XCTAssertThrowsError(try scan.consume("a", start: 2, depths: [-1]))
        for data in ["", "a\t1\t2\n", "a\t1\t0\nb\t2\t1", "a\t1\t0\na\t2\t?", "a\t1\t0\na\t3\t2"] {
            XCTAssertThrowsError(try CoverageScan.parse(data, reference: "a", range: 0..<2))
        }
        XCTAssertEqual(try CoverageScan.parse("a\t1\t0\na\t2\t1\n", reference: "a", range: 0..<2), [0, 1])
    }
}
