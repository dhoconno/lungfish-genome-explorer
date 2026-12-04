// DemultiplexMateAssignmentTests.swift - Both mates of a fragment follow the fragment's barcode call
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Both demultiplex engines called each record of an interleaved file on its
// own, so the mates of one fragment landed in different bundles. A pair
// with an inline barcode on read 1 only had read 2 in unassigned, and a
// pair whose mates carried different barcodes was split between them (A9,
// D6). Virtual bundles then made it worse. With Casava names both mates
// share a read ID, so a split pair materialized in both bundles, and read 2
// took read 1's barcode trim. With /1 /2 names the listed IDs never matched
// the root, so every count was 0 and every bundle materialized to nothing.
//
// The fixture holds seven pairs of 2x60 reads with 8-base inline barcodes
// (BC01 ACGTTGCA, BC02 TTGGCCAA), named the Casava way or with /1 /2:
// two pairs with BC01 on both mates, two with BC01 on read 1 only, one with
// BC02 on read 2 only, one with BC01 and BC02, and one with neither. The
// inserts repeat GATTACA, which holds neither barcode in either orientation.

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexMateAssignmentTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demultiplex-mate-assignment")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    // MARK: - Fixture

    enum Naming { case casava, slash, identical, dotted }

    private static let bc01 = "ACGTTGCA"
    private static let bc02 = "TTGGCCAA"

    private static func reverseComplement(_ sequence: String) -> String {
        let complement: [Character: Character] = ["A": "T", "C": "G", "G": "C", "T": "A"]
        return String(sequence.reversed().map { complement[$0] ?? "N" })
    }

    /// `length` bases of GATTACA repeated, starting at `offset`.
    private static func insert(_ offset: Int, _ length: Int) -> String {
        let unit = Array("GATTACA")
        return String((0..<length).map { unit[($0 + offset) % unit.count] })
    }

    private struct Fragment {
        let name: String
        let mate1: String
        let mate2: String?
    }

    private static let pairs: [Fragment] = [
        Fragment(name: "agree_0", mate1: bc01 + insert(0, 52), mate2: bc01 + insert(1, 52)),
        Fragment(name: "r1only_0", mate1: bc01 + insert(2, 52), mate2: insert(3, 60)),
        Fragment(name: "clash_0", mate1: bc01 + insert(4, 52), mate2: bc02 + insert(5, 52)),
        Fragment(name: "r2only_0", mate1: insert(6, 60), mate2: bc02 + insert(0, 52)),
        Fragment(name: "agree_1", mate1: bc01 + insert(1, 52), mate2: bc01 + insert(2, 52)),
        Fragment(name: "none_0", mate1: insert(3, 60), mate2: insert(4, 60)),
        Fragment(name: "r1only_1", mate1: bc01 + insert(5, 52), mate2: insert(6, 60)),
    ]

    private static func header(_ name: String, mate: Int, _ naming: Naming) -> String {
        switch naming {
        case .casava: return "\(name) \(mate):N:0:1"
        case .slash: return "\(name)/\(mate)"
        case .identical: return name
        case .dotted: return "\(name).7.\(mate)"
        }
    }

    private static func fastq(_ fragments: [Fragment], _ naming: Naming) -> String {
        func record(_ header: String, _ sequence: String) -> String {
            "@\(header)\n\(sequence)\n+\n\(String(repeating: "I", count: sequence.count))\n"
        }
        return fragments.map { fragment in
            guard let mate2 = fragment.mate2 else { return record(fragment.name, fragment.mate1) }
            return record(header(fragment.name, mate: 1, naming), fragment.mate1)
                + record(header(fragment.name, mate: 2, naming), mate2)
        }.joined()
    }

    private func kit() throws -> BarcodeKitDefinition {
        let csv = root.appendingPathComponent("kit.csv")
        try "id,sequence\nBC01,\(Self.bc01)\nBC02,\(Self.bc02)\n".write(to: csv, atomically: true, encoding: .utf8)
        return try BarcodeKitRegistry.loadCustomKit(from: csv, name: "kit")
    }

    private func requireTools() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
        }
    }

    /// One record of a bundle, with its fragment, its mate (0 for a single read) and its length.
    private struct Placed: Equatable, CustomStringConvertible {
        let fragment: String
        let mate: Int
        let length: Int
        var description: String { "\(fragment)/\(mate):\(length)" }
    }

    private func placed(in fastq: URL) async throws -> [Placed] {
        var records: [Placed] = []
        for try await record in FASTQReader(validateSequence: false).records(from: fastq) {
            var fragment = record.identifier
            var mate = 0
            if fragment.hasSuffix("/1") || fragment.hasSuffix("/2") {
                mate = fragment.hasSuffix("/1") ? 1 : 2
                fragment = String(fragment.dropLast(2))
            } else if fragment.hasSuffix(".7.1") || fragment.hasSuffix(".7.2") {
                mate = fragment.hasSuffix(".7.1") ? 1 : 2
                fragment = String(fragment.dropLast(4))
            } else if let description = record.description {
                mate = description.hasPrefix("1:") ? 1 : description.hasPrefix("2:") ? 2 : 0
            }
            records.append(Placed(fragment: fragment, mate: mate, length: record.length))
        }
        return records
    }

    private func p(_ fragment: String, _ mate: Int, _ length: Int) -> Placed {
        Placed(fragment: fragment, mate: mate, length: length)
    }

    /// Reads of a bundle, its FASTQ when it holds one, else its reads materialized.
    private func placed(inBundle bundle: URL) async throws -> [Placed] {
        if FASTQBundle.loadDerivedManifest(in: bundle) == nil {
            return try await placed(in: try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle)))
        }
        let materialized = try await FASTQCLIMaterializer(runner: .shared).materialize(
            bundleURL: bundle,
            tempDirectory: root.appendingPathComponent("materialized-\(UUID().uuidString)", isDirectory: true),
            progress: { _ in }
        )
        return try await placed(in: materialized)
    }

    /// The reads every bundle of a fixture run holds once both mates follow the fragment's call.
    private static let expectedBC01 = [
        ("agree_0", 1, 52), ("agree_0", 2, 52), ("r1only_0", 1, 52), ("r1only_0", 2, 60),
        ("agree_1", 1, 52), ("agree_1", 2, 52), ("r1only_1", 1, 52), ("r1only_1", 2, 60),
    ]
    private static let expectedBC02 = [("r2only_0", 1, 60), ("r2only_0", 2, 52)]
    private static let expectedUnassigned = [("clash_0", 1, 60), ("clash_0", 2, 60), ("none_0", 1, 60), ("none_0", 2, 60)]

    private func expected(_ rows: [(String, Int, Int)]) -> [Placed] {
        rows.map { p($0.0, $0.1, $0.2) }
    }

    private func project() throws -> URL {
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project.appendingPathComponent("Imports"), withIntermediateDirectories: true)
        return project
    }

    private func bundle(_ result: DemultiplexResult, _ id: String) throws -> URL {
        if id == "unassigned" { return try XCTUnwrap(result.unassignedBundleURL) }
        return try XCTUnwrap(result.outputBundleURLs.first { $0.lastPathComponent == "\(id).lungfishfastq" }, "a \(id) bundle")
    }

    // MARK: - The rule

    func testTheFragmentCallRule() {
        XCTAssertTrue(DemultiplexFragmentCall.call("BC01", "BC01") == ("BC01", .bothMatesAgree))
        XCTAssertTrue(DemultiplexFragmentCall.call("BC01", nil) == ("BC01", .oneMateCalled))
        XCTAssertTrue(DemultiplexFragmentCall.call(nil, "BC02") == ("BC02", .oneMateCalled))
        XCTAssertTrue(DemultiplexFragmentCall.call("BC01", "BC02") == (nil, .matesDisagree), "a pair whose mates disagree is unassigned")
        XCTAssertTrue(DemultiplexFragmentCall.call(nil as String?, nil) == (nil, .neitherMateCalled))
    }

    /// DEMUX-MATE-PASS-COUNT-WORDS-NO-STEP (lane W3B-15). The pass's third failure, a count of records written that is not
    /// the input's, gave no step, where its two siblings do. No input reaches it, so its words are read from a function.
    func testTheMatePassCountFailureEndsWithTheStepItsSiblingsGive() {
        let words = DemultiplexingPipeline.matePassCountMismatchWords(written: 7, inputRecords: 8)
        XCTAssertTrue(words.hasPrefix("placing mates wrote 7 records where the input holds 8. "), words)
        XCTAssertTrue(
            words.hasSuffix(
                "Run it again, and if it stops the same way, check that the input file is complete and that no other program is writing it."
            ),
            words
        )
    }

    // MARK: - cutadapt, physical

    func testAPhysicalRunPlacesBothMatesOfEveryFragmentByItsCall() async throws {
        try await requireTools()
        let project = try project()
        let input = project.appendingPathComponent("pairs.fastq")
        try Self.fastq(Self.pairs, .casava).write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input,
                barcodeKit: try kit(),
                outputDirectory: project.appendingPathComponent("Analyses/demux", isDirectory: true),
                barcodeLocation: .fivePrime,
                errorRate: 0.0,
                minimumOverlap: 8,
                trimBarcodes: true,
                threads: 2
            ),
            progress: { _, _ in }
        )

        let bc01 = try await placed(inBundle: try bundle(result, "BC01"))
        XCTAssertEqual(bc01, expected(Self.expectedBC01), "BC01 holds both mates of its pairs, read 2 of a read-1 barcode untrimmed")
        let bc02 = try await placed(inBundle: try bundle(result, "BC02"))
        XCTAssertEqual(bc02, expected(Self.expectedBC02))
        let unassigned = try await placed(inBundle: try bundle(result, "unassigned"))
        XCTAssertEqual(unassigned, expected(Self.expectedUnassigned), "a pair whose mates disagree goes to unassigned whole")
        XCTAssertEqual(result.manifest.inputReadCount, 14)
        XCTAssertEqual(result.manifest.barcodes.map(\.readCount), [8, 2])
        XCTAssertEqual(result.manifest.unassigned.readCount, 4)
        XCTAssertEqual(result.manifest.mateCalls, Self.fixtureMateCalls)
    }

    private static let fixtureMateCalls = DemultiplexMateCalls(
        pairs: 7, bothMatesAgree: 2, oneMateCalled: 3, matesDisagree: 1, neitherMateCalled: 1, singleReads: 0
    )

    /// A file of single reads runs the command it ran before and records no mate calls.
    func testASingleEndRunKeepsItsCommandAndRecordsNoMateCalls() async throws {
        try await requireTools()
        let project = try project()
        let input = project.appendingPathComponent("single.fastq")
        try Self.fastq(Self.pairs.map { Fragment(name: $0.name, mate1: $0.mate1, mate2: nil) }, .casava)
            .write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input,
                barcodeKit: try kit(),
                outputDirectory: project.appendingPathComponent("Analyses/demux-single", isDirectory: true),
                barcodeLocation: .fivePrime,
                errorRate: 0.0,
                minimumOverlap: 8,
                trimBarcodes: true,
                threads: 2
            ),
            progress: { _, _ in }
        )

        XCTAssertNil(result.manifest.mateCalls)
        let command = try XCTUnwrap(result.nativeCommand)
        XCTAssertTrue(
            command.contains { $0.hasSuffix("/{name}.fastq.gz") },
            "cutadapt still writes gzip outputs for single reads: \(command)"
        )
        XCTAssertEqual(result.manifest.barcodes.map(\.readCount), [5])
        XCTAssertEqual(result.manifest.unassigned.readCount, 2)
    }

    /// The gzip step of a physical run that places mates writes the bytes `gzip -c <name>.fastq` writes, header
    /// included, for every barcode and the unassigned bundle (Phase 2.13 lane 13.07 pin of `gzipPlainDemuxOutputs`).
    func testAPhysicalRunGzipsEachBarcodeFileWithTheBytesOfGzipC() async throws {
        try await requireTools()
        let project = try project()
        let input = project.appendingPathComponent("pairs.fastq")
        try Self.fastq(Self.pairs, .casava).write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input,
                barcodeKit: try kit(),
                outputDirectory: project.appendingPathComponent("Analyses/demux-gzip-pin", isDirectory: true),
                barcodeLocation: .fivePrime,
                errorRate: 0.0,
                minimumOverlap: 8,
                trimBarcodes: true,
                threads: 2
            ),
            progress: { _, _ in }
        )

        for id in ["BC01", "BC02", "unassigned"] {
            let fastq = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: try bundle(result, id)))
            XCTAssertEqual(fastq.pathExtension, "gz", "\(id) holds a gzip FASTQ")
            let bytes = try Data(contentsOf: fastq)
            let (header, raw) = try GzipPin.assertGzipOfNamedFile(bytes, flags: [], scratch: root)
            XCTAssertEqual(
                header.name, String(fastq.lastPathComponent.dropLast(3)),
                "\(id) stores the name of the plain FASTQ it compressed"
            )
            XCTAssertGreaterThan(header.modificationTime, 0, id)
            XCTAssertTrue(raw.starts(with: Data("@".utf8)), "\(id) holds FASTQ records")
        }
    }

    // MARK: - cutadapt, virtual

    private func runVirtual(_ naming: Naming) async throws -> DemultiplexResult {
        let project = try project()
        let rootBundle = project.appendingPathComponent("Imports/pairs.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: rootBundle, withIntermediateDirectories: true)
        let reads = rootBundle.appendingPathComponent("reads.fastq")
        try Self.fastq(Self.pairs, naming).write(to: reads, atomically: true, encoding: .utf8)
        return try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: reads,
                sourceBundleURL: rootBundle,
                barcodeKit: try kit(),
                outputDirectory: project.appendingPathComponent("Analyses/demux", isDirectory: true),
                barcodeLocation: .fivePrime,
                errorRate: 0.0,
                minimumOverlap: 8,
                trimBarcodes: true,
                threads: 2,
                rootBundleURL: rootBundle,
                rootFASTQFilename: "reads.fastq",
                inputSequenceFormat: .fastq
            ),
            progress: { _, _ in }
        )
    }

    private func assertVirtualRunPlacesWholePairs(_ naming: Naming, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await requireTools()
        let result = try await runVirtual(naming)
        XCTAssertEqual(result.manifest.inputReadCount, 14, "every record counted once", file: file, line: line)
        XCTAssertEqual(result.manifest.barcodes.map(\.barcodeID), ["BC01", "BC02"], file: file, line: line)
        XCTAssertEqual(result.manifest.barcodes.map(\.readCount), [8, 2], file: file, line: line)
        XCTAssertEqual(result.manifest.unassigned.readCount, 4, file: file, line: line)
        XCTAssertEqual(result.manifest.mateCalls, Self.fixtureMateCalls, file: file, line: line)
        for (id, rows) in [("BC01", Self.expectedBC01), ("BC02", Self.expectedBC02), ("unassigned", Self.expectedUnassigned)] {
            let bundleURL = try bundle(result, id)
            let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: bundleURL), file: file, line: line)
            XCTAssertEqual(manifest.cachedStatistics.readCount, rows.count, "\(id): the cached count", file: file, line: line)
            XCTAssertEqual(
                manifest.cachedStatistics.baseCount, Int64(rows.map(\.2).reduce(0, +)),
                "\(id): the cached bases are the bases it materializes to", file: file, line: line
            )
            let materialized = try await placed(inBundle: bundleURL)
            XCTAssertEqual(materialized, expected(rows), "\(id): its reads, each mate trimmed by its own barcode", file: file, line: line)
            let preview = try await placed(in: bundleURL.appendingPathComponent("preview.fastq"))
            XCTAssertEqual(preview, expected(rows), "\(id): the preview holds both mates of each pair", file: file, line: line)
        }
    }

    func testAVirtualRunOfCasavaNamedPairsPlacesAndMaterializesWholePairs() async throws {
        try await assertVirtualRunPlacesWholePairs(.casava)
    }

    func testAVirtualRunOfSlashNamedPairsPlacesAndMaterializesWholePairs() async throws {
        try await assertVirtualRunPlacesWholePairs(.slash)
    }

    // MARK: - A file of pairs and single reads

    func testAMixedFileKeepsTheCallOfItsSingleReadsAndPlacesPairsWhole() async throws {
        try await requireTools()
        let project = try project()
        let input = project.appendingPathComponent("mixed.fastq")
        let singles = [
            Fragment(name: "merged_0", mate1: Self.bc01 + Self.insert(0, 80), mate2: nil),
            Fragment(name: "merged_1", mate1: Self.insert(1, 88), mate2: nil),
        ]
        let pairs = Self.pairs.filter { ["r1only_0", "clash_0"].contains($0.name) }
        try Self.fastq(singles + pairs, .casava).write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input,
                barcodeKit: try kit(),
                outputDirectory: project.appendingPathComponent("Analyses/demux-mixed", isDirectory: true),
                barcodeLocation: .fivePrime,
                errorRate: 0.0,
                minimumOverlap: 8,
                trimBarcodes: true,
                threads: 2
            ),
            progress: { _, _ in }
        )

        let bc01 = try await placed(inBundle: try bundle(result, "BC01"))
        XCTAssertEqual(bc01, [p("merged_0", 0, 80), p("r1only_0", 1, 52), p("r1only_0", 2, 60)])
        XCTAssertNil(result.outputBundleURLs.first { $0.lastPathComponent == "BC02.lungfishfastq" }, "no mate is left in BC02")
        let unassigned = try await placed(inBundle: try bundle(result, "unassigned"))
        XCTAssertEqual(unassigned, [p("merged_1", 0, 88), p("clash_0", 1, 60), p("clash_0", 2, 60)])
        XCTAssertEqual(
            result.manifest.mateCalls,
            DemultiplexMateCalls(pairs: 2, bothMatesAgree: 0, oneMateCalled: 1, matesDisagree: 1, neitherMateCalled: 0, singleReads: 2)
        )
    }

    // MARK: - The exact-bare engine

    func testTheExactBareEnginePlacesBothMatesOfEveryFragmentByItsCall() async throws {
        let project = try project()
        let input = project.appendingPathComponent("pairs.fastq")
        try Self.fastq(Self.pairs, .casava).write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input,
                barcodeKit: try kit(),
                outputDirectory: project.appendingPathComponent("Analyses/demux-exact", isDirectory: true),
                trimBarcodes: false,
                threads: 1,
                engine: .exactBareBarcode
            ),
            progress: { _, _ in }
        )

        // The exact-bare engine keeps every read whole.
        func whole(_ rows: [(String, Int, Int)]) -> [Placed] { rows.map { p($0.0, $0.1, 60) } }
        let bc01 = try await placed(inBundle: try bundle(result, "BC01"))
        XCTAssertEqual(bc01, whole(Self.expectedBC01))
        let bc02 = try await placed(inBundle: try bundle(result, "BC02"))
        XCTAssertEqual(bc02, whole(Self.expectedBC02))
        let unassigned = try await placed(inBundle: try bundle(result, "unassigned"))
        XCTAssertEqual(unassigned, whole(Self.expectedUnassigned))
        XCTAssertEqual(result.manifest.barcodes.map(\.readCount), [8, 2])
        XCTAssertEqual(result.manifest.unassigned.readCount, 4)
        XCTAssertEqual(result.manifest.mateCalls, Self.fixtureMateCalls)
    }

    // MARK: - Mates named as fastq-dump --readids names them

    /// Row READ-LAYOUT-DOTTED-MATES. Mates named `agree_0.7.1` and `agree_0.7.2` follow their fragment's call. They were
    /// called one at a time, so a pair whose mates disagree landed in two bundles.
    func testTheExactBareEnginePlacesDottedMatesByTheirFragmentsCall() async throws {
        let project = try project()
        let input = project.appendingPathComponent("pairs.fastq")
        try Self.fastq(Self.pairs, .dotted).write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input,
                barcodeKit: try kit(),
                outputDirectory: project.appendingPathComponent("Analyses/demux-dotted", isDirectory: true),
                trimBarcodes: false,
                threads: 1,
                engine: .exactBareBarcode
            ),
            progress: { _, _ in }
        )

        func whole(_ rows: [(String, Int, Int)]) -> [Placed] { rows.map { p($0.0, $0.1, 60) } }
        let bc01 = try await placed(inBundle: try bundle(result, "BC01"))
        XCTAssertEqual(bc01, whole(Self.expectedBC01))
        let unassigned = try await placed(inBundle: try bundle(result, "unassigned"))
        XCTAssertEqual(unassigned, whole(Self.expectedUnassigned))
        XCTAssertEqual(result.manifest.mateCalls, Self.fixtureMateCalls)
    }

    /// The same on the cutadapt engine, through `DemultiplexMatePass`.
    func testAPhysicalRunPlacesDottedMatesByTheirFragmentsCall() async throws {
        try await requireTools()
        let project = try project()
        let input = project.appendingPathComponent("pairs.fastq")
        try Self.fastq(Self.pairs, .dotted).write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input,
                barcodeKit: try kit(),
                outputDirectory: project.appendingPathComponent("Analyses/demux-dotted-cutadapt", isDirectory: true),
                barcodeLocation: .fivePrime,
                errorRate: 0.0,
                minimumOverlap: 8,
                trimBarcodes: true,
                threads: 2
            ),
            progress: { _, _ in }
        )

        let bc01 = try await placed(inBundle: try bundle(result, "BC01"))
        XCTAssertEqual(bc01, expected(Self.expectedBC01))
        let unassigned = try await placed(inBundle: try bundle(result, "unassigned"))
        XCTAssertEqual(unassigned, expected(Self.expectedUnassigned))
        XCTAssertEqual(result.manifest.mateCalls, Self.fixtureMateCalls)
    }

    // MARK: - Mates named by one read ID

    /// Mates named by one read ID, as SRA writes them, are told apart by
    /// sequence. Read 2 of a fully overlapping pair is read 1's reverse
    /// complement, so read 1 is also found, reversed, in read 2's record.
    /// When the unassigned output reached the pair before the BC01 output
    /// did, read 1 took read 2's record, and BC01 got the mates in reverse
    /// order (review A S4).
    func testMatesNamedByOneReadIDStayInOrder() async throws {
        try await requireTools()
        let project = try project()
        let overlapping = Self.bc01 + Self.insert(0, 52)
        let fragments = [
            Fragment(name: "frag_a", mate1: Self.insert(1, 60), mate2: Self.insert(2, 60)),
            Fragment(name: "frag_b", mate1: Self.bc01 + Self.insert(3, 52), mate2: Self.bc01 + Self.insert(4, 52)),
            Fragment(name: "frag_c", mate1: overlapping, mate2: Self.reverseComplement(overlapping)),
        ]
        let input = project.appendingPathComponent("one-id.fastq")
        try Self.fastq(fragments, .identical).write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input,
                barcodeKit: try kit(),
                outputDirectory: project.appendingPathComponent("Analyses/demux-one-id", isDirectory: true),
                barcodeLocation: .fivePrime,
                errorRate: 0.0,
                minimumOverlap: 8,
                trimBarcodes: true,
                threads: 2
            ),
            progress: { _, _ in }
        )

        let bc01 = try await placed(inBundle: try bundle(result, "BC01"))
        XCTAssertEqual(
            bc01, expected([("frag_b", 0, 52), ("frag_b", 0, 52), ("frag_c", 0, 52), ("frag_c", 0, 60)]),
            "read 1 of frag_c, trimmed, comes before its untrimmed read 2"
        )
        let unassigned = try await placed(inBundle: try bundle(result, "unassigned"))
        XCTAssertEqual(unassigned, expected([("frag_a", 0, 60), ("frag_a", 0, 60)]))
    }

    // MARK: - A custom dual kit matched in either orientation

    /// A custom dual kit (an i5 column, `--location bothends`, no sample
    /// assignments) is searched as its barcode pair in either orientation,
    /// and cutadapt writes each orientation to its own output. Read 1 of a
    /// pair that spans the amplicon matches the pair as written and read 2
    /// its reverse complement. The two outputs were joined, one after the
    /// other, before the mate pass, which then found read 2 out of order and
    /// failed every paired run of such a kit (review A S3).
    func testAPairedRunOfACustomDualKitPlacesBothMatesInTheirSample() async throws {
        try await requireTools()
        let project = try project()
        let first = "CTATACGTATATCTAT"
        let second = "CACTCACGTGTGATAT"
        let csv = root.appendingPathComponent("dual.csv")
        try "id,i7_sequence,i5_sequence\nS1,\(first),\(second)\n".write(to: csv, atomically: true, encoding: .utf8)
        let fragments = (0..<3).map { index -> Fragment in
            let read = first + Self.insert(index, 40) + second
            return Fragment(name: "amp_\(index)", mate1: read, mate2: Self.reverseComplement(read))
        } + [Fragment(name: "none_0", mate1: Self.insert(3, 72), mate2: Self.insert(4, 72))]
        let input = project.appendingPathComponent("dual-pairs.fastq")
        try Self.fastq(fragments, .casava).write(to: input, atomically: true, encoding: .utf8)

        let result = try await DemultiplexingPipeline().run(
            // A custom dual kit at Both Ends with no sample sheet writes unanchored i7...i5 lines, which preflight refuses unless the person keeps unchecked samples (BIO-SATKIT-ANYWHERE item 1, BIO-DUAL-TESTS).
            config: DemultiplexConfig(
                inputURL: input,
                barcodeKit: try BarcodeKitRegistry.loadCustomKit(from: csv, name: "dual"),
                outputDirectory: project.appendingPathComponent("Analyses/demux-dual", isDirectory: true),
                barcodeLocation: .bothEnds,
                errorRate: 0.0,
                minimumOverlap: 16,
                trimBarcodes: true,
                threads: 2,
                keepsUncheckedSamples: true
            ),
            progress: { _, _ in }
        )

        let sample = try await placed(inBundle: try bundle(result, "S1"))
        XCTAssertEqual(
            sample,
            expected([("amp_0", 1, 40), ("amp_0", 2, 40), ("amp_1", 1, 40), ("amp_1", 2, 40), ("amp_2", 1, 40), ("amp_2", 2, 40)]),
            "both mates of every pair, each trimmed of its barcode pair, in input order"
        )
        let unassigned = try await placed(inBundle: try bundle(result, "unassigned"))
        XCTAssertEqual(unassigned, expected([("none_0", 1, 72), ("none_0", 2, 72)]))
        XCTAssertEqual(result.manifest.mateCalls?.bothMatesAgree, 3)
        XCTAssertEqual(result.manifest.mateCalls?.neitherMateCalled, 1)
    }
}
