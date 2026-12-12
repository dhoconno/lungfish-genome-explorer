// ONTFluidigmRoutePinTests.swift - Pins on the barcode matching of the ONT Fluidigm route, and its chimera insert
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane FLD, ruling FLD-BIO. The MHC team has run `lungfish-cli fastq ont-fluidigm-samples` for months, and BIO
// found its matching holds: the barcode is matched exactly, only in the 8 bases after the first rc(CS2), on the read and then
// on its reverse complement (sections 1a to 1e). Pins 1 to 6 of section 1f keep that matching as it is, so a later change
// to it fails here. The last test is the S1 of section 1g: a read that joined two reverse-strand amplicons took its barcode
// from one amplicon and wrote the other's insert, 10 of 10 reads with the shipped CLI.
//
// The reads are built as the ruling's `chim0.py` builds them: `top(s) = PE1 + CS1 + insert + rc(CS2) + barcode + rc(PE2)`,
// with the barcode as LGE lists it, `bottom(s)` its reverse complement, and a joined read `ONT + one + other + rc(ONT)`. The
// requests take the CLI's defaults: 2 primer mismatches, inserts of 20 bases or more, no reverse complement canonicalizing.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class ONTFluidigmRoutePinTests: XCTestCase {
    static let pe1 = "AATGATACGGCGACCACCGAGATCT"
    static let cs1 = ONTFluidigmAmpliconMaterializer.defaultForwardPrimer
    static let cs2 = ONTFluidigmAmpliconMaterializer.defaultReversePrimer
    static let pe2 = "CAAGCAGAAGACGGCATACGAGAT"
    static let ont = "AATGTACTTCGTTCAGTTACGTATTGCT"

    /// FLD0001 to FLD0048 as LGE lists them, the 48-plex of the ruling.
    static let listed: [(sample: String, barcode: String)] =
        BarcodeKitRegistry.fluidigmAccessArray.barcodes.prefix(48).map { ($0.id, $0.i7Sequence) }

    static func reverseComplement(_ sequence: String) -> String {
        let table: [Character: Character] = ["A": "T", "C": "G", "G": "C", "T": "A"]
        return String(sequence.reversed().map { table[$0] ?? "N" })
    }

    /// 195 seeded random bases, the insert of sample `index`.
    static func insert(_ index: Int) -> String {
        var state = UInt64(index + 1) &* 0x9E37_79B9_7F4A_7C15
        let letters = Array("ACGT")
        return String((0..<195).map { _ -> Character in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return letters[Int((state >> 33) % 4)]
        })
    }

    /// The CS1-first strand of sample `index`'s amplicon. `anchor` replaces rc(CS2), `spacer` sits between it and the barcode,
    /// and `barcode` replaces the listed value. `cs1Tag` replaces CS1 and `insert` the sample's insert.
    static func top(
        _ index: Int, anchor: String? = nil, spacer: String = "", barcode: String? = nil, cs1Tag: String? = nil,
        insert: String? = nil
    ) -> String {
        pe1 + (cs1Tag ?? cs1) + (insert ?? Self.insert(index)) + (anchor ?? reverseComplement(cs2)) + spacer
            + (barcode ?? listed[index].barcode) + reverseComplement(pe2)
    }

    static func bottom(_ index: Int) -> String { reverseComplement(top(index)) }

    /// One read that joined two amplicons, between the ONT adapter and its reverse complement.
    static func joined(_ first: String, _ second: String) -> String { ont + first + second + reverseComplement(ont) }

    /// `sequence` with the base at `offset` changed, A to C, C to A, G to T and T to G.
    static func substituted(_ sequence: String, at offsets: [Int]) -> String {
        var bases = Array(sequence)
        let swap: [Character: Character] = ["A": "C", "C": "A", "G": "T", "T": "G"]
        for offset in offsets { bases[offset] = swap[bases[offset]] ?? "N" }
        return String(bases)
    }

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ont-fluidigm-route-pins")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    /// The run of `reads` with `sheet`, and each written sample's inserts with their read counts.
    private func split(
        _ reads: [String], sheet: [(sample: String, barcode: String)] = listed
    ) async throws -> (result: ONTFluidigmAmpliconMaterializationResult, inserts: [String: [String: Int]]) {
        let input = root.appendingPathComponent("reads-\(UUID().uuidString).fastq")
        try reads.enumerated().map { "@r\($0.offset)\n\($0.element)\n+\n\(String(repeating: "5", count: $0.element.count))\n" }
            .joined().write(to: input, atomically: true, encoding: .utf8)
        let sheetURL = root.appendingPathComponent("sheet-\(UUID().uuidString).csv")
        try (["sample,barcode"] + sheet.map { "\($0.sample),\($0.barcode)" }).joined(separator: "\n")
            .appending("\n").write(to: sheetURL, atomically: true, encoding: .utf8)
        let output = root.appendingPathComponent("out-\(UUID().uuidString)", isDirectory: true)
        let result = try await ONTFluidigmAmpliconMaterializer().run(
            ONTFluidigmAmpliconMaterializationRequest(
                inputURL: input, barcodeDefinitionsURL: sheetURL, outputDirectory: output,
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

    private func sample(_ index: Int) -> String { Self.listed[index].sample }

    // MARK: - Pins of section 1f, green at the base

    /// Pin 1. A CS1-first read with the barcode as listed after rc(CS2), and its reverse complement, go to that sample.
    func testPin1ListedBarcodeAfterCS2GoesToItsSampleOnBothStrands() async throws {
        let run = try await split([Self.top(0), Self.bottom(0)])
        XCTAssertEqual(sample(0), "FLD0001")
        XCTAssertEqual(run.result.assignedReadCount, 2)
        XCTAssertEqual(run.inserts, [sample(0): [Self.insert(0): 2]])
    }

    /// Pin 2. A sheet that holds the reverse complement of the listed value assigns the read to no sample.
    func testPin2SheetOfTheReverseComplementAssignsNoSample() async throws {
        let run = try await split([Self.top(0)], sheet: [(sample(0), Self.reverseComplement(Self.listed[0].barcode))])
        XCTAssertEqual(run.result.inputReadCount, 1)
        XCTAssertEqual(run.result.assignedReadCount, 0)
        XCTAssertEqual(run.result.outputBundleURLs, [])
    }

    /// Pin 3. One substitution in the barcode leaves the read unassigned, with no rescue by the nearest barcode.
    func testPin3OneSubstitutionInTheBarcodeLeavesTheReadUnassigned() async throws {
        let damaged = Self.substituted(Self.listed[0].barcode, at: [4])
        XCTAssertFalse(Self.listed.contains { $0.barcode == damaged || Self.reverseComplement($0.barcode) == damaged })
        let run = try await split([Self.top(0, barcode: damaged)])
        XCTAssertEqual(run.result.assignedReadCount, 0)
        XCTAssertEqual(run.result.outputBundleURLs, [])
    }

    /// Pin 4. A barcode that starts 7 bases after rc(CS2) is assigned, and one that starts 8 bases after it is not.
    func testPin4BarcodeSevenBasesAfterCS2IsAssignedAndEightIsNot() async throws {
        let seven = try await split([Self.top(0, spacer: "ACGTACG")])
        XCTAssertEqual(seven.result.assignedReadCount, 1)
        XCTAssertEqual(seven.inserts, [sample(0): [Self.insert(0): 1]])
        let eight = try await split([Self.top(0, spacer: "ACGTACGT")])
        XCTAssertEqual(eight.result.assignedReadCount, 0)
        XCTAssertEqual(eight.result.outputBundleURLs, [])
    }

    /// Pin 5. rc(CS2) with 2 substitutions anchors the barcode, with 3 it does not, and a 1-base deletion in its middle does not.
    func testPin5AnchorTakesTwoSubstitutionsButNotThreeOrADeletion() async throws {
        let anchor = Self.reverseComplement(Self.cs2)
        let two = try await split([Self.top(0, anchor: Self.substituted(anchor, at: [3, 17]))])
        XCTAssertEqual(two.result.assignedReadCount, 1)
        XCTAssertEqual(two.inserts, [sample(0): [Self.insert(0): 1]])
        let three = try await split([Self.top(0, anchor: Self.substituted(anchor, at: [3, 10, 17]))])
        XCTAssertEqual(three.result.assignedReadCount, 0)
        var deleted = Array(anchor)
        deleted.remove(at: anchor.count / 2)
        let deletion = try await split([Self.top(0, anchor: String(deleted))])
        XCTAssertEqual(deletion.result.assignedReadCount, 0)
        XCTAssertEqual(deletion.result.outputBundleURLs, [])
    }

    /// Pin 6. Error-free joined reads: top(A)+top(B) and top(A)+bottom(B) go to A with A's insert, and bottom(A)+top(B) goes
    /// to B with B's insert (section 1g). bottom(A)+bottom(B) is the S1 below, so it is not pinned here.
    func testPin6JoinedReadsWithATopStrandAmpliconGoToTheFirstBarcodedOneWithItsInsert() async throws {
        let run = try await split([
            Self.joined(Self.top(0), Self.top(1)),
            Self.joined(Self.top(2), Self.bottom(3)),
            Self.joined(Self.bottom(4), Self.top(5)),
        ])
        XCTAssertEqual(run.result.assignedReadCount, 3)
        XCTAssertEqual(run.inserts, [
            sample(0): [Self.insert(0): 1],
            sample(2): [Self.insert(2): 1],
            sample(5): [Self.insert(5): 1],
        ])
    }

    // MARK: - The S1 of section 1g

    /// 10 error-free reads `rc(top(S6)) + rc(top(S7))`. The barcode is S7's, the first rc(CS2) of the reverse complement, and
    /// the base cut S6's insert, the first on the read as given, so S7's bundle held S6's insert in 10 of 10 reads. The insert
    /// must be cut beside the barcode that assigned the read.
    func testJoinedReverseStrandAmpliconsWriteTheInsertBesideTheBarcode() async throws {
        let reads = Array(repeating: Self.joined(Self.bottom(6), Self.bottom(7)), count: 10)
        let run = try await split(reads)
        XCTAssertEqual(run.result.assignedReadCount, 10)
        XCTAssertEqual(run.inserts.keys.sorted(), [sample(7)], "the barcode is S7's")
        XCTAssertEqual(run.inserts[sample(7)], [Self.insert(7): 10], "S7's bundle must hold S7's insert, not S6's")
        XCTAssertEqual(run.result.joinedAmpliconReadCount, 10, "the summary counts the joined reads")
    }

    /// The count of joined reads takes every joined shape and no read of one amplicon.
    func testJoinedReadCountTakesEveryJoinedShapeAndNoSingleAmplicon() async throws {
        let joined = try await split([
            Self.joined(Self.top(0), Self.top(1)), Self.joined(Self.top(2), Self.bottom(3)),
            Self.joined(Self.bottom(4), Self.top(5)), Self.joined(Self.bottom(6), Self.bottom(7)),
        ])
        XCTAssertEqual(joined.result.joinedAmpliconReadCount, 4)
        let single = try await split([Self.top(0), Self.bottom(1), Self.ont + Self.top(2) + Self.reverseComplement(Self.ont)])
        XCTAssertEqual(single.result.assignedReadCount, 3)
        XCTAssertEqual(single.result.joinedAmpliconReadCount, 0)
    }

    // MARK: - Fix-first round (review FLD-2nd): the cut takes the matcher's strand and rc(CS2)

    /// Joins of three and four amplicons. Error-free, each writes the insert beside the barcode that assigned it. The last read
    /// is the double-damage residual (review FLD-3rd item 3): the barcoded third amplicon's CS1 has 3 substitutions, and the
    /// first amplicon's CS2 has 5, past the 3-mismatch bound of round 4, so the nearest CS1 ahead is the first amplicon's. The
    /// cut once wrote the first amplicon's sequence, through the reverse-strand amplicon between, under the third's barcode.
    /// The cut holds the third amplicon's CS1 within 3 edits, so the read is now set aside and counted, with no insert
    /// (FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE, ruling BIO-PROBES 5a). With the first CS2 at 3 substitutions the bound sees it,
    /// and the read writes nothing.
    func testJoinsOfThreeOrMoreAmpliconsWriteOnlyTheInsertBesideTheAssigningBarcode() async throws {
        let anchor = Self.reverseComplement(Self.cs2)
        let clean = try await split([
            Self.joined(Self.bottom(0), Self.bottom(1) + Self.bottom(2)),
            Self.joined(Self.top(3), Self.bottom(4) + Self.top(5)),
            Self.joined(Self.bottom(6) + Self.top(7), Self.bottom(8) + Self.top(9)),
        ])
        XCTAssertEqual(clean.inserts, [
            sample(2): [Self.insert(2): 1], sample(3): [Self.insert(3): 1], sample(7): [Self.insert(7): 1],
        ])
        XCTAssertEqual(clean.result.joinedAmpliconReadCount, 3)
        let bounded = try await split([Self.joined(
            Self.top(10, anchor: Self.substituted(anchor, at: [3, 10, 17])) + Self.bottom(11),
            Self.top(12, cs1Tag: Self.substituted(Self.cs1, at: [3, 10, 17]))
        )])
        XCTAssertEqual(bounded.result.assignedReadCount, 1)
        XCTAssertEqual(bounded.inserts, [:], "the bound stops at the first CS2 with 3 substitutions")
        let damaged = try await split([Self.joined(
            Self.top(10, anchor: Self.substituted(anchor, at: [1, 5, 10, 15, 20])) + Self.bottom(11),
            Self.top(12, cs1Tag: Self.substituted(Self.cs1, at: [3, 10, 17]))
        )])
        XCTAssertEqual(damaged.result.assignedReadCount, 1)
        XCTAssertEqual(damaged.inserts, [:], "the residual cut runs across two amplicons and writes nothing")
        XCTAssertEqual(damaged.result.crossedAmpliconReadCount, 1, "the residual read is set aside and counted")
        XCTAssertEqual(damaged.result.joinedAmpliconReadCount, 0, "a read set aside is not a written join")
        XCTAssertEqual(bounded.result.crossedAmpliconReadCount, 0, "the bound leaves no cut to set aside")
    }

    /// Repeated barcodes and a tie. X sits after both amplicons' rc(CS2). After the first, Y follows 3 bases into X, so the
    /// matcher finds two barcodes there and goes on to the reverse complement, where it takes X after the second amplicon's
    /// rc(CS2). The insert must be the second amplicon's, the one the matcher took X from.
    func testATieGoesOnToTheReverseComplementAndTheInsertFollowsTheMatcher() async throws {
        let x = "AAAACCCCGG", y = "ACCCCGGTTA"
        let read = Self.joined(Self.top(0, barcode: x + "TTA"), Self.reverseComplement(Self.top(1, barcode: x)))
        let run = try await split([read], sheet: [("X", x), ("Y", y)])
        XCTAssertEqual(run.result.assignedReadCount, 1)
        XCTAssertEqual(run.inserts, ["X": [Self.insert(1): 1]])
    }

    /// Single reads on both strands whose insert holds a CS1 copy with 2 substitutions are never cut at the copy. Until
    /// FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE they kept the whole insert. A CS1 within 3 edits inside a cut is the shape of a
    /// cut across an earlier amplicon (the probe's cuts hold one within 1 or 2), so both reads are now set aside and counted
    /// rather than written (ruling BIO-PROBES 5a). No insert of the five single-molecule sets holds such a copy.
    func testAnInternalCS1LikeCopyDoesNotShortenTheInsertOnEitherStrand() async throws {
        let insert = String(Self.insert(0).prefix(80)) + Self.substituted(Self.cs1, at: [5, 15]) + Self.insert(0).dropFirst(80)
        let run = try await split([Self.top(0, insert: insert), Self.reverseComplement(Self.top(0, insert: insert))])
        XCTAssertEqual(run.inserts, [:], "no shortened insert and no insert that holds a CS1 copy")
        XCTAssertEqual(run.result.crossedAmpliconReadCount, 2)
        XCTAssertEqual(run.result.joinedAmpliconReadCount, 0)
    }

    /// Round 3 (review FLD-3rd item 1). Two forward amplicons, the first with a CS2 tag of 3 substitutions, so the barcode after
    /// the second wins. The insert must end at the carried rc(CS2) and start at the CS1 nearest ahead of it, the second
    /// amplicon's, not the first amplicon's CS1 with everything up to the second rc(CS2).
    func testTheSecondOfTwoForwardAmpliconsWritesItsOwnInsert() async throws {
        let anchor = Self.reverseComplement(Self.cs2)
        let run = try await split([Self.joined(Self.top(13, anchor: Self.substituted(anchor, at: [3, 10, 17])), Self.top(14))])
        XCTAssertEqual(run.result.assignedReadCount, 1)
        XCTAssertEqual(run.inserts, [sample(14): [Self.insert(14): 1]])
    }

    /// Round 4 (review FLD-4th). Two forward amplicons, the second's CS1 with 1 substitution and the first's CS1 exact. With both
    /// CS2 tags intact the matcher anchors on the first rc(CS2) only, so the second cannot win: the first wins with its own
    /// insert. The second wins when the first CS2 is too damaged to anchor (3 substitutions). Then the exact-first CS1 search must
    /// stop at that damaged CS2 and not run on to the first amplicon's exact CS1.
    func testAnExactCS1BeforeAnEarlierCS2DoesNotBeatTheWinnersOwnCS1WithAMismatch() async throws {
        let cs1WithAMismatch = Self.substituted(Self.cs1, at: [10])
        let intact = try await split([Self.joined(Self.top(15), Self.top(16, cs1Tag: cs1WithAMismatch))])
        XCTAssertEqual(intact.inserts, [sample(15): [Self.insert(15): 1]], "with both CS2 intact the first amplicon wins")
        let damagedCS2 = Self.substituted(Self.reverseComplement(Self.cs2), at: [3, 10, 17])
        let damaged = try await split([Self.joined(Self.top(15, anchor: damagedCS2), Self.top(16, cs1Tag: cs1WithAMismatch))])
        XCTAssertEqual(damaged.inserts, [sample(16): [Self.insert(16): 1]])
    }

    /// Round 3 (review FLD-3rd item 2). A single amplicon on each strand whose insert holds a reverse complement of CS1 with 2
    /// substitutions keeps its whole insert. The opposite orientation plays no part in choosing the CS1.
    func testAnInternalReverseComplementCS1LikeCopyKeepsTheWholeInsert() async throws {
        let copy = Self.substituted(Self.reverseComplement(Self.cs1), at: [5, 15])
        let insert = String(Self.insert(2).prefix(80)) + copy + Self.insert(2).dropFirst(80)
        let run = try await split([Self.top(2, insert: insert), Self.reverseComplement(Self.top(2, insert: insert))])
        XCTAssertEqual(run.inserts, [sample(2): [insert: 2]])
    }

    /// A single read whose insert holds a CS2 copy with 2 substitutions keeps its insert and is not called joined.
    func testAnInternalCS2LikeCopyKeepsTheInsertAndIsNotCalledJoined() async throws {
        let insert = String(Self.insert(1).prefix(80)) + Self.substituted(Self.cs2, at: [5, 15]) + Self.insert(1).dropFirst(80)
        let run = try await split([Self.top(1, insert: insert), Self.reverseComplement(Self.top(1, insert: insert))])
        XCTAssertEqual(run.inserts, [sample(1): [insert: 2]])
        XCTAssertEqual(run.result.joinedAmpliconReadCount, 0)
    }
}
