// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest

final class PangenomeBundleTests: XCTestCase {
    private let graph = Data("S\ta\tAC\nS\tb\tGA\nL\ta\t+\tb\t-\t0M\nP\tone\ta+,b-\t*\n".utf8)
    private let matrix = Data("Gene\ta\tb\nshared\t1\t1\nrare\t0\t1\n".utf8)
    private let files = FileManager.default

    private func project(at directory: URL, name: String = "Lab Δ.lungfish") throws -> URL {
        let root = directory.appendingPathComponent(name, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        try Data(#"{"name":"Example"}"#.utf8).write(to: root.appendingPathComponent("metadata.json"))
        return root
    }

    func testGraphBundleCanMoveWithoutOriginalAndCopyWithoutAliasing() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let first = try project(at: area)
        let second = try project(at: area, name: "Copy.lungfish")
        let input = area.appendingPathComponent("Graph Á.gfa")
        try graph.write(to: input)
        let bundle = try PangenomeBundle.importFile(input, into: first)
        XCTAssertEqual(bundle.lastPathComponent, "Graph Á.lungfishpan")
        XCTAssertEqual(bundle.deletingLastPathComponent().lastPathComponent, "Imports")
        XCTAssertTrue(PangenomeBundle.contains(bundle, in: first))
        XCTAssertFalse(PangenomeBundle.contains(bundle, in: second))
        XCTAssertFalse(PangenomeBundle.contains(input, in: first))
        XCTAssertEqual(try Data(contentsOf: input), graph)
        try files.removeItem(at: input)
        let moved = first.appendingPathComponent("Moved Δ.lungfishpan", isDirectory: true)
        try files.moveItem(at: bundle, to: moved)
        XCTAssertTrue(PangenomeBundle.contains(moved, in: first))
        XCTAssertFalse(PangenomeBundle.contains(bundle, in: first))
        let copied = try PangenomeBundle.importFile(moved, into: second)
        try files.removeItem(at: first)
        let doc = try PangenomeBundle.read(copied)
        XCTAssertTrue(doc.isProject)
        XCTAssertEqual(doc.location, copied.appendingPathComponent("dataset.pan"))
        XCTAssertEqual(doc.source, graph)
        XCTAssertEqual(doc.sourceName, "Graph Á.gfa")
        guard case .graph(let content) = doc.content else { return XCTFail("Expected a graph") }
        XCTAssertEqual(try content.sequence(for: XCTUnwrap(content.paths.first)), "ACTC")
        let header = try Data(contentsOf: copied.appendingPathComponent("manifest.json"))
        XCTAssertTrue(String(decoding: header, as: UTF8.self).contains(doc.digest))
        XCTAssertFalse(String(decoding: header, as: UTF8.self).contains(area.path))
    }

    func testCompressedGraphAndNameCollisionOnUnsupportedRenameVolume() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(at: area)
        let input = area.appendingPathComponent("graph.gfa.gz")
        let gzip = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/wvmLE5NN+R0dA5x5woGsY04HbkAoIDdchUAAAA="))
        try gzip.write(to: input)
        let original = try PangenomeBundle.importFile(input, into: root)
        try PortableRename.simulatingUnsupportedFlags {
            let second = try PangenomeBundle.importFile(input, into: root)
            XCTAssertEqual(second.lastPathComponent, "graph 2.lungfishpan")
            XCTAssertEqual(try PangenomeBundle.read(second).source, gzip)
        }
        XCTAssertEqual(try PangenomeBundle.read(original).source, gzip)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: original.deletingLastPathComponent().path).count, 2)
    }

    func testPortableMatrixSessionBecomesValidatedBundle() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(at: area)
        let input = area.appendingPathComponent("genes.Rtab")
        try matrix.write(to: input)
        let source = try PanDocument.read(input)
        var session = source.session
        session.threshold = 75
        session.pinned = [1]
        session.family = "rare"
        let portable = area.appendingPathComponent("older.lungfishpan")
        try source.portable(session).write(to: portable)
        let bundle = try PangenomeBundle.importFile(portable, into: root)
        XCTAssertFalse(PangenomeBundle.contains(portable, in: root))
        let restored = try PangenomeBundle.read(bundle)
        XCTAssertEqual(restored.session, session)
        XCTAssertEqual(restored.digest, source.digest)
        guard case .matrix(let table) = restored.content else { return XCTFail("Expected gene matrix") }
        XCTAssertEqual(table.families, ["shared", "rare"])
    }

    func testLinkedSourceAndProjectParentsWorkButLinksInsideAProjectDoNot() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let external = area.appendingPathComponent("Sources", isDirectory: true)
        let projects = area.appendingPathComponent("Projects", isDirectory: true)
        let sourceAlias = area.appendingPathComponent("Linked sources", isDirectory: true)
        let projectAlias = area.appendingPathComponent("Linked projects", isDirectory: true)
        try files.createDirectory(at: external, withIntermediateDirectories: false)
        try files.createDirectory(at: projects, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: sourceAlias, withDestinationURL: external)
        try files.createSymbolicLink(at: projectAlias, withDestinationURL: projects)
        let root = try project(at: projects)
        let linkedRoot = projectAlias.appendingPathComponent(root.lastPathComponent, isDirectory: true)
        let input = external.appendingPathComponent("input.gfa")
        try graph.write(to: input)
        let first = try PangenomeBundle.importFile(sourceAlias.appendingPathComponent("input.gfa"), into: root)
        XCTAssertEqual(try PangenomeBundle.read(first).source, graph)
        let second = try PangenomeBundle.importFile(input, into: linkedRoot)
        XCTAssertTrue(PangenomeBundle.contains(second, in: linkedRoot))
        let loaded = try PangenomeBundle.read(second)
        XCTAssertEqual(loaded.source, graph)
        try loaded.remember(loaded.session, in: linkedRoot)
        XCTAssertEqual(try loaded.restoringView().session, loaded.session)

        let escape = root.appendingPathComponent("Data", isDirectory: true)
        try files.createSymbolicLink(at: escape, withDestinationURL: external)
        XCTAssertThrowsError(try PangenomeBundle.importFile(escape.appendingPathComponent("input.gfa"), into: root))
        let outside = external.appendingPathComponent(first.lastPathComponent, isDirectory: true)
        try files.moveItem(at: first, to: outside)
        let redirected = escape.appendingPathComponent(first.lastPathComponent, isDirectory: true)
        XCTAssertFalse(PangenomeBundle.contains(redirected, in: root))
        XCTAssertThrowsError(try PangenomeBundle.read(redirected))
        XCTAssertThrowsError(try PangenomeBundle.importFile(redirected, into: root))
    }

    func testRememberedViewLeavesSnapshotIntactAndIsIncludedInCopies() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let first = try project(at: area)
        let second = try project(at: area, name: "New.lungfish")
        let input = area.appendingPathComponent("families.Rtab")
        try matrix.write(to: input)
        let bundle = try PangenomeBundle.importFile(input, into: first)
        let document = try PangenomeBundle.read(bundle)
        let snapshot = try Data(contentsOf: document.location)
        var saved = document.session
        saved.family = "rare"
        saved.pinned = [1]
        saved.threshold = 75
        XCTAssertThrowsError(try document.remember(saved, in: second))
        try document.remember(saved, in: first)
        XCTAssertEqual(try Data(contentsOf: document.location), snapshot)
        let reopened = try PangenomeBundle.read(bundle)
        XCTAssertEqual(reopened.session, document.session)
        XCTAssertEqual(try reopened.restoringView().session, saved)
        let copied = try PangenomeBundle.importFile(bundle, into: second)
        XCTAssertEqual(try PangenomeBundle.read(copied).session, saved)

        // Damage to a local preference must not damage the dataset or a previously imported copy.
        try Data("bad view".utf8).write(to: bundle.appendingPathComponent(".viewstate.json"))
        XCTAssertThrowsError(try reopened.restoringView())
        XCTAssertThrowsError(try PangenomeBundle.importFile(bundle, into: second))
        XCTAssertEqual(try PangenomeBundle.read(bundle).source, matrix)
        XCTAssertEqual(try PangenomeBundle.read(copied).restoringView().session, saved)
    }

    func testManifestMismatchAndUnverifiedSnapshotAreRefused() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(at: area)
        let input = area.appendingPathComponent("input.gfa")
        try graph.write(to: input)
        let bundle = try PangenomeBundle.importFile(input, into: root)
        let data = bundle.appendingPathComponent("dataset.pan")
        let header = bundle.appendingPathComponent("manifest.json")
        let original = try Data(contentsOf: data)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: header)) as? [String: Any])
        json["version"] = 42
        try JSONSerialization.data(withJSONObject: json).write(to: header)
        XCTAssertThrowsError(try PangenomeBundle.read(bundle))
        json["version"] = 1
        try JSONSerialization.data(withJSONObject: json).write(to: header)
        let other = area.appendingPathComponent("source.Rtab")
        try matrix.write(to: other)
        let doc = try PanDocument.read(other)
        for replacement in [graph, Data(original.dropLast()), try doc.portable(doc.session)] {
            try replacement.write(to: data)
            XCTAssertThrowsError(try PangenomeBundle.read(bundle))
            XCTAssertThrowsError(try PangenomeBundle.importFile(bundle, into: root))
        }
        XCTAssertEqual(try files.contentsOfDirectory(atPath: bundle.deletingLastPathComponent().path).count, 1)
    }

    func testSymlinksAndTraversalAreNeverUsedForProjectPublication() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let project = try project(at: area)
        let input = area.appendingPathComponent("input.gfa")
        try graph.write(to: input)
        let link = area.appendingPathComponent("alias.gfa")
        try files.createSymbolicLink(at: link, withDestinationURL: input)
        XCTAssertThrowsError(try PangenomeBundle.importFile(link, into: project))
        let imports = project.appendingPathComponent("Imports", isDirectory: true)
        try files.createSymbolicLink(at: imports, withDestinationURL: area)
        XCTAssertThrowsError(try PangenomeBundle.importFile(input, into: project))
        XCTAssertFalse(files.fileExists(atPath: area.appendingPathComponent("input.lungfishpan").path))
        try files.removeItem(at: imports)
        let bundle = try PangenomeBundle.importFile(input, into: project)
        let alias = project.appendingPathComponent("alias.lungfishpan")
        try files.createSymbolicLink(at: alias, withDestinationURL: bundle)
        XCTAssertFalse(PangenomeBundle.contains(alias, in: project))
        XCTAssertThrowsError(try PangenomeBundle.read(alias))
        for member in ["manifest.json", "dataset.pan"] {
            let file = bundle.appendingPathComponent(member)
            let moved = area.appendingPathComponent(member)
            try files.moveItem(at: file, to: moved)
            try files.createSymbolicLink(at: file, withDestinationURL: moved)
            XCTAssertFalse(PangenomeBundle.contains(bundle, in: project))
            XCTAssertThrowsError(try PangenomeBundle.importFile(bundle, into: project))
            try files.removeItem(at: file)
            try files.moveItem(at: moved, to: file)
        }
        let escaped = imports.appendingPathComponent("..").appendingPathComponent("Imports")
            .appendingPathComponent(bundle.lastPathComponent)
        XCTAssertFalse(PangenomeBundle.contains(escaped, in: project))
    }

    func testRefusesInvalidProjectAndMalformedInputsBeforeCreatingImports() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(at: area)
        let input = area.appendingPathComponent("input.gfa")
        try Data("S\ta\tA\nL\ta\t+\tmissing\t+\t0M".utf8).write(to: input)
        XCTAssertThrowsError(try PangenomeBundle.importFile(input, into: root))
        try graph.write(to: input)
        XCTAssertThrowsError(try PangenomeBundle.importFile(input, into: area))
        let metadata = root.appendingPathComponent("metadata.json")
        try Data("invalid".utf8).write(to: metadata)
        XCTAssertThrowsError(try PangenomeBundle.importFile(input, into: root))
        try files.removeItem(at: metadata)
        XCTAssertThrowsError(try PangenomeBundle.importFile(input, into: root))
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("Imports").path))
    }
}
