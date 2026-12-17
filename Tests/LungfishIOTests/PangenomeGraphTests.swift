// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest

final class PangenomeGraphTests: XCTestCase {
    private func readBytes(_ data: Data, delimiter: String? = nil) throws -> GFAGraph {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let url = root.appendingPathComponent("Δ sample.data")
        try data.write(to: url)
        return try GFAGraph.read(url, panSNDelimiter: delimiter)
    }

    private func read(_ text: String, delimiter: String? = nil) throws -> GFAGraph {
        try readBytes(Data(text.utf8), delimiter: delimiter)
    }

    private func fixture(_ file: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(
            forResource: file, withExtension: nil, subdirectory: "Resources/Pangenome"
        ))
    }

    private func fastaRows(_ file: String) throws -> [String] {
        let fasta = try String(contentsOf: fixture(file), encoding: .utf8)
        return fasta.split(separator: "\n").filter { !$0.hasPrefix(">") }
            .map { $0.replacingOccurrences(of: "-", with: "") }
    }

    func testVGConstructMixedWalkAndPathAndExplicitPathConversion() throws {
        // Same input alignment, vg convert -f with and without -W.
        let input = try fastaRows("aligned.fa")
        XCTAssertEqual(input.count, 4)
        let graph = try GFAGraph.read(fixture("vg.gfa"))
        XCTAssertEqual(graph.headerTags, ["VN:Z:1.1", "RS:Z:sprout"])
        XCTAssertEqual(graph.paths.map(\.sample), [nil, "sprout", "sprout", "sprout"])
        XCTAssertEqual(graph.paths.map(\.haplotype), [nil, "1", "2", "3"])
        XCTAssertEqual(graph.paths.map(\.isWalk), [false, true, true, true])
        let other = try GFAGraph.read(fixture("vgP.gfa"), panSNDelimiter: "#")
        XCTAssertTrue(other.paths.allSatisfy { !$0.isWalk })
        XCTAssertEqual(other.paths.map(\.id), ["other", "sprout#1#leaf", "sprout#2#leaf", "sprout#3#leaf"])
        XCTAssertEqual(other.paths.map(\.sample), graph.paths.map(\.sample))
        for source in [graph, other] {
            XCTAssertEqual(source.segments.count, 6)
            XCTAssertEqual(source.links.count, 7)
            XCTAssertEqual(source.paths.map { $0.steps.map(\.label).joined() },
                           ["2+3+4+6+7+", "2+3+4+5+7+", "2+4+5+7+", "2+4+6+7+"])
            let reconstructed = try source.paths.map { try source.sequence(for: $0) }
            XCTAssertEqual(reconstructed, [try XCTUnwrap(input.last)] + Array(input.dropLast()))
        }
    }

    func testMinigraphStableTagsAndSourceIdentityWithoutInventingPaths() throws {
        let graph = try GFAGraph.read(fixture("minigraph.gfa"))
        XCTAssertTrue(graph.paths.isEmpty)
        XCTAssertEqual(graph.links.map { $0.from.label + $0.to.label }, ["s1+s2+", "s1+s3+", "s3+s2+"])
        XCTAssertEqual(graph.links.last?.tags, ["SR:i:1", "L1:i:144", "L2:i:2049"])
        XCTAssertEqual(graph.segment("s3")?.tags, ["LN:i:144", "SN:Z:assembly", "SO:i:2047", "SR:i:1"])
        let first = try XCTUnwrap(graph.segment("s1")?.sequence)
        let last = try XCTUnwrap(graph.segment("s2")?.sequence)
        let insert = try XCTUnwrap(graph.segment("s3")?.sequence)
        XCTAssertEqual([first + last], try fastaRows("backbone.fa"))
        XCTAssertEqual([first + insert + last], try fastaRows("assembly.fa"))
    }

    private var walk: String {
        """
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
    }

    func testWalkCountsOrientationsAndSupportInBothDirections() throws {
        let graph = try read(walk)
        XCTAssertEqual(try graph.paths.map { try graph.sequence(for: $0) }, ["ACTCTT", "ACTT"])
        XCTAssertEqual(graph.paths.map(\.length), [6, 4])
        XCTAssertEqual(Set(graph.paths.compactMap(\.sample)), ["sampleA"])
        let forward = PanSelection(pathIndex: 0, stepIndex: 0, segmentID: "a", branch: GFAStep(id: "b", reverse: true))
        let reverse = PanSelection(pathIndex: 0, stepIndex: 2, segmentID: "c", reverse: true,
                                   branch: GFAStep(id: "b", reverse: false))
        XCTAssertEqual(graph.focus(reverse).label, "c-")
        XCTAssertEqual(graph.support(forward).map(\.pathIndex), [0])
        XCTAssertEqual(graph.support(reverse).map(\.pathIndex), [0])
        XCTAssertEqual(graph.support(reverse).map(\.stepIndex), [2])
    }

    func testCenteringAnOrientedSegmentPreservesDisplayDirectionAndExports() throws {
        let graph = try read(walk)
        var centered = PanSelection(segmentID: "b", branch: GFAStep(id: "c", reverse: false),
                                    segmentReverse: true)
        XCTAssertTrue(graph.accepts(centered))
        XCTAssertEqual(graph.focus(centered).label, "b-")
        XCTAssertEqual(graph.support(centered).map(\.stepIndex), [1])
        XCTAssertEqual(try graph.segmentFASTA(centered), ">b-\nTC\n")
        let tsv = try graph.evidenceTSV(centered)
        XCTAssertEqual(tsv.split(separator: "\n").last,
                       "sampleA#1#chrToy:0-6\tsampleA\t1\t2\t2\t+\tb-\tc+\t2\t1")
        centered.branch = GFAStep(id: "b", reverse: false)
        XCTAssertFalse(graph.accepts(centered))
    }

    func testRepeatPositionsIsolatedSegmentAndConfirmedPanSN() throws {
        let source = """
        H\tVN:Z:1.0
        S\ta\tAC
        S\tb\tGA
        S\tc\tTT
        S\tisolated\tG
        L\ta\t+\tb\t+\t0M
        L\tb\t+\ta\t+\t0M
        L\ta\t+\tc\t+\t0M
        L\tb\t+\tc\t+\t0M
        P\tplant#1#ctgA\ta+,b+,a+,c+\t0M,0M,0M
        P\tplant#2#ctgB\ta+,c+\t0M
        P\tplant#3#ctgC\ta+,b+,c+\t0M,0M
        P\tplant#4#ctgD\ta+,c+\t0M
        """
        XCTAssertTrue(try read(source).paths.compactMap(\.sample).isEmpty)
        let graph = try read(source, delimiter: "#")
        XCTAssertEqual(try graph.paths.map { try graph.sequence(for: $0) }, ["ACGAACTT", "ACTT", "ACGATT", "ACTT"])
        XCTAssertEqual(graph.paths.map(\.sample), Array(repeating: "plant", count: 4))
        let visits = graph.occurrences(of: "a")
        XCTAssertEqual(visits.count, 5)
        XCTAssertEqual(visits.filter { $0.pathIndex == 0 }.map(\.stepIndex), [0, 2])
        XCTAssertEqual(visits.filter { $0.pathIndex == 0 }.map(\.offset), [0, 4])
        XCTAssertTrue(graph.occurrences(of: "isolated").isEmpty)
        XCTAssertEqual(graph.segment("isolated")?.sequence, "G")
        XCTAssertEqual(graph.neighbors(of: "a", limit: 2).count, 2)
        let branch = PanSelection(pathIndex: 0, stepIndex: 2, segmentID: "a", branch: GFAStep(id: "c", reverse: false))
        XCTAssertEqual(graph.support(branch).map(\.pathIndex), [0, 1, 3])
        XCTAssertEqual(graph.support(branch).map(\.stepIndex), [2, 0, 0])
    }

    func testJumpIsNotAdjacencyAndUnknownIsNotN() throws {
        let graph = try read("""
        H\tVN:Z:1.2
        S\ta\tNN
        S\tb\t*\tLN:i:3\tUR:Z:../../not-a-file
        J\ta\t+\tb\t+\t100
        P\tscaffold\ta+;b+\t100J
        """)
        let path = try XCTUnwrap(graph.paths.first)
        XCTAssertEqual(graph.segment("a")?.sequence, "NN")
        XCTAssertNil(graph.segment("b")?.sequence)
        XCTAssertEqual(graph.segment("b")?.length, 3)
        XCTAssertEqual(graph.links.first?.overlap, "100")
        XCTAssertEqual(path.jumpAfter, [0])
        XCTAssertNotNil(path.issue)
        XCTAssertThrowsError(try graph.sequence(for: path))
        let branch = PanSelection(pathIndex: 0, stepIndex: 0, segmentID: "a", branch: GFAStep(id: "b", reverse: false))
        XCTAssertTrue(graph.support(branch).isEmpty)
    }

    func testThirtyBaseOverlapReverseTraversalAndForwardReferences() throws {
        let middle = String(repeating: "ACG", count: 10)
        let graph = try read("""
        # linked before either segment
        L\tleft\t+\tright\t+\t30M
        S\tleft\tTT\(middle)\tXY:Z:opaque
        S\tright\t\(middle)GG
        P\tone\tleft+,right+\t30M
        P\ttwo\tright-,left-\t*
        """)
        XCTAssertEqual(graph.segment("left")?.tags, ["XY:Z:opaque"])
        XCTAssertEqual(graph.paths.map(\.length), [34, 34])
        let sequences = try graph.paths.map { try graph.sequence(for: $0) }
        XCTAssertEqual(sequences, ["TT" + middle + "GG", "CC" + String(repeating: "CGT", count: 10) + "AA"])
        XCTAssertEqual(graph.occurrences(of: "right").map(\.offset), [2, 0])
    }

    func testRejectUnverifiedTrimming() throws {
        for links in ["L\ta\t+\tb\t+\t30M", "L\ta\t+\tb\t+\t1I29M",
                      "L\ta\t+\tb\t+\t0M\nL\ta\t+\tb\t+\t1M", "L\ta\t+\tb\t+\t*"] {
            let graph = try read("""
            S\ta\t\(String(repeating: "A", count: 31))
            S\tb\t\(String(repeating: "C", count: 31))
            \(links)
            P\tpath\ta+,b+\t*
            """)
            let path = try XCTUnwrap(graph.paths.first)
            XCTAssertNotNil(path.issue)
            XCTAssertNil(path.length)
            XCTAssertThrowsError(try graph.sequence(for: path))
        }
    }

    func testWalkFragmentsStaySeparateAndPositionsAreLocal() throws {
        let graph = try read("""
        H\tVN:Z:1.1
        S\tseg\tATG
        W\tone\t2\tctg\t10\t13\t>seg
        W\tone\t2\tctg\t4000000000\t4000000003\t<seg
        """)
        XCTAssertEqual(Set(graph.paths.map(\.id)).count, 2)
        XCTAssertEqual(graph.paths.map(\.start), [10, 4_000_000_000])
        XCTAssertEqual(graph.occurrences(of: "seg").map(\.offset), [0, 0])
        XCTAssertEqual(try graph.paths.map { try graph.sequence(for: $0) }, ["ATG", "CAT"])
    }

    func testInvalidInputsAreDiagnosed() throws {
        XCTAssertThrowsError(try read("H\tVN:Z:1.0\nS\t1\tAC\nL\t1\t+\tmissing\t+\t0M")) { error in
            XCTAssertTrue(error.localizedDescription.contains("3"))
            XCTAssertTrue(error.localizedDescription.contains("missing"))
        }
        for source in ["S\tx\tAC\nS\tx\tAC", "H\tVN:Z:2.0\nS\tx\t2\tAC",
                       "S\tx\tA\nS\ty\tT\nP\tp\tx+,y+\t*",
                       walk.replacingOccurrences(of: "0\t6", with: "0\t5"),
                       walk.replacingOccurrences(of: "0\t6", with: "-1\t5"),
                       walk.replacingOccurrences(of: "0M", with: "1M")] {
            XCTAssertThrowsError(try read(source), source)
        }
    }

    func testSyntheticWalkLabelCollisionPreservesBothIdentities() throws {
        let graph = try read("""
        S\tx\tAC
        W\tsample\t1\tchr\t0\t2\t>x
        P\tsample#1#chr:0-2\tx+\t*
        """)
        XCTAssertEqual(Set(graph.paths.map(\.id)).count, 2)
        XCTAssertEqual(graph.paths.last?.id, "sample#1#chr:0-2")
        XCTAssertEqual(graph.paths.map(\.sample), ["sample", nil])
    }

    func testUnknownSampleDuplicateTagsAndOverlappingFragments() throws {
        let graph = try read("S\ta\tAC\nW\t*\t0\tctg\t*\t*\t>a")
        XCTAssertEqual(graph.paths.count, 1)
        XCTAssertNil(graph.paths.first?.sample)
        XCTAssertTrue(graph.paths.first?.isWalk == true)
        XCTAssertThrowsError(try read("S\ta\tAC\tXY:i:1\tXY:i:2"))
        XCTAssertThrowsError(try read("S\ta\tAC\nW\tone\t1\tctg\t0\t2\t>a\nW\tone\t1\tctg\t1\t3\t>a"))
        XCTAssertThrowsError(try read("S\ta\t*\tLN:i:9223372036854775807\nW\tone\t1\tctg\t1\t*\t>a"))
    }

    func testReverseComplementWithAmbiguityCodesAndLongExport() throws {
        let original = "ACGTNRYKMSWBDHVacgtnrykmswbdhv"
        let complement = "TGCANYRMKSWVHDBtgcanyrmkswvhdb"
        let sequence = String(repeating: original, count: 15_000)
        let expected = String(repeating: String(complement.reversed()), count: 15_000)
        let graph = try read("S\tx\t\(sequence)\nP\tlong\tx-\t*")
        let anchor = try XCTUnwrap(graph.paths.first)
        XCTAssertEqual(try graph.sequence(for: anchor), expected)
        var selection = graph.initialSelection
        selection.reverse = true
        XCTAssertEqual(try graph.pathFASTA(selection), ">long strand=-\n\(sequence)\n")
    }

    func testEveryOrientationPairAndItsReverseYieldComplementaryPaths() throws {
        for a in ["+", "-"] {
            for b in ["+", "-"] {
                let revA = a == "+" ? "-" : "+"
                let revB = b == "+" ? "-" : "+"
                let graph = try read("""
                S\ta\tACT
                S\tb\tGAC
                L\ta\t\(a)\tb\t\(b)\t0M
                P\tforward\ta\(a),b\(b)\t*
                P\tbackward\tb\(revB),a\(revA)\t0M
                """)
                let spelled = try graph.paths.map { try graph.sequence(for: $0) }
                let left = a == "+" ? "ACT" : "AGT"
                let right = b == "+" ? "GAC" : "GTC"
                let reverseLeft = a == "+" ? "AGT" : "ACT"
                let reverseRight = b == "+" ? "GTC" : "GAC"
                XCTAssertEqual(spelled, [left + right, reverseRight + reverseLeft])
            }
        }
    }

    func testLongLineAndCycle() throws {
        let sequence = String(repeating: "ACGT", count: 100_000)
        let graph = try read("S\tseg\t\(sequence)\nL\tseg\t+\tseg\t+\t0M\nP\tpath\tseg+,seg+\t*")
        XCTAssertEqual(graph.neighbors(of: "seg").count, 1)
        let path = try XCTUnwrap(graph.paths.first)
        XCTAssertEqual(try graph.sequence(for: path), sequence + sequence)
    }

    func testGzipAndMultiBlockBGZFByContentAndTruncatedGzip() throws {
        // Two S lines. The first BGZF block ends in the middle of the first sequence.
        let gzip = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/wvmLE5NN+R0dA5x5woGsY04HbkAoIDdchUAAAA="))
        let bgzf = try XCTUnwrap(Data(base64Encoded:
            "H4sIBAAAAAAA/wYAQkMCACQAC+YsTk035HR0BgARR8NdCQAAAB+LCAQAAAAAAP8GAEJDAgAnAAtx5wrmLE5NN+J05AIA3D6GCgwAAAAfiwgEAAAAAAD/BgBCQwIAGwADAAAAAAAAAAAA"))
        for bytes in [gzip, bgzf] {
            XCTAssertEqual(try readBytes(bytes).segments.map(\.sequence), ["ACTG", "A"])
        }
        XCTAssertThrowsError(try readBytes(gzip.dropLast(5)))
    }
}
