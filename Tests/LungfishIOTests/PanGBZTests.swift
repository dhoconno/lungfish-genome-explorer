// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest

/// Synthetic input under Resources/Pangenome. Reproduced twice with vg v1.79.0
/// on Linux amd64, offline. No vg installation is required to run these tests.
///
/// vg gbwt --num-jobs 1 --num-threads 1 -G vg-fragments.gfa --gbz-version 1 --max-node 0 --id-interval 2 -g vg-fragments.gbz
/// vg paths -x vg-fragments.gbz -F
///
/// GBZ v1 is the source format. Version 3 below refers to the LGE bundle.
final class PanGBZTests: XCTestCase {
    private let digest = "c906f70ca2bffbd44c9ebc14238e1d80330c14155448b69fa442cfed727b8fc0"
    private let files = FileManager.default

    private func resource(_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(
            forResource: "vg-fragments", withExtension: ext, subdirectory: "Resources/Pangenome"
        ))
    }

    private func project(_ area: URL, _ name: String = "Project") throws -> URL {
        let root = area.appendingPathComponent(name + ".lungfish", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        try Data(#"{"name":"Example"}"#.utf8).write(to: root.appendingPathComponent("metadata.json"))
        return root
    }

    private func archive(_ bundle: URL) throws -> PanGBZ {
        let doc = try PangenomeBundle.read(bundle)
        XCTAssertTrue(doc.isProject)
        XCTAssertTrue(doc.source.isEmpty)
        XCTAssertEqual(doc.digest, digest)
        XCTAssertEqual(doc.sourceSize, 2504)
        if case .gbz(let value) = doc.content { return value }
        throw PanError("Expected a GBZ bundle.")
    }

    private func imported(_ area: URL) throws -> PanGBZ {
        try archive(PangenomeBundle.importFile(resource("gbz"), into: project(area)))
    }

    func testVGWalkLabelsSpellingAndDocumentSamplesInBothDirections() throws {
        let reference = try GFAGraph.read(resource("gfa"))
        let file = try FileHandle(forReadingFrom: resource("gbz"))
        defer { try? file.close() }
        let graph = try GBZGraph(file: file)
        XCTAssertEqual(graph.paths.count, 6)
        XCTAssertEqual(graph.nodeCount, 10)
        XCTAssertEqual(graph.visitCount, 1092)
        XCTAssertEqual(graph.references, ["ref"])
        XCTAssertEqual(Set(graph.samples), ["ref", "sample", "opposite"])
        XCTAssertEqual(Set(graph.contigs), ["toy", "zeta"])
        var observed = [String]()
        var samplesByHandle = [Int: [Int: Int]]()
        var visits = 0
        for (id, metadata) in graph.paths.enumerated() {
            let original = try XCTUnwrap(reference.paths.first {
                $0.sample == metadata.sample && $0.contig == metadata.contig &&
                $0.haplotype == String(metadata.phase) && $0.start == Int64(metadata.start)
            })
            let spelling = try reference.sequence(for: original)
            observed.append(spelling)
            for reverse in [false, true] {
                let sequenceID = 2 * id + (reverse ? 1 : 0)
                var point = try graph.start(of: id, reverse: reverse)
                var sequence = ""
                let steps = reverse ? Array(original.steps.reversed()) : original.steps
                for step in steps {
                    let visit = try XCTUnwrap(point)
                    XCTAssertEqual(visit.handle / 2, try XCTUnwrap(Int(step.id)))
                    XCTAssertEqual(visit.handle & 1 == 1, reverse != step.reverse)
                    let node = try graph.node(visit.handle)
                    let advance = try graph.advance(visit)
                    XCTAssertEqual(try node.next(visit.offset), advance.next)
                    let bases = try graph.sequence(visit.handle)
                    XCTAssertEqual(advance.length, bases.utf8.count)
                    sequence += bases
                    XCTAssertEqual(try graph.locate(visit), sequenceID)
                    let sample = try graph.sample(visit)
                    if samplesByHandle[visit.handle] == nil {
                        samplesByHandle[visit.handle] = try graph.samples(on: visit.handle)
                    }
                    XCTAssertEqual(samplesByHandle[visit.handle]?[visit.offset], sample)
                    if let sample { XCTAssertEqual(sample, sequenceID) }
                    point = advance.next
                    visits += 1
                }
                XCTAssertNil(point)
                let complement: [Character: Character] = ["A": "T", "T": "A", "G": "C", "C": "G"]
                let expected = reverse ? String(spelling.reversed().compactMap { complement[$0] }) : spelling
                XCTAssertEqual(sequence, expected)
            }
        }
        XCTAssertEqual(visits, 1080)
        XCTAssertEqual(samplesByHandle.values.reduce(0) { $0 + $1.count }, 552)
        // Spellings from vg paths. Source order may change during GBWT construction.
        XCTAssertEqual(observed.sorted(), [
            "ACGTTGCACT", "ACGCACT", "ACTCACT", "AGTGCGT", "GGCC", String(repeating: "CT", count: 260)
        ].sorted())
    }

    func testBundleVersionThreePreservesExactBytesAndWorksAfterProjectCopy() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let first = try project(area)
        let second = try project(area, "Copy")
        let input = area.appendingPathComponent("Fócus.gbz")
        let bytes = try Data(contentsOf: resource("gbz"))
        try bytes.write(to: input)
        let bundle = try PangenomeBundle.importFile(input, into: first)
        try files.removeItem(at: input)
        let copied = try PangenomeBundle.importFile(bundle, into: second)
        try files.removeItem(at: first)
        let manifest = try Data(contentsOf: copied.appendingPathComponent("manifest.json"))
        let header = try XCTUnwrap(JSONSerialization.jsonObject(with: manifest) as? [String: Any])
        XCTAssertEqual(header["version"] as? Int, 3)
        let source = try XCTUnwrap(header["source"] as? [String: Any])
        XCTAssertEqual(source["type"] as? String, "gbz")
        XCTAssertEqual(source["sourceName"] as? String, "Fócus.gbz")
        XCTAssertEqual(source["sourceSHA256"] as? String, digest)
        XCTAssertEqual(source["segments"] as? Int, 10)
        XCTAssertEqual(source["samples"] as? Int, 3)
        XCTAssertEqual(source["pathRecords"] as? Int, 6)
        let index = try Data(contentsOf: copied.appendingPathComponent("loci.json"))
        let indexDigest = SHA256.hash(data: index).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(header["indexSHA256"] as? String, indexDigest)
        XCTAssertEqual(try Data(contentsOf: copied.appendingPathComponent("dataset.pan")), bytes)
        let value = try archive(copied)
        XCTAssertEqual(value.tracks.map(\.contig), ["toy", "zeta"])
        let track = try XCTUnwrap(value.tracks.first { $0.contig == "toy" })
        let window = try value.query(track: track, start: 11, end: 20)
        XCTAssertEqual(try window.graph.sequence(for: window.graph.paths[window.pathIndex]), "ACGTTGCACT")
    }

    func testReferenceFragmentsUseAbsoluteBasesAndRejectGaps() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let value = try imported(area)
        let track = try XCTUnwrap(value.tracks.first { $0.contig == "toy" })
        XCTAssertEqual(track.reference, "ref")
        XCTAssertEqual(track.first, 11)
        XCTAssertEqual(track.last, 44)
        for base in [10, 21, 30, 40, 45] {
            XCTAssertThrowsError(try value.query(track: track, start: base, end: base))
        }
        XCTAssertThrowsError(try value.query(track: track, start: 11, end: 44))
        XCTAssertThrowsError(try value.query(track: track, start: 11, end: 20, focus: 41))
        XCTAssertThrowsError(try value.query(track: track, start: 20, end: 11))
        for base in [41, 44] {
            let window = try value.query(track: track, start: 11, end: 44, focus: base)
            XCTAssertEqual(window.first, 41)
            let path = try XCTUnwrap(window.graph.paths.first)
            XCTAssertEqual(window.graph.paths.count, 1)
            XCTAssertEqual(path.start, 40)
            XCTAssertEqual(path.end, 44)
            XCTAssertEqual(try window.graph.sequence(for: path), "GGCC")
        }
    }

    func testRepeatedNodeRetainsBothVisitsAndTheOppositeTraversal() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let value = try imported(area)
        let track = try XCTUnwrap(value.tracks.first { $0.contig == "toy" })
        let window = try value.query(track: track, start: 11, end: 44, focus: 16)
        let graph = window.graph
        XCTAssertEqual(window.first, 11)
        XCTAssertEqual(graph.paths.count, 4)
        XCTAssertEqual(graph.headerTags.last, "RS:Z:ref")
        let path = graph.paths[window.pathIndex]
        let info = try XCTUnwrap(path.gbzOrigin)
        XCTAssertEqual(info.fragment, 10)
        XCTAssertEqual(info.entry, try value.graph.start(of: info.pathIndex))
        XCTAssertFalse(info.clippedLeft)
        XCTAssertFalse(info.clippedRight)
        XCTAssertEqual(path.start, 10)
        XCTAssertEqual(path.end, 20)
        XCTAssertEqual(path.steps.map(\.label), ["1+", "2+", "3+", "2+", "4+", "5-"])
        XCTAssertEqual(try graph.sequence(for: path), "ACGTTGCACT")
        let repeated = graph.occurrences(of: "2").filter { $0.pathIndex == window.pathIndex }
        XCTAssertEqual(repeated.map(\.stepIndex), [1, 3])
        XCTAssertEqual(repeated.compactMap(\.offset), [2, 5])
        let key = PanSelection(segmentID: "2", branch: GFAStep(id: "4", reverse: false))
        let direct = graph.support(key)
        XCTAssertEqual(direct.count, 2)
        XCTAssertEqual(direct.first { $0.pathIndex == window.pathIndex }?.stepIndex, 3)
        let opposite = PanSelection(segmentID: "4", branch: GFAStep(id: "2", reverse: true), segmentReverse: true)
        let hits = graph.support(opposite)
        XCTAssertEqual(hits.count, 1)
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(graph.paths[hit.pathIndex].sample, "opposite")
        XCTAssertEqual(try graph.sequence(for: graph.paths[hit.pathIndex]), "AGTGCGT")
    }

    func testCheckpointWithinLongRepeatRetainsTheRequestedVisit() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let value = try imported(area)
        let track = try XCTUnwrap(value.tracks.first { $0.contig == "zeta" })
        for base in [1001, 1512, 1513, 1520] {
            let window = try value.query(track: track, start: base, end: base)
            XCTAssertEqual(window.first, 1001)
            let graph = window.graph
            XCTAssertEqual(graph.paths.count, 1)
            let path = graph.paths[window.pathIndex]
            XCTAssertEqual(path.steps.count, 520)
            let offset = Int64(base - window.first)
            let visits = graph.occurrences(pathIndex: window.pathIndex, in: offset..<(offset + 1))
            XCTAssertEqual(visits.count, 1)
            let hit = try XCTUnwrap(visits.first)
            XCTAssertEqual(hit.stepIndex, base - 1001)
            XCTAssertEqual(path.steps[hit.stepIndex].id, base.isMultiple(of: 2) ? "10" : "9")
        }
    }

    func testTruncatedGBZLeavesNoProjectImport() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let root = try project(area)
        let input = area.appendingPathComponent("partial.gbz")
        let valid = try Data(contentsOf: resource("gbz"))
        // Preserve word alignment so the reader must check the final vector.
        try valid.dropLast(8).write(to: input)
        XCTAssertThrowsError(try PangenomeBundle.importFile(input, into: root))
        let imports = root.appendingPathComponent("Imports", isDirectory: true)
        if files.fileExists(atPath: imports.path) {
            XCTAssertEqual(try files.contentsOfDirectory(atPath: imports.path), [])
        }
    }

    func testModifiedIndexAndPayloadFailClosedOnReopen() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let bundle = try PangenomeBundle.importFile(resource("gbz"), into: project(area))
        let index = bundle.appendingPathComponent("loci.json")
        let original = try Data(contentsOf: index)
        try (original + Data(" ".utf8)).write(to: index)
        XCTAssertThrowsError(try PangenomeBundle.read(bundle))
        try original.write(to: index)
        let dataset = bundle.appendingPathComponent("dataset.pan")
        var bytes = try Data(contentsOf: dataset)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: dataset)
        XCTAssertThrowsError(try PangenomeBundle.read(bundle))
    }
}
