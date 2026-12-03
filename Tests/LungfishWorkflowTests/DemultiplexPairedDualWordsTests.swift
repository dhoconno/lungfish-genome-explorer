// DemultiplexPairedDualWordsTests.swift - The chance refusal of a dual definition whose barcodes sit in different mates
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane X1-13W, row DETECT-INLINE-DUAL (S2), ruling W2-X1-13 section 2 (c). A dual Custom Definition at Both
/// Ends needs both barcodes whole in one read, since Cutadapt reads an interleaved file as single reads. A library with i7
/// at the start of each first mate and i5 at the start of each second mate therefore places no read, and the chance refusal
/// listed four causes, none of them this one. The refusal now names the layout when the run searched pairs one read at a
/// time. The words change and no output does. This class runs no tool, and
/// ``DemultiplexPairedDualWordsConformanceTests`` runs Cutadapt on the same layouts.
final class DemultiplexPairedDualWordsTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemultiplexPairedDualWordsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    /// The sentence the refusal gains, with one leading space (rulings/W2-X1-13.md section 2 (c)).
    static let sentence = " The reads are in pairs, and each read is searched on its own, so a row with two barcodes matches "
        + "only a read that holds both. Demultiplex Barcodes cannot split a library whose second barcode sits at the start of "
        + "the second read of each pair."

    /// No em dash, semicolon or colon inside a sentence (`AffectedResultsTests.swift:107`).
    func assertProse(_ words: String, _ label: String) {
        XCTAssertFalse(words.contains("\u{2014}") || words.contains(";") || words.contains(":"), "\(label): \(words)")
    }

    /// The words with and without `pairedReadsSearchedApart`. The sentence stands right after the four causes and before the
    /// words of the secondary form and the distance, and the causes and steps are those of `DemultiplexDistanceWordsTests`
    /// and `DemultiplexDualFormTests+Words`, which stay green. At the base the case has no such label, so this test does not
    /// build there.
    func testTheRefusalGainsTheSentenceOnlyWhenTheFlagIsTrue() throws {
        let with = try XCTUnwrap(DemultiplexError.noBarcodeAboveChance(
            kitName: "K", engine: .cutadapt, location: .bothEnds, pairedReadsSearchedApart: true
        ).errorDescription)
        let without = try XCTUnwrap(DemultiplexError.noBarcodeAboveChance(
            kitName: "K", engine: .cutadapt, location: .bothEnds, pairedReadsSearchedApart: false
        ).errorDescription)
        let causes = DemultiplexDistanceWordsTests.causes, steps = DemultiplexDistanceWordsTests.steps
        XCTAssertEqual(with, causes + Self.sentence + DemultiplexDistanceWordsTests.bothEnds + steps)
        XCTAssertEqual(without, causes + DemultiplexDistanceWordsTests.bothEnds + steps)
        assertProse(with, "with the sentence")
        let both = try XCTUnwrap(DemultiplexError.noBarcodeAboveChance(
            kitName: "K", readsSecondaryBothWays: true, engine: .cutadapt, location: .bothEnds, pairedReadsSearchedApart: true
        ).errorDescription)
        XCTAssertTrue(both.contains("to stand above chance." + Self.sentence + " The run looked for the secondary sequence"), both)
        XCTAssertEqual(
            DemultiplexError.noBarcodeAboveChance(kitName: "K").errorDescription, causes + steps,
            "the flag defaults to false, so every other route keeps its words"
        )
    }

    /// The words of the floor's refusal of a custom definition with no read in any row, as `DemultiplexDistanceWordsTests`
    /// calls it, for a run whose reads are `paired` or not and whose engine is `engine`. No tool runs.
    func floorRefusal(paired: Bool, engine: DemultiplexEngine?, dual: Bool = true) async throws -> String {
        let csv = dir.appendingPathComponent("K-\(UUID().uuidString).csv")
        try (dual ? "id,i7_sequence,i5_sequence\nX-1,TGGGCGAA,AGGAGTTA\nX-5,TGGGCGAA,GTAAGGAG\n"
             : "id,sequence\nX-1,TGGGCGAA\nX-5,GTAAGGAG\n").write(to: csv, atomically: true, encoding: .utf8)
        let kit = try BarcodeKitRegistry.loadCustomKit(from: csv, name: "K")
        XCTAssertEqual(kit.isDualIndexed, dual)
        let adapters = dir.appendingPathComponent("adapters-\(UUID().uuidString).fasta")
        try (dual ? ">X-1\n^TGGGCGAA...TAACTCCT$\n>X-5\n^TGGGCGAA...CTCCTTAC$\n" : ">X-1\n^TGGGCGAA\n>X-5\n^GTAAGGAG\n")
            .write(to: adapters, atomically: true, encoding: .utf8)
        let config = DemultiplexConfig(
            inputURL: dir.appendingPathComponent("in.fastq"), barcodeKit: kit, outputDirectory: dir.appendingPathComponent("out"),
            barcodeLocation: dual ? .bothEnds : .fivePrime, errorRate: 0, maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0,
            trimBarcodes: true, threads: 1, engine: engine
        )
        do {
            _ = try await DemultiplexingPipeline().requireBarcodesAboveChance(
                config: config, adapterFASTA: adapters, counts: ["X-1": 0, "X-5": 0], readsSearched: 40, unassigned: 40,
                paired: paired, unassignedReadsURL: nil
            )
            XCTFail("the floor refused nothing")
            return ""
        } catch let error as DemultiplexError {
            return error.errorDescription ?? ""
        }
    }

    /// The run that searched pairs one read at a time, with a dual definition, is told the layout. A Read Names run, a run
    /// of single reads and a single-index definition get the words they had (the rule of the distance words, which a Read
    /// Names run never gets).
    func testTheFloorNamesPairedReadsOnlyForADualDefinitionSearchedOnTheReadBases() async throws {
        for engine in [DemultiplexEngine.cutadapt, nil] {
            let words = try await floorRefusal(paired: true, engine: engine)
            XCTAssertTrue(
                words.contains("to stand above chance." + Self.sentence + " If your barcodes sit some bases in"),
                "paired, engine \(String(describing: engine)): \(words)"
            )
            assertProse(words, "paired")
        }
        let plain = "to stand above chance. If your barcodes sit some bases in"
        let single = try await floorRefusal(paired: false, engine: .cutadapt)
        XCTAssertFalse(single.contains("The reads are in pairs"), "single reads: \(single)")
        XCTAssertTrue(single.contains(plain), single)
        let names = try await floorRefusal(paired: true, engine: .headerIndex)
        XCTAssertFalse(names.contains("The reads are in pairs"), "Read Names run: \(names)")
        let oneIndex = try await floorRefusal(paired: true, engine: .cutadapt, dual: false)
        XCTAssertFalse(oneIndex.contains("The reads are in pairs"), "single-index definition: \(oneIndex)")
    }

    /// A run that chose the form of its secondary sequences gets the refusal again with the form words
    /// (`DemultiplexingPipeline+DualForm.swift:193-198`), and the rethrow keeps the pair sentence.
    func testTheRethrowOfAChosenFormKeepsThePairSentence() async throws {
        let csv = dir.appendingPathComponent("K-form.csv")
        try "id,i7_sequence,i5_sequence\nX-1,TGGGCGAA,AGGAGTTA\nX-5,TGGGCGAA,GTAAGGAG\n"
            .write(to: csv, atomically: true, encoding: .utf8)
        let kit = try BarcodeKitRegistry.loadCustomKit(from: csv, name: "K")
        let adapters = dir.appendingPathComponent("adapters-form.fasta")
        try ">X-1\n^TGGGCGAA...TAACTCCT$\n>X-5\n^TGGGCGAA...CTCCTTAC$\n".write(to: adapters, atomically: true, encoding: .utf8)
        let config = DemultiplexConfig(
            inputURL: dir.appendingPathComponent("in.fastq"), barcodeKit: kit, outputDirectory: dir.appendingPathComponent("out"),
            barcodeLocation: .bothEnds, errorRate: 0, maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0,
            trimBarcodes: true, threads: 1, engine: .cutadapt
        )
        let carried = DemultiplexingPipeline.SecondaryFormChoice(
            form: .reverseComplemented, readsRead: 40, asWritten: 0, reverseComplemented: 8, disputed: 0, rowsCarrying: 2
        )
        do {
            _ = try await DemultiplexingPipeline().requireBarcodesAboveChance(
                config: config, adapterFASTA: adapters, counts: ["X-1": 0, "X-5": 0], readsSearched: 40, unassigned: 40,
                paired: true, unassignedReadsURL: nil, secondaryForm: carried
            )
            XCTFail("the floor refused nothing")
        } catch DemultiplexError.noBarcodeAboveChance(_, let readsSecondaryBothWays, _, _, let pairedReadsSearchedApart) {
            XCTAssertTrue(readsSecondaryBothWays, "the rethrow did not run")
            XCTAssertTrue(pairedReadsSearchedApart, "the rethrow dropped the pair flag")
        }
    }
}

