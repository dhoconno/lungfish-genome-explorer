// SPDX-License-Identifier: MIT
import Foundation
import AppKit
import LungfishIO
import LungfishWorkflow
@testable import LungfishPangenomeUI
import LungfishTestSupport
import XCTest

final class PanDocumentExportTests: XCTestCase {
    func testFilteredMatrixUsesActiveColumnsAndRestoresPins() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let input = root.appendingPathComponent("source.Rtab")
        try Data("Gene\tC\tB\tA\none\t1\t0\tNA\ntwo\t0\t0\t1\nthree\t1\t1\t1\n".utf8).write(to: input)
        let doc = try PanDocument.read(input)
        var state = doc.session
        state.pinned = [0,2]
        state.pinnedOnly = true
        state.coreOnly = true
        state.sort = 1
        let project = root.appendingPathComponent("families.lungfishpan")
        try doc.save(PanExport.project.bytes(doc, state), to: project)
        try FileManager.default.removeItem(at: input)
        let reopened = try PanDocument.read(project)
        guard case .matrix(let matrix) = reopened.content else { return XCTFail() }
        let result = try FamilyQuery(reopened.session).filter(matrix)
        XCTAssertEqual(result.columns, [2,0])
        XCTAssertEqual(result.core, 2)
        XCTAssertEqual(result.rows.map(\.callable), [1,2])
        let exported = try PanExport.matrix.bytes(reopened, reopened.session)
        XCTAssertEqual(String(decoding: exported, as: UTF8.self), "Gene\tA\tC\none\tNA\t1\nthree\t1\t1\n")
        state.sample = "C"
        state.family = "one"
        let narrowed = try FamilyQuery(state).filter(matrix)
        XCTAssertEqual(narrowed.rows.map(\.id), [0])
        XCTAssertEqual(narrowed.columns, [0])
    }

    func testExportEscapesGraphLabelsAndPreservesOriginal() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let input = root.appendingPathComponent("typed.gfa")
        let raw = Data("S\ta&x\tAC\nS\tb\tTG\nL\ta&x\t+\tb\t+\t0M\nP\tassembly\ta&x+,b+\t*\n".utf8)
        try raw.write(to: input)
        let doc = try PanDocument.read(input)
        var session = doc.session
        session.selection?.branch = GFAStep(id: "b", reverse: false)
        let svg = try PanExport.graph.bytes(doc, session)
        XCTAssertTrue(XMLParser(data: svg).parse())
        XCTAssertTrue(String(decoding: svg, as: UTF8.self).contains("a&amp;x+"))
        XCTAssertEqual(try PanExport.original.bytes(doc, session), raw)
        XCTAssertEqual(try PanExport.path.bytes(doc, session), Data(">assembly strand=+\nACTG\n".utf8))
        XCTAssertEqual(try PanExport.matching.bytes(doc, session), try PanExport.path.bytes(doc, session))
        XCTAssertEqual(try PanExport.segment.bytes(doc, session), Data(">a&x+\nAC\n".utf8))
        XCTAssertTrue(String(decoding: try PanExport.visits.bytes(doc, session), as: UTF8.self)
            .hasSuffix("\ta&x+\tb+\t1\t0\n"))
    }
}

extension PanDocumentExportTests {
    func testUpdatedProjectRejectsStaleWindowAndRawOverwrite() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let input = root.appendingPathComponent("start.gfa.gz")
        try Data("S\ta\tAC\n".utf8).write(to: input)
        let doc = try PanDocument.read(input)
        XCTAssertEqual(PanExport.project.filename(doc), "start.lungfishpan")
        XCTAssertThrowsError(try doc.saveProject(doc.session, to: input))
        let output = root.appendingPathComponent("start.lungfishpan")
        let saved = try doc.saveProject(doc.session, to: output)
        let stale = try PanDocument.read(output)
        var state = saved.session
        state.bookmarks = [try XCTUnwrap(state.selection)]
        _ = try saved.saveProject(state, to: output)
        XCTAssertThrowsError(try stale.saveProject(stale.session, to: output))
        let result = try PanDocument.read(output)
        XCTAssertEqual(result.session, state)
        XCTAssertEqual(result.digest, doc.digest)
    }

    func testPalindromicLinkAndExportMetadata() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let input = root.appendingPathComponent("loop.gfa")
        try Data("S\ta\tACGT\nL\ta\t+\ta\t-\t0M\n".utf8).write(to: input)
        let doc = try PanDocument.read(input)
        let output = root.appendingPathComponent("out.svg")
        try PanExport.graph.write(doc, doc.session, to: output)
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8).components(separatedBy: "<path ").count, 2)
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: output)
        XCTAssertTrue(sidecar.lastPathComponent.hasSuffix(".lungfish-provenance.json"))
        let json = try Data(contentsOf: sidecar)
        _ = try ProvenanceEnvelopeReader.decodeCanonical(json)
        XCTAssertTrue(String(decoding: json, as: UTF8.self).contains(doc.digest))
        try PanExport.graph.write(doc, doc.session, to: output)
        XCTAssertThrowsError(try PanExport.graph.write(doc, doc.session, to: input))
    }
}

extension PanDocumentExportTests {
    func testModifiedOrRemovedRawSourceDoesNotMisattributeExport() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let source = root.appendingPathComponent("in.gfa")
        let output = root.appendingPathComponent("result.fa")
        try Data("S\ta\tAA\n".utf8).write(to: source)
        let doc = try PanDocument.read(source)
        try Data("S\ta\tTT\n".utf8).write(to: source)
        XCTAssertThrowsError(try PanExport.segment.write(doc, doc.session, to: output))
        try FileManager.default.removeItem(at: source)
        XCTAssertThrowsError(try PanExport.segment.write(doc, doc.session, to: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let saved = try doc.saveProject(doc.session, to: root.appendingPathComponent("preserved.lungfishpan"))
        try PanExport.segment.write(saved, saved.session, to: output)
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), ">a+\nAA\n")
    }
}
