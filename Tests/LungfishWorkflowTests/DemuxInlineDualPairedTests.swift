// DemuxInlineDualPairedTests.swift - A custom dual key whose second barcode sits at the start of read 2
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// DETECT-INLINE-DUAL (S2), ruling R-DUAL items 5 to 9, lane C-DUAL-RUN. This class runs no tool: the words of a refusal for
/// pairs searched one read at a time. ``DemuxInlineDualPairedConformanceTests`` runs the managed Cutadapt on P-DUAL's shape.
final class DemuxInlineDualPairedTests: XCTestCase {
    /// The try-next sentence of R-DUAL section B, with the sentence it follows.
    static let tryNext = "This search cannot split a library whose second barcode sits at the start of the second read of each pair. "
        + "To split it, use a Custom Definition at Both Ends with no sample sheet and Distance 0, or split the pairs with "
        + "Cutadapt outside Lungfish (-g, -G and --pair-adapters) and import each sample."
    static let distance = "If your barcodes sit some bases in"

    /// Pairs searched one read at a time keep the refusal, lose the Distance sentence and gain the try-next sentence. Every
    /// other run keeps its words. Red at the base, whose words held the Distance sentence and no try-next sentence.
    func testThePairedRefusalNamesTheSearchThatSplitsItAndNoDistance() throws {
        for location in [BarcodeLocation.bothEnds, .fivePrime, .threePrime] {
            let words = try XCTUnwrap(DemultiplexError.noBarcodeAboveChance(
                kitName: "K", engine: .cutadapt, location: location, pairedReadsSearchedApart: true
            ).errorDescription)
            XCTAssertTrue(words.contains(Self.tryNext), words)
            XCTAssertFalse(words.contains(Self.distance), words)
            XCTAssertFalse(words.contains("\u{2014}") || words.contains(";") || words.contains(":"), words)
            XCTAssertTrue(words.hasSuffix(" Choose the kit the library was made with, check the barcode sequences and the end of the read you chose for a Custom Definition, or import this file as one sample."), words)
        }
        let single = try XCTUnwrap(DemultiplexError.noBarcodeAboveChance(
            kitName: "K", engine: .cutadapt, location: .bothEnds, pairedReadsSearchedApart: false
        ).errorDescription)
        XCTAssertTrue(single.contains(Self.distance), single)
        XCTAssertFalse(single.contains("To split it"), single)
    }
}