/// The runs of the same lane, with Cutadapt on the layouts of `lanes/X1-13/evidence/p2_make.py`. Forty pairs, not six, since
/// at six the control of single reads refuses too and the count cannot be told from the layout (`p2.log:155-165`).
final class DemultiplexPairedDualWordsConformanceTests: XCTestCase {
    var project: URL!
    var dir: URL!

    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemultiplexPairedDualWordsConformanceTests-\(UUID().uuidString).lungfish", isDirectory: true)
        dir = project.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let project { try? FileManager.default.removeItem(at: project) }
    }

    typealias Read = (name: String, sequence: String)

    /// N701/S502 and N702/S503 as the definition `S1,ATTACTCG,TATAGCCT,S1` and `S2,TCCGGAGA,ATAGAGGC,S2`.
    static let samples: [(name: String, i7: String, i5: String)] = [("S1", "ATTACTCG", "TATAGCCT"), ("S2", "TCCGGAGA", "ATAGAGGC")]

    /// Bases from the seed 20261130, so every run reads the same files.
    struct SeededBases {
        var state: UInt64 = 20_261_130
        mutating func next(_ count: Int) -> String {
            String((0..<count).map { _ -> Character in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Array("ACGT")[Int((state >> 33) % 4)]
            })
        }
    }

    /// 40 interleaved pairs, 20 of each sample. The first mate is i7 and 92 random bases, the second is i5 and 92 random bases.
    static func pairs() -> [Read] {
        var bases = SeededBases()
        var reads: [Read] = []
        for index in 0..<40 {
            let sample = samples[index % 2]
            let stem = "M01234:77:000000000-ABCDE:1:1101:15589:\(1000 + index)"
            reads.append(("\(stem) 1:N:0:1", sample.i7 + bases.next(92)))
            reads.append(("\(stem) 2:N:0:1", sample.i5 + bases.next(92)))
        }
        return reads
    }

    /// 40 single reads that hold both barcodes, i7 first and the reverse complement of i5 last, 20 of each sample.
    static func singles() -> [Read] {
        var bases = SeededBases()
        return (0..<40).map { index in
            let sample = samples[index % 2]
            return ("ctrl\(index)_\(sample.name)", sample.i7 + bases.next(84) + PlatformAdapters.reverseComplement(sample.i5))
        }
    }

    func write(_ reads: [Read], interleaved: Bool) throws -> URL {
        let url = dir.appendingPathComponent("reads-\(UUID().uuidString).fastq")
        try reads.map { "@\($0.name)\n\($0.sequence)\n+\n\(String(repeating: "I", count: $0.sequence.count))\n" }.joined()
            .write(to: url, atomically: true, encoding: .utf8)
        if interleaved {
            FASTQMetadataStore.save(
                PersistedFASTQMetadata(ingestion: IngestionMetadata(
                    isClumpified: false, isCompressed: false, pairingMode: .interleaved, originalFilenames: [url.lastPathComponent]
                )),
                for: url
            )
        }
        return url
    }

    /// The definition as the command loads a Custom Definition file with a header of named columns.
    func kit() throws -> BarcodeKitDefinition {
        let csv = dir.appendingPathComponent("dual.csv")
        try ("id,sequence,secondary_sequence,sample_name\n" + Self.samples.map { "\($0.name),\($0.i7),\($0.i5),\($0.name)\n" }.joined())
            .write(to: csv, atomically: true, encoding: .utf8)
        let kit = try BarcodeKitRegistry.loadCustomKit(from: csv, name: "dual")
        XCTAssertTrue(kit.isDualIndexed)
        return kit
    }

    struct Attempt {
        let result: DemultiplexResult?
        let error: DemultiplexError?
        let output: URL
        /// Whether the output folder holds a sample bundle after the run.
        var published: Bool {
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: output.path)) ?? []
            return contents.contains { $0.hasSuffix(".\(FASTQBundle.directoryExtension)") }
        }
    }

    /// A run with the command's defaults, Both Ends, error rate 0.15 and distance 0, that gives its result or its refusal.
    func attempt(_ input: URL) async throws -> Attempt {
        let output = dir.appendingPathComponent("demux-\(UUID().uuidString)", isDirectory: true)
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: try kit(), outputDirectory: output, barcodeLocation: .bothEnds, errorRate: 0.15,
            maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0, trimBarcodes: true, threads: 1, engine: .cutadapt
        )
        do {
            return Attempt(result: try await DemultiplexingPipeline().run(config: config, progress: { _, _ in }), error: nil, output: output)
        } catch let error as DemultiplexError {
            return Attempt(result: nil, error: error, output: output)
        }
    }

    /// The reads each sample of a run holds.
    func placed(_ result: DemultiplexResult, in output: URL) async throws -> [String: Int] {
        var counts: [String: Int] = [:]
        for barcode in result.manifest.barcodes {
            let bundle = output.appendingPathComponent(barcode.bundleRelativePath, isDirectory: true)
            let fastq = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle), barcode.barcodeID)
            for try await _ in FASTQReader(validateSequence: false).records(from: fastq) { counts[barcode.barcodeID, default: 0] += 1 }
        }
        return counts
    }

    /// 40 interleaved pairs, i7 at the start of each first mate and i5 at the start of each second mate. No read holds
    /// both barcodes of a row, so the run refuses, makes no sample file, and its words say why. Red at the base, whose
    /// words held four causes and none of them this one.
    func testPairsWithEachBarcodeInItsOwnMateRefuseAndTheWordsSayWhy() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        let attempt = try await attempt(try write(Self.pairs(), interleaved: true))
        XCTAssertNil(attempt.result, "the run placed reads: \(String(describing: attempt.result?.manifest.barcodes.map(\.barcodeID)))")
        let error = try XCTUnwrap(attempt.error)
        guard case .noBarcodeAboveChance = error else { return XCTFail("\(error)") }
        let words = try XCTUnwrap(error.errorDescription)
        XCTAssertTrue(
            words.contains("to stand above chance." + DemultiplexPairedDualWordsTests.sentence + " If your barcodes sit some bases in"),
            words
        )
        XCTAssertFalse(words.contains("\u{2014}") || words.contains(";") || words.contains(":"), words)
        XCTAssertFalse(attempt.published, "the refusal made a sample file")
    }

    /// The control: 40 single reads that hold both barcodes in one read route 20 and 20 with no refusal and no change.
    func testSingleReadsThatHoldBothBarcodesStillRouteTwentyAndTwenty() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        let attempt = try await attempt(try write(Self.singles(), interleaved: false))
        XCTAssertNil(attempt.error, "\(String(describing: attempt.error?.errorDescription))")
        let result = try XCTUnwrap(attempt.result)
        let counts = try await placed(result, in: attempt.output)
        XCTAssertEqual(counts["S1"], 20, "\(counts)")
        XCTAssertEqual(counts["S2"], 20, "\(counts)")
        XCTAssertEqual(result.manifest.unassigned.readCount, 0)
    }

    /// The negative: the 40 first mates alone, as a single-end file, refuse as before, with no word about pairs.
    func testTheFirstMatesAloneRefuseWithoutTheSentence() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        let firstMates = Self.pairs().enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        XCTAssertEqual(firstMates.count, 40)
        let attempt = try await attempt(try write(firstMates, interleaved: false))
        XCTAssertNil(attempt.result)
        let error = try XCTUnwrap(attempt.error)
        guard case .noBarcodeAboveChance = error else { return XCTFail("\(error)") }
        let words = try XCTUnwrap(error.errorDescription)
        XCTAssertTrue(words.contains("to stand above chance. If your barcodes sit some bases in"), words)
        XCTAssertFalse(words.contains("The reads are in pairs"), words)
    }
}
