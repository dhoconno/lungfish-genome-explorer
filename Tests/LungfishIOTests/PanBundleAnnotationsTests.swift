// SPDX-License-Identifier: MIT
import CryptoKit
import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest

final class PanBundleAnnotationsTests: XCTestCase {
    private let fm = FileManager.default
    private let manifestName = "Guide.lungfishref/manifest.json"
    private let databaseName = "annotations/genes.db"

    private func sha(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func project(_ area: URL, name: String) throws -> URL {
        let root = area.appendingPathComponent(name + ".lungfish", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        try Data(#"{"name":"Example"}"#.utf8).write(to: root.appendingPathComponent("metadata.json"))
        return root
    }

    private func sample(_ area: URL, catalogPath: String? = nil, databasePath: String? = nil,
                        graphHash: String? = nil) throws -> URL {
        let original = try project(area, name: "Original")
        let gbz = try XCTUnwrap(Bundle.module.url(
            forResource: "vg-fragments", withExtension: "gbz", subdirectory: "Resources/Pangenome"))
        let bundle = try PangenomeBundle.importFile(gbz, into: original)
        XCTAssertNil(try PangenomeBundle.annotationCatalog(in: bundle))
        let base = bundle.appendingPathComponent("Annotations")
        let guide = base.appendingPathComponent("Guide.lungfishref")
        let database = guide.appendingPathComponent(databaseName)
        try fm.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bed = area.appendingPathComponent("annotations.bed")
        try Data("toy\t10\t17\tExample\t0\t+\n".utf8).write(to: bed)
        let count = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)
        let path = databasePath ?? databaseName
        let chromosome = ChromosomeInfo(name: "toy", length: 100, offset: 0, lineBases: 60, lineWidth: 61)
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "Guide", identifier: "org.lungfish.test",
            source: SourceInfo(organism: "Test", assembly: "ref"),
            genome: GenomeInfo(path: "", indexPath: "", totalLength: 100, chromosomes: [chromosome]),
            annotations: [AnnotationTrackInfo(
                id: "models", name: "Models", path: path, databasePath: path, annotationType: .custom,
                featureCount: count, source: "Test")])
        try manifest.save(to: guide)
        let digest = try PangenomeBundle.read(bundle).digest
        let track = ["id": "models", "path": path, "sha256": sha(try Data(contentsOf: database))]
        let entry: [String: Any] = [
            "assembly": "ref", "manifest": catalogPath ?? manifestName, "tracks": [track],
            "manifestSHA256": sha(try Data(contentsOf: base.appendingPathComponent(manifestName)))
        ]
        let catalog: [String: Any] = ["schemaVersion": 1, "graphSHA256": graphHash ?? digest, "assemblies": [entry]]
        try JSONSerialization.data(withJSONObject: catalog).write(to: base.appendingPathComponent("index.json"))
        return bundle
    }

    func testCopyPreservesOnlyListedFilesAndBindsTheCatalog() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let original = try sample(area)
        let source = original.appendingPathComponent("Annotations")
        let external = source.appendingPathComponent("Guide.lungfishref/genome.fa")
        try Data("excluded".utf8).write(to: external)
        let destination = try project(area, name: "Destination")
        let copy = try PangenomeBundle.importFile(original, into: destination)
        let base = copy.appendingPathComponent("Annotations")
        XCTAssertFalse(fm.fileExists(atPath: base.appendingPathComponent("Guide.lungfishref/genome.fa").path))
        for path in ["index.json", manifestName, "Guide.lungfishref/" + databaseName] {
            XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent(path)),
                           try Data(contentsOf: source.appendingPathComponent(path)))
        }
        let catalog = try XCTUnwrap(PangenomeBundle.annotationCatalog(in: copy))
        let header = try Data(contentsOf: copy.appendingPathComponent("manifest.json"))
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: header) as? [String: Any])
        XCTAssertEqual(metadata["annotationIndexSHA256"] as? String, sha(catalog))
        try (catalog + Data(" ".utf8)).write(to: base.appendingPathComponent("index.json"))
        XCTAssertNoThrow(try PangenomeBundle.read(copy))
        XCTAssertThrowsError(try PangenomeBundle.annotationCatalog(in: copy))
        XCTAssertThrowsError(try PangenomeBundle.importFile(copy, into: destination))
        try fm.removeItem(at: base)
        XCTAssertThrowsError(try PangenomeBundle.importFile(copy, into: destination))
    }

    private func refused(_ change: (URL) throws -> Void = { _ in }, catalog: String? = nil,
                         path: String? = nil, digest: String? = nil) throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let original = try sample(area, catalogPath: catalog, databasePath: path, graphHash: digest)
        try change(original.appendingPathComponent("Annotations"))
        let destination = try project(area, name: "Destination")
        XCTAssertThrowsError(try PangenomeBundle.importFile(original, into: destination))
        let imports = destination.appendingPathComponent("Imports")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: imports.path).filter { !$0.hasPrefix("._") }, [])
    }

    func testMismatchedGraphMemberAndManifestAreNotPublished() throws {
        try refused(digest: String(repeating: "0", count: 64))
        for path in [manifestName, "Guide.lungfishref/" + databaseName] {
            try refused { base in
                let url = base.appendingPathComponent(path)
                var data = try Data(contentsOf: url)
                data.append(32)
                try data.write(to: url)
            }
        }
    }

    func testLinksAndTraversalAreNotPublished() throws {
        try refused(catalog: "../Guide.lungfishref/manifest.json")
        try refused(path: "annotations/../genes.db")
        for path in ["index.json", "Guide.lungfishref", manifestName,
                     "Guide.lungfishref/annotations", "Guide.lungfishref/" + databaseName] {
            try refused { base in
                let member = base.appendingPathComponent(path)
                let sibling = base.appendingPathComponent("redirect")
                try fm.moveItem(at: member, to: sibling)
                try fm.createSymbolicLink(at: member, withDestinationURL: sibling)
            }
        }
    }
}