/// The runs of R-DUAL section C with the managed Cutadapt, on P-DUAL's shape (`SCR/scratch/P-DUAL/gen.py`): rows A and B,
/// barcode 1 at the start of read 1 and barcode 2 at the start of read 2, 100 pairs each, 1,000 barcode-free pairs and 20
/// each of hopAB, half1A and half2B, from a fixed seed. Each read's name carries its label. Red at the base, which refused
/// every run with `noBarcodeAboveChance` and wrote no file.
final class DemuxInlineDualPairedConformanceTests: XCTestCase {
    var project: URL!
    var dir: URL!

    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemuxInlineDualPairedConformanceTests-\(UUID().uuidString).lungfish", isDirectory: true)
        dir = project.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let project { try? FileManager.default.removeItem(at: project) }
    }

    static let rows: [(name: String, first: String, second: String)] = [
        ("A", "ACGATCGTAG", "GATCGATTCA"), ("B", "TGCTAGCATC", "CTAGCTAAGT"),
    ]

    struct Seeded {
        var state: UInt64 = 20_261_206
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        mutating func bases(_ count: Int) -> String { String((0..<count).map { _ in Array("ACGT")[next(4)] }) }
    }

    /// One record of the input: a pair's two mates or a single read.
    enum Item { case pair(label: String, r1: String, r2: String), single(label: String, read: String) }

    /// P-DUAL's pairs, `swapped` more pairs a row with barcode 2 at the start of read 1, and `singles` single reads, shuffled.
    static func items(swapped: Int = 0, singles: Int = 0) -> [Item] {
        var rng = Seeded()
        var items: [Item] = []
        for row in rows { for _ in 0..<100 { items.append(.pair(label: row.name, r1: row.first + rng.bases(90), r2: row.second + rng.bases(90))) } }
        for _ in 0..<1000 { items.append(.pair(label: "free", r1: rng.bases(100), r2: rng.bases(100))) }
        for _ in 0..<20 { items.append(.pair(label: "hopAB", r1: rows[0].first + rng.bases(90), r2: rows[1].second + rng.bases(90))) }
        for _ in 0..<20 { items.append(.pair(label: "half1A", r1: rows[0].first + rng.bases(90), r2: rng.bases(100))) }
        for _ in 0..<20 { items.append(.pair(label: "half2B", r1: rng.bases(100), r2: rows[1].second + rng.bases(90))) }
        for row in rows { for _ in 0..<swapped { items.append(.pair(label: row.name + "sw", r1: row.second + rng.bases(90), r2: row.first + rng.bases(90))) } }
        for index in 0..<singles { items.append(.single(label: "single", read: (index % 3 == 0 ? rows[0].first : "") + rng.bases(index % 3 == 0 ? 90 : 100))) }
        for index in stride(from: items.count - 1, to: 0, by: -1) { items.swapAt(index, rng.next(index + 1)) }
        return items
    }

    func write(_ items: [Item], gzip: Bool = false) throws -> URL {
        let url = dir.appendingPathComponent("reads-\(UUID().uuidString).fastq" + (gzip ? ".gz" : ""))
        var sink = AppendingFASTQSink(url: url, gzip: gzip ? try GzipChunkDeflater() : nil)
        func add(_ name: String, _ sequence: String, _ number: Int) throws {
            let lines = ["@" + name, sequence, "+", String(repeating: "I", count: sequence.count)].map { Array($0.utf8) }
            try sink.append(try RawFASTQRecord(lines: lines, file: url.lastPathComponent, number: number), flushThreshold: 1 << 20)
        }
        for (index, item) in items.enumerated() {
            switch item {
            case .pair(let label, let r1, let r2):
                try add("p\(index)_\(label)/1", r1, index)
                try add("p\(index)_\(label)/2", r2, index)
            case .single(let label, let read):
                try add("s\(index)_\(label)", read, index)
            }
        }
        try sink.finish()
        return url
    }

    /// The kit of `rows`, each row named by the matching entry of `ids` when it is given (SF-2 names them with a dot and a hyphen).
    func kit(ids: [String]? = nil) throws -> BarcodeKitDefinition {
        let csv = dir.appendingPathComponent("dual.csv")
        let names = ids ?? Self.rows.map(\.name)
        try ("id,sequence,secondary_sequence,sample_name\n" + zip(names, Self.rows).map { "\($0),\($1.first),\($1.second),\($0)\n" }.joined())
            .write(to: csv, atomically: true, encoding: .utf8)
        return try BarcodeKitRegistry.loadCustomKit(from: csv, name: "dual")
    }

    struct Run {
        let result: DemultiplexResult?
        let error: Error?
        let output: URL
        let lines: [String]
        var published: Bool {
            ((try? FileManager.default.contentsOfDirectory(atPath: output.path)) ?? []).contains { $0.hasSuffix(".\(FASTQBundle.directoryExtension)") }
        }
    }

    final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []
        func add(_ line: String) { lock.lock(); stored.append(line); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return stored }
    }

    func run(
        _ input: URL, kit: BarcodeKitDefinition? = nil, distance: Int = 0, sheet: [FASTQSampleBarcodeAssignment] = [],
        engine: DemultiplexEngine = .cutadapt
    ) async throws -> Run {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        let output = dir.appendingPathComponent("demux-\(UUID().uuidString)", isDirectory: true)
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: try kit ?? self.kit(), outputDirectory: output, barcodeLocation: .bothEnds,
            errorRate: 0.15, maxDistanceFrom5Prime: distance, maxDistanceFrom3Prime: distance, trimBarcodes: true, threads: 1,
            engine: engine, sampleAssignments: sheet
        )
        let lines = Lines()
        do {
            let result = try await DemultiplexingPipeline().run(config: config, progress: { _, line in lines.add(line) })
            return Run(result: result, error: nil, output: output, lines: lines.all)
        } catch {
            return Run(result: nil, error: error, output: output, lines: lines.all)
        }
    }

    /// The names of the records of each sample, and of Unassigned under `unassigned`, in file order.
    func names(_ run: Run) async throws -> [String: [String]] {
        let result = try XCTUnwrap(run.result, "\(String(describing: run.error))")
        var names: [String: [String]] = [:]
        var bundles = result.manifest.barcodes.map { ($0.barcodeID, run.output.appendingPathComponent($0.bundleRelativePath)) }
        if let unassigned = result.unassignedBundleURL { bundles.append(("unassigned", unassigned)) }
        for (sample, bundle) in bundles {
            let fastq = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle), sample)
            for try await record in FASTQReader(validateSequence: false).records(from: fastq) { names[sample, default: []].append(record.identifier) }
        }
        return names
    }

    static func label(_ name: String) -> String {
        let stem = name.split(separator: "/").first.map(String.init) ?? name
        return stem.split(separator: "_", maxSplits: 1).last.map(String.init) ?? stem
    }

    static func labels(_ names: [String]) -> [String: Int] {
        names.reduce(into: [:]) { $0[label($1), default: 0] += 1 }
    }

    /// Both mates of every pair sit side by side, read 1 first, and the pairs keep input order.
    func assertMatesInInputOrder(_ names: [String], _ sample: String, file: StaticString = #filePath, line: UInt = #line) {
        let pairs = stride(from: 0, to: names.count - 1, by: 2).map { (names[$0], names[$0 + 1]) }
        XCTAssertEqual(pairs.count * 2, names.count, sample, file: file, line: line)
        XCTAssertTrue(pairs.allSatisfy { $0.0.hasSuffix("/1") && $0.1.hasSuffix("/2") && $0.0.dropLast(2) == $0.1.dropLast(2) }, sample, file: file, line: line)
        let order = pairs.map { Int($0.0.dropFirst().prefix { $0.isNumber }) ?? -1 }
        XCTAssertEqual(order, order.sorted(), "\(sample) is not in input order", file: file, line: line)
    }

    func testTwoCustomDualRowsWithBarcode2AtTheStartOfRead2SplitEveryPair() async throws {
        let run = try await run(try write(Self.items()))
        let names = try await names(run)
        XCTAssertEqual(Self.labels(names["A"] ?? []), ["A": 200], "\(Self.labels(names["A"] ?? []))")
        XCTAssertEqual(Self.labels(names["B"] ?? []), ["B": 200], "\(Self.labels(names["B"] ?? []))")
        assertMatesInInputOrder(names["A"] ?? [], "A")
        assertMatesInInputOrder(names["B"] ?? [], "B")
        let placedFree = names.filter { $0.key != "unassigned" }.values.joined().filter { Self.label($0) == "free" }.count
        XCTAssertLessThanOrEqual(placedFree, 20, "at most 10 barcode-free pairs placed (E1: 0)")
        XCTAssertEqual(Self.labels(names["unassigned"] ?? []), ["free": 2000, "hopAB": 40, "half1A": 40, "half2B": 40])
        let floor = try XCTUnwrap(run.result?.chanceFloor)
        print("C-DUAL-RUN floor null=\(floor.null.rawValue) margin=\(floor.margin) compositionReads=\(floor.compositionReads) "
              + "trials=\(floor.chanceTrials) " + floor.barcodes.map { "\($0.barcodeID)=\($0.readCount)/\($0.chanceCeiling)" }.joined(separator: " "))
    }

    func testGzippedInterleavedInputGivesTheSameSamples() async throws {
        func digests(_ run: Run) async throws -> [String: String] {
            var digests: [String: String] = [:]
            for barcode in try XCTUnwrap(run.result, "\(String(describing: run.error))").manifest.barcodes {
                let fastq = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: run.output.appendingPathComponent(barcode.bundleRelativePath)))
                var text = ""
                for try await record in FASTQReader(validateSequence: false).records(from: fastq) { text += "\(record.identifier)\n\(record.sequence)\n" }
                digests[barcode.barcodeID] = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
            }
            return digests
        }
        let plain = try await digests(try await run(try write(Self.items())))
        let gzipped = try await digests(try await run(try write(Self.items(), gzip: true)))
        XCTAssertEqual(plain.keys.sorted(), ["A", "B"])
        XCTAssertEqual(plain, gzipped)
    }

    func testPairsInSwappedOrientationLandInTheirRow() async throws {
        let run = try await run(try write(Self.items(swapped: 50)))
        let names = try await names(run)
        XCTAssertEqual(Self.labels(names["A"] ?? []), ["A": 200, "Asw": 100], "\(Self.labels(names["A"] ?? []))")
        XCTAssertEqual(Self.labels(names["B"] ?? []), ["B": 200, "Bsw": 100], "\(Self.labels(names["B"] ?? []))")
        let a = Set(names["A"] ?? []), b = Set(names["B"] ?? [])
        XCTAssertTrue(a.isDisjoint(with: b), "a pair sits in two samples")
        XCTAssertEqual(((names["A"] ?? []).count + (names["B"] ?? []).count) / 2, 300)
        assertMatesInInputOrder(names["A"] ?? [], "A")
        XCTAssertEqual(run.result?.secondaryForm?.votes["pairedKeyPairsPlacedSwapped"], 100)
    }

    func testMixedFileSendsSingleReadsToUnassignedAndSaysSo() async throws {
        let run = try await run(try write(Self.items(singles: 30)))
        let names = try await names(run)
        XCTAssertEqual(Self.labels(names["A"] ?? []), ["A": 200])
        XCTAssertEqual(Self.labels(names["unassigned"] ?? [])["single"], 30)
        XCTAssertEqual(run.result?.manifest.mateCalls?.singleReads, 30)
        XCTAssertEqual(run.result?.secondaryForm?.votes["pairedKeySingleReads"], 30)
        XCTAssertTrue(run.lines.contains { $0.contains("30 reads have no mate") && $0.contains("Unassigned") }, "\(run.lines)")
    }

    func testCountsAreReadsAndTheRecordHoldsPairs() async throws {
        let run = try await run(try write(Self.items()))
        let result = try XCTUnwrap(run.result, "\(String(describing: run.error))")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: result.manifest.barcodes.map { ($0.barcodeID, $0.readCount) }), ["A": 200, "B": 200])
        XCTAssertEqual(result.manifest.unassigned.readCount, 2120)
        let calls = try XCTUnwrap(result.manifest.mateCalls)
        XCTAssertEqual([calls.pairs, calls.bothMatesAgree, calls.neitherMateCalled, calls.singleReads], [1260, 200, 1060, 0])
        let votes = try XCTUnwrap(result.secondaryForm?.votes)
        XCTAssertEqual(votes["pairedKeyPairs"], 1260, "the split's pairs")
        XCTAssertEqual(votes["pairedKeyPairsJoined"], 1260, "the join's pairs")
        XCTAssertEqual(votes["pairedKeyPairsPlaced"], 200)
        XCTAssertEqual(votes["readsRead"], 2520)
    }

    func testInputsOutOfScopeStillStopWithWords() async throws {
        let input = try write(Self.items())
        let sheet = Self.rows.map {
            FASTQSampleBarcodeAssignment(sampleID: $0.name, forwardSequence: $0.first, reverseSequence: $0.second)
        }
        let cases: [(String, Run)] = [
            ("sample sheet", try await run(input, sheet: sheet)),
            ("Distance 5", try await run(input, distance: 5)),
            ("built-in dual kit", try await run(input, kit: BarcodeKitRegistry.truseqHTDual)),
        ]
        for (label, run) in cases {
            let words = (run.error as? LocalizedError)?.errorDescription ?? String(describing: run.error)
            let samples = (run.result?.manifest.barcodes ?? []).map { "\($0.barcodeID)=\($0.readCount)" }
            print("C-DUAL-RUN out-of-scope \(label): error=\(String(describing: run.error)) samples=\(samples) "
                  + "unassigned=\(String(describing: run.result?.manifest.unassigned.readCount))")
            XCTAssertNotNil(run.error, "\(label) finished with \(samples)")
            XCTAssertTrue(samples.isEmpty, "\(label) wrote sample files \(samples)")
            XCTAssertFalse(run.published, "\(label) wrote a sample file")
            XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: run.output.path)) ?? [], [], "\(label) left files")
            XCTAssertFalse(words.contains(DemuxInlineDualPairedTests.distance), "\(label): \(words)")
            XCTAssertTrue(words.contains("To split it, use a Custom Definition at Both Ends"), "\(label): \(words)")
        }
    }

    // MARK: - The three tests of the C-DUAL-RUN review, section 3 (lane C-DUAL-FIX)

    /// SF-1: a run from a project bundle is virtual (`rootBundleURL` set), the app's default path. Each sample then holds the
    /// ids of its reads and a trim file whose lines `joinMates` writes by hand, so a wrong trim is a payload error. Sample A of
    /// `items(swapped: 50)` is 100 pairs in the written orientation and 50 swapped, 150 pairs (300 reads, the review's "300").
    /// Each mate has its own trim entry and loses its 10 barcode bases, and the swapped pairs keep their original orientation.
    func testVirtualRunKeepsBothMatesTrimsAndTheOriginalOrientation() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt), await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
        }
        let items = Self.items(swapped: 50)
        let rootBundle = project.appendingPathComponent("Imports/dual.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: rootBundle, withIntermediateDirectories: true)
        let reads = rootBundle.appendingPathComponent("reads.fastq")
        try FileManager.default.moveItem(at: try write(items), to: reads)
        let output = project.appendingPathComponent("Analyses/demux", isDirectory: true)
        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: reads, sourceBundleURL: rootBundle, barcodeKit: try kit(), outputDirectory: output,
                barcodeLocation: .bothEnds, errorRate: 0.15, maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0,
                trimBarcodes: true, threads: 1, engine: .cutadapt, rootBundleURL: rootBundle,
                rootFASTQFilename: "reads.fastq", inputSequenceFormat: .fastq
            ),
            progress: { _, _ in }
        )

        // The generator's reads of sample A, each without the first 10 bases (its barcode), keyed by read name.
        var expected: [String: String] = [:]
        for (index, item) in items.enumerated() {
            guard case .pair(let label, let r1, let r2) = item, label == "A" || label == "Asw" else { continue }
            expected["p\(index)_\(label)/1"] = String(r1.dropFirst(10))
            expected["p\(index)_\(label)/2"] = String(r2.dropFirst(10))
        }
        XCTAssertEqual(expected.count, 300, "sample A is 150 pairs: 100 as written and 50 swapped")

        let a = try XCTUnwrap(result.manifest.barcodes.first { $0.barcodeID == "A" })
        XCTAssertEqual(a.readCount, 300)
        let bundle = output.appendingPathComponent(a.bundleRelativePath)
        guard case .demuxedVirtual? = FASTQBundle.loadDerivedManifest(in: bundle)?.payload else {
            return XCTFail("a run from a project bundle writes a virtual sample, got \(String(describing: FASTQBundle.loadDerivedManifest(in: bundle)?.payload))")
        }

        // Two trim entries a pair, one for each mate, each losing its 10 barcode bases at the start and none at the end. The run
        // writes `read_id`, `mate`, `trim_5p` and `trim_3p` a line, the four-column form of `FASTQTrimPositionFile`'s doc
        // comment, and `FASTQTrimPositionFile.loadRecords` reads a line of that form as three columns (the first run of this
        // test read mate 0 and start 1 or 2), so the lines are read here.
        let trimFile = try String(contentsOf: bundle.appendingPathComponent(FASTQBundle.trimPositionFilename), encoding: .utf8)
        let trims = trimFile.split(separator: "\n").filter { !$0.hasPrefix("#") && !$0.hasPrefix("read_id") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        XCTAssertEqual(trims.count, 300, "two entries a pair")
        guard trims.allSatisfy({ $0.count == 4 }) else {
            return XCTFail("a trim line does not have four columns: \(trims.first { $0.count != 4 } ?? [])")
        }
        XCTAssertEqual(Dictionary(grouping: trims, by: { $0[1] }).mapValues(\.count), ["1": 150, "2": 150])
        XCTAssertEqual(Set(trims.map { $0[0] }), Set(expected.keys.map { String($0.dropLast(2)) }), "an entry of each mate for each pair of A")
        let wrong = trims.filter { $0[2] != "10" || $0[3] != "0" }.prefix(5).map { $0.joined(separator: " ") }
        XCTAssertEqual(wrong, [], "each mate loses its 10 barcode bases at the start and none at the end")

        // The reads the bundle materializes to are the generator's reads without the barcode, none reverse complemented.
        let materialized = try await FASTQCLIMaterializer(runner: .shared).materialize(
            bundleURL: bundle, tempDirectory: project.appendingPathComponent("materialized-\(UUID().uuidString)", isDirectory: true),
            progress: { _ in }
        )
        var held: [String: String] = [:]
        var order: [String] = []
        for try await record in FASTQReader(validateSequence: false).records(from: materialized) {
            held[record.identifier] = record.sequence
            order.append(record.identifier)
        }
        XCTAssertEqual(order.count, 300)
        XCTAssertEqual(held.filter { expected[$0.key] != $0.value }.keys.sorted().prefix(5).map { $0 }, [], "reads that differ from the generator's")
        XCTAssertEqual(Set(held.keys), Set(expected.keys))
        assertMatesInInputOrder(order, "A (virtual)")
    }

    /// SF-2: the route writes each row's id into a FASTA header and into the name of its files (`<id>.1.fastq`), so ids with
    /// a dot and a hyphen must find their files and keep their pairs. The manifest holds exactly the ids of the kit.
    func testRowIdsWithDotsAndHyphensKeepTheirPairs() async throws {
        let ids = ["S1.a", "P-2"]
        let run = try await run(try write(Self.items()), kit: try kit(ids: ids))
        XCTAssertNil(run.error, "\(String(describing: run.error))")
        let result = try XCTUnwrap(run.result, "\(String(describing: run.error))")
        XCTAssertEqual(Set(result.manifest.barcodes.map(\.barcodeID)), Set(ids))
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: result.manifest.barcodes.map { ($0.barcodeID, $0.readCount) }), ["S1.a": 200, "P-2": 200])
        XCTAssertEqual(result.manifest.unassigned.readCount, 2120)
        let names = try await names(run)
        XCTAssertEqual(Self.labels(names["S1.a"] ?? []), ["A": 200], "\(Self.labels(names["S1.a"] ?? []))")
        XCTAssertEqual(Self.labels(names["P-2"] ?? []), ["B": 200], "\(Self.labels(names["P-2"] ?? []))")
        assertMatesInInputOrder(names["S1.a"] ?? [], "S1.a")
        assertMatesInInputOrder(names["P-2"] ?? [], "P-2")
    }

    /// SF-3: the floor's refusal on the paired-key route. Pairs with no barcode place nothing, the floor says no, and the words
    /// are the generic ones (the run searched the pairs as pairs, so nothing says each read is searched on its own).
    func testBarcodeFreePairsStopAtThePairedFloorWithTheGenericWords() async throws {
        let free = Self.items().filter {
            guard case .pair(let label, _, _) = $0 else { return false }
            return label == "free"
        }
        XCTAssertEqual(free.count, 1000)
        let run = try await run(try write(free))
        guard case .noBarcodeAboveChance(_, _, _, _, let apart)? = run.error as? DemultiplexError else {
            return XCTFail("expected the chance-floor refusal, got \(String(describing: run.error)) and samples \(String(describing: run.result?.manifest.barcodes.map(\.barcodeID)))")
        }
        XCTAssertFalse(apart, "the run searched the pairs as pairs")
        let words = (run.error as? LocalizedError)?.errorDescription ?? ""
        XCTAssertFalse(words.contains("each read is searched on its own"), words)
        XCTAssertFalse(words.contains("To split it"), words)
        XCTAssertFalse(run.published, "a refusal writes no sample file")
        XCTAssertTrue(
            run.lines.contains { $0.contains("The run searched barcode 1 at the start of one read of each pair") },
            "the paired-key route ran: \(run.lines)"
        )
    }

    // MARK: - Detect Barcodes (R-DUAL DET-1, DET-3, lane C-DUAL-DETECT)

    /// Detect Barcodes on `input` with the drawer's defaults and the run's error rate.
    func detect(_ input: URL, readLimit: Int) async throws -> BarcodeScoutResult {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        return try await DemultiplexingPipeline().scout(
            inputURL: input, kit: try kit(), errorRate: 0.15, readLimit: readLimit, progress: { _, _ in }
        )
    }

    static func counts(_ result: BarcodeScoutResult) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: result.detections.map { ($0.barcodeID, $0.hitCount) })
    }

    /// Detect on the head of RUN-3's file, its first 1,000 pairs as in P-DUAL's E3, equals the split of the same pairs, in
    /// reads, two a pair. A head that would end inside a pair is read in whole pairs. Red at the base, whose Detect searched
    /// each mate on its own and found no row, while the split places every barcoded pair (the S1 class of
    /// `BIO-DETECT-BASES-UNDERCOUNT.md:3`).
    func testDetectCountsEqualTheSplitInReads() async throws {
        let items = Self.items()
        let head = Array(items.prefix(1000))
        var expected: [String: Int] = [:]
        for case let .pair(label, _, _) in head where label == "A" || label == "B" { expected[label, default: 0] += 2 }
        let input = try write(items)
        let detected = try await detect(input, readLimit: 2000)
        let run = try await run(try write(head))
        let result = try XCTUnwrap(run.result, "\(String(describing: run.error))")
        let split = Dictionary(uniqueKeysWithValues: result.manifest.barcodes.map { ($0.barcodeID, $0.readCount) })
        print("C-DUAL-DETECT head of 1,000 pairs: labels \(expected) Detect \(Self.counts(detected)) split \(split) "
              + "Detect unassigned \(detected.unassignedCount) split unassigned \(result.manifest.unassigned.readCount)")
        XCTAssertEqual(Self.counts(detected), split, "Detect and the split of the same pairs differ")
        XCTAssertEqual(Self.counts(detected), expected, "every barcoded pair of the head counts two reads in its row")
        XCTAssertEqual(detected.readsScanned, 2000)
        XCTAssertEqual(detected.unassignedCount, result.manifest.unassigned.readCount)
        XCTAssertEqual(detected.readsScanned, split.values.reduce(0, +) + result.manifest.unassigned.readCount)
        XCTAssertTrue(detected.detections.allSatisfy { $0.disposition == .accepted }, "\(detected.detections)")
        XCTAssertEqual(detected.countSource, nil)

        let odd = try await detect(input, readLimit: 2001)
        XCTAssertEqual(odd.readsScanned, 2000, "the 2,001st record is read 1 of a pair, so the head stops before it")
        XCTAssertEqual(Self.counts(odd), split)
        XCTAssertEqual(odd.unassignedCount, detected.unassignedCount)
    }

    /// C-DUAL-DETECT review SF-2: Detect's second search (swapped pairs) and its single reads. The file holds 1,360 pairs (200
    /// + 1,000 + 60 broken + 100 swapped) and 30 single reads, which `testDetectCountsEqualTheSplitInReads` has none of.
    func testDetectCountsSwappedPairsAndSingleReadsAsTheSplitDoes() async throws {
        let input = try write(Self.items(swapped: 50, singles: 30))
        let detected = try await detect(input, readLimit: 10_000)
        let run = try await run(input)
        let result = try XCTUnwrap(run.result, "\(String(describing: run.error))")
        let split = Dictionary(uniqueKeysWithValues: result.manifest.barcodes.map { ($0.barcodeID, $0.readCount) })
        XCTAssertEqual(split, ["A": 300, "B": 300])
        XCTAssertEqual(Self.counts(detected), split, "Detect and the split of the same file differ")
        XCTAssertEqual(detected.unassignedCount, result.manifest.unassigned.readCount)
        XCTAssertEqual(detected.readsScanned, split.values.reduce(0, +) + result.manifest.unassigned.readCount)
        XCTAssertEqual(detected.readsScanned, 2 * 1360 + 30)
    }

    /// A Custom Definition of dual indexes on single reads that hold both barcodes keeps Detect's result of the base
    /// `f9b899064` (R-DUAL DET-3): every field but the random detection ids and the elapsed time, pinned as measured there.
    func testDetectOnASingleReadCustomDualIsUnchanged() async throws {
        var rng = Seeded()
        var items: [Item] = []
        for row in Self.rows { for _ in 0..<100 { items.append(.single(label: row.name, read: row.first + rng.bases(80) + row.second)) } }
        for _ in 0..<1000 { items.append(.single(label: "free", read: rng.bases(100))) }
        for index in stride(from: items.count - 1, to: 0, by: -1) { items.swapAt(index, rng.next(index + 1)) }
        let result = try await detect(try write(items), readLimit: 10_000)
        let summary = "readsScanned \(result.readsScanned) unassigned \(result.unassignedCount) kits \(result.scoutedKitIDs) "
            + "source \(String(describing: result.countSource)) indexed \(String(describing: result.indexedReadCount)) | "
            + result.detections.map {
                "\($0.barcodeID) \($0.kitID) \($0.hitCount) \($0.hitPercentage) \(String(describing: $0.matchedEnds)) "
                    + "\(String(describing: $0.meanEditDistance)) \($0.disposition.rawValue) \(String(describing: $0.sampleName))"
            }.sorted().joined(separator: " | ")
        print("C-DUAL-DETECT single-read Detect: \(summary)")
        XCTAssertEqual(summary, Self.singleReadDetectAtBase)
    }

    static let singleReadDetectAtBase = "readsScanned 1200 unassigned 1000 kits [\"custom-dual\"] source nil indexed nil | "
        + "A custom-dual 100 8.333333333333332 unknown nil accepted nil | B custom-dual 100 8.333333333333332 unknown nil accepted nil"
}
