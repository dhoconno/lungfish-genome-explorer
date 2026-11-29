// DemultiplexCapClampedLinesWordsTests.swift - The refusal of too many search lines counts the lines it refuses
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane W2-8, DEMUX-CAP-CLAMPED-LINES-WORDS (S4). Past a distance of 6,000 the run is refused on the lines
/// counted with each distance clamped to the cap, and its words printed that clamped count as the count, so 96 pairs at
/// `Int.max` read "takes 6,914,304,192 Cutadapt search lines". The decision keeps the clamp. The words count the lines
/// without it and say "more than" when the count overflows.
final class DemultiplexCapClampedLinesWordsTests: XCTestCase {
    /// The words of the refusal for 96 pairs, 192 strands, at Both Ends with these distances.
    private func refusalWords(fivePrime: Int, threePrime: Int) throws -> String {
        let config = DemultiplexConfig(
            inputURL: URL(fileURLWithPath: "/tmp/reads.fastq"), barcodeKit: BarcodeKitRegistry.truseqHTDual,
            outputDirectory: URL(fileURLWithPath: "/tmp/demux-out"), barcodeLocation: .bothEnds, errorRate: 0.15,
            maxDistanceFrom5Prime: fivePrime, maxDistanceFrom3Prime: threePrime
        )
        do {
            try DemultiplexingPipeline().requireSearchLinesWithinCap(config: config, pairs: 96, strands: 192)
        } catch let error as DemultiplexError {
            return try XCTUnwrap(error.errorDescription)
        }
        XCTFail("96 pairs at \(fivePrime) and \(threePrime) are more than the cap, so the run must be refused")
        return ""
    }

    /// Base: "takes 6,914,304,192 Cutadapt search lines", the lines of 6,000 and 6,000 bases clamped.
    func testADistanceOfIntMaxIsRefusedWithMoreThanTheLargestCountNotTheClampedCount() throws {
        let words = try refusalWords(fivePrime: Int.max, threePrime: Int.max)
        XCTAssertFalse(words.contains("6,914,304,192"), words)
        XCTAssertTrue(words.contains("takes more than 9,223,372,036,854,775,807 Cutadapt search lines"), words)
    }

    /// 100,000 and 100,000 bases give 192 x 100,001 x 100,001 = 1,920,038,400,192 lines, which fit in an Int, so the words
    /// print them whole. Base: the clamped count.
    func testACountThatFitsAnIntIsPrintedWholeNotClamped() throws {
        let words = try refusalWords(fivePrime: 100_000, threePrime: 100_000)
        XCTAssertFalse(words.contains("6,914,304,192"), words)
        XCTAssertTrue(words.contains("takes 1,920,038,400,192 Cutadapt search lines"), words)
    }
}
