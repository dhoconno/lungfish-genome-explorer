// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
import XCTest

final class PangenomeImportTests: XCTestCase {
    private func project(in area: URL) throws -> URL {
        let project = area.appendingPathComponent("Lab Δ.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        try Data(#"{"name":"Example"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        return project
    }

    private func receipt(_ bundle: URL) throws -> ProvenanceEnvelope {
        let data = try Data(contentsOf: bundle.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(".pangenome-"))
        return try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: data)
    }

    private func verify(_ files: [ProvenanceFileDescriptor], match urls: [URL]) throws {
        XCTAssertEqual(files.count, urls.count)
        for url in urls {
            let descriptor = try XCTUnwrap(files.first { $0.path.hasSuffix("/" + url.lastPathComponent) })
            XCTAssertEqual(descriptor.checksumSHA256, try ProvenanceFileHasher.sha256(of: url))
            XCTAssertEqual(descriptor.fileSize, try ProvenanceFileHasher.fileSize(of: url))
        }
    }

    func testGraphCommandAndReceiptMatchPublishedFilesAfterNameCollision() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(in: area)
        let graph = area.appendingPathComponent("My Δ graph.gfa")
        try Data("S\ta\tAC\nS\tb\tGA\nL\ta\t+\tb\t-\t0M\nP\tone\ta+,b-\t*\n".utf8).write(to: graph)
        let argv = ["lungfish-cli", "import", "pangenome", graph.path, "--project", root.path, "--format", "json"]
        XCTAssertEqual(PangenomeImport.command(source: graph, project: root), argv)
        let first = try PangenomeImport.run(source: graph, project: root)
        let second = try PangenomeImport.run(source: graph, project: root)
        XCTAssertNotEqual(first, second)
        for bundle in [first, second] {
            let record = try receipt(bundle)
            XCTAssertEqual(record.exitStatus, 0)
            XCTAssertEqual(record.steps.count, 1)
            XCTAssertEqual(record.argv.prefix(3), argv.prefix(3))
            XCTAssertEqual(record.argv.suffix(2), argv.suffix(2))
            XCTAssertEqual(record.durableReplayArgv, record.argv)
            let step = try XCTUnwrap(record.steps.first)
            try verify(step.inputs, match: [graph])
            let files = ["dataset.pan", "manifest.json"].map { bundle.appendingPathComponent($0) }
            try verify(record.outputs, match: files)
            try verify(step.outputs, match: files)
            for file in files {
                let sidecar = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(for: file, inBundle: bundle))
                XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path))
            }
        }
    }

    func testReimportCapturesPortableBytesAndOnlyConsumedBundleFiles() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(in: area)
        let matrix = area.appendingPathComponent("Genes.Rtab")
        let data = Data("Gene\ta\tb\nshared\t1\t1\nrare\t0\t1\n".utf8)
        try data.write(to: matrix)
        let source = try PangenomeImport.run(source: matrix, project: root)
        let document = try PangenomeBundle.read(source)
        var current = document.session
        current.threshold = 75
        try document.remember(current, in: root)
        let copy = try PangenomeImport.run(source: source, project: root)
        let restored = try PangenomeBundle.read(copy)
        XCTAssertEqual(restored.source, data)
        XCTAssertEqual(restored.session.threshold, 75)
        let inputs = try XCTUnwrap(receipt(copy).steps.first).inputs
        try verify(inputs, match: ["dataset.pan", "manifest.json", ".viewstate.json"].map { source.appendingPathComponent($0) })

        let portable = area.appendingPathComponent("Legacy.lungfishpan")
        try FileManager.default.copyItem(at: document.location, to: portable)
        let migrated = try PangenomeImport.run(source: portable, project: root)
        try verify(try XCTUnwrap(receipt(migrated).steps.first).inputs, match: [portable])
        XCTAssertEqual(try PangenomeBundle.read(migrated).source, data)
    }

    func testAnnotatedGBZRecordsOnlyCopiedAnnotationInputsAndOutputs() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(in: area)
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LungfishIOTests/Resources/Pangenome/vg-fragments.gbz")
        let original = try PangenomeImport.run(source: fixture, project: root)
        let folder = original.appendingPathComponent("Annotations")
        let guide = folder.appendingPathComponent("Guide.lungfishref")
        let path = "annotations/models.db"
        let database = guide.appendingPathComponent(path)
        let fm = FileManager.default
        try fm.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bed = area.appendingPathComponent("example.bed")
        try Data("toy\t10\t17\tExample\t0\t+\n".utf8).write(to: bed)
        let count = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)
        let chromosome = ChromosomeInfo(name: "toy", length: 100, offset: 0, lineBases: 60, lineWidth: 61)
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "Guide", identifier: "org.lungfish.example",
            source: SourceInfo(organism: "Test", assembly: "ref"),
            genome: GenomeInfo(path: "", indexPath: "", totalLength: 100, chromosomes: [chromosome]),
            annotations: [AnnotationTrackInfo(
                id: "models", name: "Models", path: path, databasePath: path, annotationType: .custom,
                featureCount: count, source: "Test")])
        try manifest.save(to: guide)
        let track = ["id": "models", "path": path, "sha256": try ProvenanceFileHasher.sha256(of: database)]
        let entry: [String: Any] = [
            "assembly": "ref", "manifest": "Guide.lungfishref/manifest.json", "tracks": [track],
            "manifestSHA256": try ProvenanceFileHasher.sha256(of: guide.appendingPathComponent("manifest.json"))
        ]
        let catalog: [String: Any] = [
            "schemaVersion": 1, "graphSHA256": try PangenomeBundle.read(original).digest, "assemblies": [entry]
        ]
        try JSONSerialization.data(withJSONObject: catalog).write(to: folder.appendingPathComponent("index.json"))
        try fm.copyItem(at: database, to: guide.appendingPathComponent("annotations/unlisted.db"))

        // Reimport alongside the source to exercise the numbered destination.
        let copy = try PangenomeImport.run(source: original, project: root)
        XCTAssertNotEqual(original, copy)
        let record = try receipt(copy)
        let step = try XCTUnwrap(record.steps.first)
        let names = ["Annotations/index.json", "Annotations/Guide.lungfishref/manifest.json",
                     "Annotations/Guide.lungfishref/annotations/models.db"]
        func verifyMembers(_ files: [ProvenanceFileDescriptor], in bundle: URL) throws {
            let annotations = files.filter { $0.path.contains("/Annotations/") }
            XCTAssertEqual(annotations.count, names.count)
            for name in names {
                let descriptor = try XCTUnwrap(annotations.first {
                    $0.path.hasSuffix("/" + bundle.lastPathComponent + "/" + name)
                })
                let file = bundle.appendingPathComponent(name)
                XCTAssertEqual(descriptor.fileSize, try ProvenanceFileHasher.fileSize(of: file))
                XCTAssertEqual(descriptor.checksumSHA256, try ProvenanceFileHasher.sha256(of: file))
            }
        }
        try verifyMembers(record.files.filter { $0.role == .input }, in: original)
        try verifyMembers(step.inputs, in: original)
        try verifyMembers(record.outputs, in: copy)
        try verifyMembers(step.outputs, in: copy)
        XCTAssertFalse(fm.fileExists(atPath: copy.appendingPathComponent(
            "Annotations/Guide.lungfishref/annotations/unlisted.db").path))
    }

    func testReceiptFailureRemovesStagingAndLeavesEarlierImportIntact() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(in: area)
        let source = area.appendingPathComponent("Study.gfa")
        let data = Data("S\ta\tAC\n".utf8)
        try data.write(to: source)
        let original = try PangenomeImport.run(source: source, project: root)
        let id = try receipt(original).id
        let writer = ProvenanceWriter(publicationMutationDidOccur: { _ in
            throw CocoaError(.fileWriteOutOfSpace)
        }, signingProvider: nil)
        XCTAssertThrowsError(try PangenomeImport.run(source: source, project: root, writer: writer))
        let names = try FileManager.default.contentsOfDirectory(atPath: original.deletingLastPathComponent().path)
        XCTAssertEqual(names, [original.lastPathComponent])
        XCTAssertEqual(try receipt(original).id, id)
        XCTAssertEqual(try PangenomeBundle.read(original).source, data)
    }
}
