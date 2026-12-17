// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest

final class PanDocumentTests: XCTestCase {
    private let walk = """
    H\tVN:Z:1.1
    S\ta\tAC
    S\tb\tGA
    S\tc\tTT
    L\ta\t+\tb\t-\t0M
    L\tb\t-\tc\t+\t0M
    L\ta\t+\tc\t+\t0M
    W\tsampleA\t1\tchrToy\t0\t6\t>a<b>c
    W\tsampleA\t2\tchrToy\t0\t4\t>a>c
    """

    func testOfflineMovedProjectAndEvidence() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let input = root.appendingPathComponent("opaque input")
        try Data(walk.utf8).write(to: input)
        var state: PanDocument.Session
        let first = root.appendingPathComponent("initial.lungfishpan")
        do {
            let doc = try PanDocument.read(input)
            state = doc.session
            state.bookmarks = [try XCTUnwrap(state.selection)]
            state.selection = PanSelection(pathIndex: 0, stepIndex: 1, segmentID: "b", reverse: true,
                                           branch: GFAStep(id: "a", reverse: true))
            try doc.save(doc.portable(state), to: first)
            XCTAssertThrowsError(try doc.save(doc.portable(state), to: input))
            XCTAssertEqual(try Data(contentsOf: input), Data(walk.utf8))
        }
        let dest = root.appendingPathComponent("Ž portable project", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
        let moved = dest.appendingPathComponent("moved.lungfishpan")
        try FileManager.default.moveItem(at: first, to: moved)
        try FileManager.default.removeItem(at: input)
        let restored = try PanDocument.read(moved)
        XCTAssertEqual(restored.source, Data(walk.utf8))
        XCTAssertEqual(restored.session.bookmarks, state.bookmarks)
        XCTAssertEqual(restored.session.selection, state.selection)
        guard case .graph(let graph) = restored.content else { return XCTFail("Expected a graph") }
        let selected = try XCTUnwrap(restored.session.selection)
        XCTAssertEqual(try graph.segmentFASTA(selected), ">b+\nGA\n")
        XCTAssertTrue(try graph.pathFASTA(selected).hasSuffix("strand=-\nAAGAGT\n"))
        XCTAssertEqual(graph.support(selected).map(\.pathIndex), [0])
        let tsv = try graph.evidenceTSV(selected)
        XCTAssertEqual(tsv.split(separator: "\n").count, 2)
        XCTAssertTrue(tsv.hasSuffix("\tsampleA\t1\t2\t2\t-\tb+\ta-\t2\t1\n"))
        XCTAssertTrue(graph.support(.init(segmentID: "b")).isEmpty)
        XCTAssertEqual(graph.support(.init(segmentID: "b", segmentReverse: true)).count, 1)
        XCTAssertFalse(graph.accepts(.init(segmentID: "b", branch: .init(id: "c", reverse: false))))
    }

    func testDamagedSessionSourceAndOutOfRangeBookmarksFail() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let input = root.appendingPathComponent("original.gfa")
        try Data(walk.utf8).write(to: input)
        let doc = try PanDocument.read(input)
        let project = root.appendingPathComponent("test.lungfishpan")
        let valid = try doc.portable(doc.session)
        for index in [9, 44, valid.count - 1] {
            var corrupt = valid
            corrupt[index] ^= 1
            try corrupt.write(to: project)
            XCTAssertThrowsError(try PanDocument.read(project))
        }
        var state = doc.session
        state.bookmarks = [.init(pathIndex: -1, stepIndex: Int.max, segmentID: "b")]
        try doc.portable(state).write(to: project)
        XCTAssertThrowsError(try PanDocument.read(project))
    }

    func testMatrixMissingnessAndFilteredRoundTrip() throws {
        let source = "Gene\ta\tb\tc\td\r\ncore\t1\t1\t1\t1\r\nhalf\t1\t0\t0\t1\r\nrare\t1\t0\t0\t0\r\ncommon\t1\t1\t1\t0\r\n"
        let table = try GeneMatrix(data: Data(source.utf8))
        let rows = table.families.indices.map { table.summary(row: $0, columns: [0,1,2,3]) }
        XCTAssertEqual(rows.map(\.present), [4,2,1,3])
        XCTAssertEqual(rows.filter { $0.core(at: 100) }.count, 1)
        XCTAssertEqual(rows.filter { $0.core(at: 75) }.count, 2)
        let missing = try GeneMatrix(data: Data("Gene\ta\tb\tc\ndup\tNA\t.\t1\nunseen\t\tNA\t.\n".utf8))
        let summary = missing.summary(row: 0, columns: [0,1,2])
        XCTAssertEqual(summary.callable, 1)
        XCTAssertTrue(summary.core(at: 100))
        XCTAssertFalse(missing.summary(row: 1, columns: [0,1,2]).core(at: 1))
        XCTAssertEqual(try missing.export(rows: [summary], columns: [2,0]), "Gene\tc\ta\ndup\t1\tNA\n")
        for invalid in ["Gene\ta\ta\nf\t0\t1", "Gene\ta\nf\t2", "Gene\ta\nf\t1\nf\t0", "Gene\ta\nf\t1\t0"] {
            XCTAssertThrowsError(try GeneMatrix(data: Data(invalid.utf8)))
        }
    }

    func testCancelledSaveCannotPublish() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let input = root.appendingPathComponent("input.gfa")
        try Data(walk.utf8).write(to: input)
        let doc = try PanDocument.read(input)
        let destination = root.appendingPathComponent("cancelled.lungfishpan")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try doc.save(doc.portable(doc.session), to: destination)
        }
        do { try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try Data(contentsOf: input), Data(walk.utf8))
    }
}
