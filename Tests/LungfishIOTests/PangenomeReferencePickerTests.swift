// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest

final class PangenomeReferencePickerTests: XCTestCase {
    private let files = FileManager.default

    private func project(in area: URL) throws -> URL {
        let project = area.appendingPathComponent("Study.lungfish", isDirectory: true)
        try files.createDirectory(at: project, withIntermediateDirectories: false)
        try Data("{}".utf8).write(to: project.appendingPathComponent("metadata.json"))
        return project
    }

    private func importGraph(into project: URL) throws -> URL {
        let graph = try XCTUnwrap(Bundle.module.url(
            forResource: "vg-fragments", withExtension: "gbz", subdirectory: "Resources/Pangenome"
        ))
        return try PangenomeBundle.importFile(graph, into: project)
    }

    func testOnlyImportedGBZsAppearInNaturalPathOrder() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(in: area)
        XCTAssertEqual(try PangenomeBundle.indexedGBZs(in: root), [])
        let graph = try importGraph(into: root)
        let imports = graph.deletingLastPathComponent()
        let matrix = area.appendingPathComponent("Other.Rtab")
        try Data("Gene\ta\tb\nshared\t1\t1\n".utf8).write(to: matrix)
        _ = try PangenomeBundle.importFile(matrix, into: root)
        func copy(to folder: URL) throws -> URL {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent(graph.lastPathComponent, isDirectory: true)
            try files.copyItem(at: graph, to: target)
            return target
        }
        let ten = try copy(to: imports.appendingPathComponent("Batch 10"))
        let two = try copy(to: imports.appendingPathComponent("Batch 2/Genomes"))
        _ = try copy(to: imports.appendingPathComponent(".staging"))
        _ = try copy(to: imports.appendingPathComponent("Nested.lungfish/Imports"))
        _ = try copy(to: root.appendingPathComponent("Analyses"))
        XCTAssertEqual(try PangenomeBundle.indexedGBZs(in: root), [two, ten, graph])
    }

    func testSkipsBrokenBundlesAndLinksWithoutHidingOtherGraphs() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(in: area)
        let graph = try importGraph(into: root)
        let imports = graph.deletingLastPathComponent()
        try files.createSymbolicLink(at: imports.appendingPathComponent("Link.lungfishpan"), withDestinationURL: graph)
        try files.createSymbolicLink(at: imports.appendingPathComponent("Loop"), withDestinationURL: imports)
        for name in ["manifest.json", "loci.json", "dataset.pan"] {
            let copy = imports.appendingPathComponent("Linked-\(name).lungfishpan", isDirectory: true)
            try files.copyItem(at: graph, to: copy)
            let member = copy.appendingPathComponent(name)
            try files.removeItem(at: member)
            XCTAssertEqual(try PangenomeBundle.indexedGBZs(in: root), [graph])
            try files.createSymbolicLink(at: member, withDestinationURL: graph.appendingPathComponent(name))
            XCTAssertEqual(try PangenomeBundle.indexedGBZs(in: root), [graph])
            try files.removeItem(at: member)
            try Data().write(to: member)
            XCTAssertEqual(try PangenomeBundle.indexedGBZs(in: root), [graph])
        }
    }

    func testDoesNotFollowImportsOutsideProject() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(in: area)
        let imports = try importGraph(into: root).deletingLastPathComponent()
        let external = area.appendingPathComponent("Other", isDirectory: true)
        try files.moveItem(at: imports, to: external)
        try files.createSymbolicLink(at: imports, withDestinationURL: external)
        XCTAssertThrowsError(try PangenomeBundle.indexedGBZs(in: root))
    }
}
