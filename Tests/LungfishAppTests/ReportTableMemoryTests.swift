import Foundation
import XCTest
import LungfishKit
import LungfishWorkflow

final class ReportTableMemoryTests: XCTestCase {
    func testMovedProjectKeepsLayoutButNeverSharesQueriesBetweenSamples() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let project = scratch.appendingPathComponent("First.lungfish")
        let moved = scratch.appendingPathComponent("Moved.lungfish")
        let storage = scratch.appendingPathComponent("Memory")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let original = Data("A\tB\n2\ta\n10\tb\n".utf8)
        for file in ["one.tsv", "two.tsv"] { try original.write(to: project.appendingPathComponent(file)) }
        let table = try ReportTable(headers: ["A", "B"], rows: [])
        var preset = ReportPreset.original.duplicate(named: "Selected columns")
        preset.columns = Array(try preset.resolved(for: table).reversed())
        let order = [ReportTable.Sort(column: "A", ascending: true)]
        let store = ViewMemoryStore(root: storage)
        let memory = ReportTableMemory(url: project.appendingPathComponent("one.tsv"), store: store)
        XCTAssertTrue(memory.canPrefer)
        memory.prefer(preset)
        let filters = ReportTable.Filters(rules: [.init(column: "A", comparison: .atMost, value: "2")])
        memory.save(layout: .original, query: "a", order: order, digest: "source-1", filters: filters)
        store.flushSynchronously()
        try FileManager.default.moveItem(at: project, to: moved)
        let reopened = ViewMemoryStore(root: storage)
        let first = ReportTableMemory(url: moved.appendingPathComponent("one.tsv"), store: reopened)
        let saved = first.restore(table: table, digest: "source-1")
        XCTAssertEqual(saved.layout, .original)
        XCTAssertEqual(saved.query, "a")
        XCTAssertEqual(saved.order, order)
        XCTAssertEqual(saved.filters, filters)
        let changed = first.restore(table: table, digest: "source-2")
        XCTAssertEqual(changed.query, "")
        XCTAssertTrue(changed.order.isEmpty)
        XCTAssertTrue(changed.filters.rules.isEmpty)
        XCTAssertNotNil(changed.notice)
        let next = ReportTableMemory(url: moved.appendingPathComponent("two.tsv"), store: reopened)
        let second = next.restore(table: table, digest: "source-2")
        XCTAssertEqual(second.layout, preset)
        XCTAssertEqual(second.query, "")
        XCTAssertTrue(second.order.isEmpty)
        XCTAssertTrue(second.filters.rules.isEmpty)
        let incompatible = next.restore(table: try ReportTable(headers: ["A"], rows: []), digest: "other")
        XCTAssertEqual(incompatible.layout, .original)
        XCTAssertNotNil(incompatible.notice)
        first.reset()
        XCTAssertEqual(first.restore(table: table, digest: "source-1").layout, preset)
        next.prefer(.original)
        XCTAssertEqual(first.restore(table: table, digest: "source-1").layout, .original)
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent("one.tsv")), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: moved.path).sorted(), ["one.tsv", "two.tsv"])
    }
}
