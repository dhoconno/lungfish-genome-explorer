// ONTFluidigmCrossedAmpliconCutTests.swift - A cut across an earlier amplicon writes no insert into the barcode's sample
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog row FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE, ruling BIO-PROBES items 5a and 5c. When a read joins two amplicons, the
// barcoded amplicon's own CS1 is lost and the CS2 ahead of it is damaged by an indel, the cut ran back to the earlier
// amplicon's CS1 and wrote both amplicons' sequence into the barcode's sample. On the probe sets chimera-m06-s1 and
// chimera-e015-s1 the base CLI wrote 13 and 6 such inserts, and in chimera-m06-s1 sample FLD0030's only genotype row was
// FLD0023's allele. The reads are in `Tests/Fixtures/ont/fluidigm-chimera`, whose README names their sources. The expected
// values come from each read's name and the probe's 12-mer labels, not from LGE.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class ONTFluidigmCrossedAmpliconCutTests: XCTestCase {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/ont/fluidigm-chimera", isDirectory: true)

    /// The length of every error-free insert of the 48 samples. A written insert longer than this by more than a few indels
    /// holds sequence from two amplicons.
    static let alleleLength = 195

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ont-fluidigm-crossed-cuts")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    /// The FASTQ records of a fixture file, with `keep` choosing reads by name.
    private func records(_ name: String, keep: (String) -> Bool = { _ in true }) throws -> [String] {
        let lines = try String(contentsOf: Self.fixtures.appendingPathComponent(name), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
        return stride(from: 0, to: lines.count - 3, by: 4).compactMap { index in
            keep(String(lines[index].dropFirst())) ? lines[index..<(index + 4)].joined(separator: "\n") + "\n" : nil
        }
    }

    /// The split of `reads` with the probe's sheet and the CLI's defaults, and each written sample's inserts with counts.
    private func split(
        _ reads: [String]
    ) async throws -> (result: ONTFluidigmAmpliconMaterializationResult, inserts: [String: [String: Int]]) {
        let input = root.appendingPathComponent("reads-\(UUID().uuidString).fastq")
        try reads.joined().write(to: input, atomically: true, encoding: .utf8)
        let result = try await ONTFluidigmAmpliconMaterializer().run(
            ONTFluidigmAmpliconMaterializationRequest(
                inputURL: input,
                barcodeDefinitionsURL: Self.fixtures.appendingPathComponent("sheet-asread.csv"),
                outputDirectory: root.appendingPathComponent("out-\(UUID().uuidString)", isDirectory: true),
                primerMismatches: 2, minimumInsertLength: 20, canonicalizeReverseComplements: false
            )
        )
        var inserts: [String: [String: Int]] = [:]
        for bundle in result.outputBundleURLs {
            let sample = bundle.deletingPathExtension().lastPathComponent
            let fastq = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
            for try await record in FASTQReader(validateSequence: false).records(from: fastq) {
                let size = record.identifier.split(separator: "=").last.flatMap { Int($0) } ?? 1
                inserts[sample, default: [:]][record.sequence, default: 0] += size
            }
        }
        return (result, inserts)
    }

    /// Item 5a. The 19 reads whose base cut ran across an earlier amplicon. Each is still assigned to its barcode's sample,
    /// and none writes an insert longer than an allele, so no sample gets another sample's allele from them.
    func testCutsAcrossAnEarlierAmpliconWriteNoLongInsert() async throws {
        let reads = try records("chimera-cuts.fastq")
        XCTAssertEqual(reads.count, 19, "13 reads of chimera-m06-s1 and 6 of chimera-e015-s1 (labels.tsv)")
        let run = try await split(reads)
        XCTAssertEqual(run.result.assignedReadCount, 19, "the barcode assignment does not change")
        let long = run.inserts.flatMap { sample, counts in
            counts.filter { $0.key.count > Self.alleleLength + 20 }.map { "\(sample) \($0.key.count)" }
        }
        XCTAssertEqual(long.count, 0, "inserts that hold two amplicons: \(long.sorted())")
        XCTAssertEqual(run.result.extractedReadCount, 0)
        XCTAssertEqual(run.result.crossedAmpliconReadCount, 19, "each read is set aside and counted")
        XCTAssertEqual(run.result.unextractedReadCount, 19)
    }

    /// Item 5c. The FLD0030 read of chimera-m06-s1 alone. It joins FLD0023's amplicon to FLD0030's, and FLD0030's barcode
    /// assigns it. The base wrote FLD0023's insert into FLD0030, which was that sample's only genotype row.
    func testTheFLD0030ReadOfChimeraM06GivesItsSampleNoInsert() async throws {
        let reads = try records("chimera-cuts.fastq") { $0 == "c88_FLD0023_++_FLD0030" }
        XCTAssertEqual(reads.count, 1)
        let run = try await split(reads)
        XCTAssertEqual(run.result.assignedReadCount, 1)
        XCTAssertNil(run.inserts["FLD0030"], "FLD0030 got an insert of \(run.inserts["FLD0030"]?.keys.map(\.count) ?? [])")
        XCTAssertEqual(run.result.crossedAmpliconReadCount, 1)
    }

    /// Item 5a's other half. The 21 single-molecule reads whose inserts come closest to a CS1 or rc(CS2) tag, within 5
    /// edits, each write their insert into the sample named in the read. A tag search that is too wide would lose them.
    func testSingleMoleculeReadsClosestToATagKeepEveryInsert() async throws {
        let reads = try records("single-closest.fastq")
        XCTAssertEqual(reads.count, 21)
        var expected: [String: Int] = [:]
        for read in reads {
            let name = read.dropFirst().prefix { $0 != "\n" }.split(separator: "_")
            expected[String(name[1]), default: 0] += 1
        }
        let run = try await split(reads)
        XCTAssertEqual(run.result.assignedReadCount, 21)
        XCTAssertEqual(run.result.extractedReadCount, 21, "every single-molecule read keeps its insert")
        XCTAssertEqual(run.result.crossedAmpliconReadCount, 0)
        XCTAssertEqual(run.inserts.mapValues { $0.values.reduce(0, +) }, expected)
        XCTAssertTrue(run.inserts.values.allSatisfy { $0.keys.allSatisfy { $0.count <= Self.alleleLength + 20 } })
    }

    /// FLDFIX review SF1: `holdsTag` is a bit-vector search (22-base tags) with
    /// a table for patterns past 64 bases. Both paths must agree with a plain
    /// edit-distance search on random patterns, with and without a planted
    /// copy holding up to five substitutions.
    func testHoldsTagAgreesWithAPlainEditDistanceSearch() {
        // Sellers: the fewest edits between `pattern` and any stretch of `text`, free ends in the text.
        func fewestEdits(_ pattern: [UInt8], _ text: [UInt8]) -> Int {
            var column = Array(0...pattern.count)
            var best = column[pattern.count]
            for byte in text {
                var diagonal = 0
                for row in 1...pattern.count {
                    let above = column[row]
                    column[row] = min(above + 1, column[row - 1] + 1, diagonal + (pattern[row - 1] == byte ? 0 : 1))
                    diagonal = above
                }
                best = min(best, column[pattern.count])
            }
            return best
        }
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
        let bases = Array("ACGT".utf8)
        for length in [22, 64, 65] {
            for _ in 0..<150 {
                let pattern = (0..<length).map { _ in bases[next() % 4] }
                var text = (0..<(40 + next() % 60)).map { _ in bases[next() % 4] }
                var copy = pattern
                for _ in 0..<(next() % 6) { copy[next() % copy.count] = bases[next() % 4] }
                if next() % 3 != 0 { text.insert(contentsOf: copy, at: next() % (text.count + 1)) }
                let distance = fewestEdits(pattern, text)
                for edits in 0...5 {
                    XCTAssertEqual(
                        ONTFluidigmAmpliconMaterializer.holdsTag(pattern, in: text[...], withinEdits: edits),
                        distance <= edits, "length \(length), edits \(edits), distance \(distance)")
                }
            }
        }
    }
}
