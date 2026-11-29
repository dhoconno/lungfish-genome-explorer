// DemultiplexCheckFailureWordsTests.swift - A failed check of the placed reads says what to try
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane W2-8, DEMUX-CHECK-FAILURE-NO-NEXT-STEP (S3). The check that puts each read of a run at a distance in
/// the row that fits it best read "Failed to parse cutadapt output" and a sentence of its own, and no sentence said what to
/// try. Each of its throws now ends in a next step, and the one that repeated read names cause names them. The check runs
/// on the outputs Cutadapt wrote, so each test writes them by hand, as `DemultiplexDualOffsetShiftTests+Reuse` does.
final class DemultiplexCheckFailureWordsTests: XCTestCase {
    typealias Reads = [(name: String, sequence: String)]
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("check-words-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// A FASTQ file of `reads`, each a name and a sequence with a quality line of `I`.
    private func write(_ reads: Reads, to path: String) throws -> URL {
        let url = folder.appendingPathComponent(path)
        let text = reads.map { "@\($0.name)\n\($0.sequence)\n+\n\(String(repeating: "I", count: $0.sequence.count))\n" }.joined()
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func fit() throws -> AnchoredOffsetFit {
        let lines = ">X-1\n^N{3}TGGGCGAA...AGGAGTTAN{3}$\n>X-5\n^N{3}TGGGCGAA...GTAAGGAGN{3}$\n"
        return try XCTUnwrap(AnchoredOffsetFit(adapterFASTA: lines, rowOf: { $0 }, errorRate: 0.15, indels: true))
    }

    /// The words of the error the check throws on `input` and the outputs Cutadapt wrote, `outputs` by file name.
    private func failureWords(input: Reads, outputs: [String: Reads]) throws -> String {
        let inputURL = try write(input, to: "reads.fastq")
        let outputDirectory = folder.appendingPathComponent("outputs", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        for (file, reads) in outputs { _ = try write(reads, to: "outputs/\(file)") }
        do {
            _ = try DemultiplexOffsetShiftPass(
                inputFASTQ: inputURL, outputDirectory: outputDirectory, unassignedName: "unassigned", fit: try fit(), trims: true
            ).run()
        } catch let error as DemultiplexError {
            return try XCTUnwrap(error.errorDescription)
        }
        XCTFail("the check passed, so it did not fail as the fixture intends")
        return ""
    }

    /// Two reads of the input are named `n`. Cutadapt put the first in `b` and the second in `a`, and the check, which tells
    /// reads of one name apart by their bases, took the first for the second, since the bases of the second sit inside the
    /// first. It then found no output that holds the read `p`. Base: the words end at "could not be checked".
    func testARepeatedReadNameFailsTheCheckInWordsThatNameRepeatedNames() throws {
        let words = try failureWords(
            input: [("n", "CCACGTACGTCC"), ("p", "GGTTAACCGGTT"), ("n", "GGCGTACGAA")],
            outputs: [
                "a.fastq": [("n", "CGTACG")],
                "b.fastq": [("n", "ACGTACGT"), ("p", "GGTTAACCGGTT")],
            ]
        )
        XCTAssertTrue(words.contains("do not hold input record 2"), "the throw is the first of the check: \(words)")
        XCTAssertTrue(words.contains("Repeated read names in the input cause this"), words)
        XCTAssertTrue(words.hasSuffix("Give each read a unique name and run again."), words)
    }

    /// A line that is not anchored at the read ends cannot be checked. The run writes anchored lines, so this is a fault of
    /// the run and not of the reads, and the way forward is a run with no distance, which does not use the check.
    func testALineNotAnchoredAtTheReadEndsFailsTheCheckWithAWayForward() throws {
        let adapters = folder.appendingPathComponent("adapters.fasta")
        try ">X-1\nTGGGCGAA\n".write(to: adapters, atomically: true, encoding: .utf8)
        let config = DemultiplexConfig(
            inputURL: folder.appendingPathComponent("reads.fastq"), barcodeKit: BarcodeKitRegistry.truseqSingleA,
            outputDirectory: folder.appendingPathComponent("out", isDirectory: true), barcodeLocation: .fivePrime,
            errorRate: 0.15, maxDistanceFrom5Prime: 1
        )
        XCTAssertThrowsError(try DemultiplexingPipeline().placeReadsByFewestErrors(
            of: config.inputURL, in: folder, adapterFASTA: adapters, config: config, keepsTrimPositions: false
        )) { error in
            let words = (error as? DemultiplexError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(words.contains("not anchored at the read ends"), "the throw is the first of the check: \(words)")
            XCTAssertTrue(words.contains("Run it again with the 5' Distance and 3' Distance at 0"), words)
            XCTAssertTrue(words.contains("--max-distance-5prime and --max-distance-3prime"), words)
        }
    }

    /// An output that holds a record the input does not. Base: the words end at "after 1 input records".
    func testAnOutputWithARecordTheInputLacksFailsTheCheckWithAWayForward() throws {
        let words = try failureWords(
            input: [("n1", "ACGTACGTAC")],
            outputs: ["a.fastq": [("n1", "ACGTACGTAC"), ("extra", "ACGTACGTAC")]]
        )
        XCTAssertTrue(words.contains("output holds records that the input does not, after 1 input records"), words)
        XCTAssertTrue(words.contains("Run it again, and if it stops the same way, run it with the 5' Distance and 3' Distance at 0"), words)
        // W2-8-UX SF3. The message never named "this check", so its tail names the check in its own words.
        XCTAssertTrue(
            words.contains("which does not check the placed reads (on the command line, --max-distance-5prime and --max-distance-3prime)"),
            words
        )
        XCTAssertFalse(words.contains("use this check"), "no tail points to a check this message never named: \(words)")
    }
}
