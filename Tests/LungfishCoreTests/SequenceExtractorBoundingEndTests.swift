// SequenceExtractorBoundingEndTests.swift - The 3' flank starts after the last base of the feature (EXTRACT-FLANK-BOUNDING-END)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// A multi-part feature ends where its farthest part ends. `boundingEnd` took the end of the part that starts last, so
/// when an earlier part reaches farther (a part that holds a later one) the 3' flank started inside the feature and the
/// extracted sequence stopped short of the feature's last base.
final class SequenceExtractorBoundingEndTests: XCTestCase {
    private let genome = String(repeating: "ACGTTGCAAC", count: 10)   // 100 bases

    /// Two parts. The first is bases 20 to 60 and the second, which starts later, lies inside it at 30 to 40.
    private func request(concatenateExons: Bool) -> ExtractionRequest {
        let annotation = SequenceAnnotation(
            type: .mRNA, name: "Nested", chromosome: "chr1",
            intervals: [AnnotationInterval(start: 20, end: 60), AnnotationInterval(start: 30, end: 40)],
            strand: .forward
        )
        return ExtractionRequest(source: .annotation(annotation), flank5Prime: 0, flank3Prime: 5, concatenateExons: concatenateExons)
    }

    private func bases(_ start: Int, _ end: Int) -> String {
        String(genome.dropFirst(start).prefix(end - start))
    }

    /// The whole feature and the 5 bases after its last base, bases 20 to 65.
    func testWholeRegionExtractionEndsFlankBasesAfterTheFarthestPart() throws {
        let provider: SequenceExtractor.SequenceProvider = { [genome] _, start, end in
            String(genome.dropFirst(start).prefix(end - start))
        }

        let result = try SequenceExtractor.extract(
            request: request(concatenateExons: false), sequenceProvider: provider, chromosomeLength: 100
        )

        XCTAssertEqual(result.nucleotideSequence, bases(20, 65), "The 3' flank must start at base 60, after the feature.")
    }

    /// The flank of a spliced extraction is read from the farthest end, bases 60 to 65, and no part of the feature is
    /// read as a flank.
    func testSplicedExtractionReadsTheFlankFromTheFarthestEnd() throws {
        let log = RangeLog()
        let provider: SequenceExtractor.SequenceProvider = { [genome] _, start, end in
            log.add(start, end)
            return String(genome.dropFirst(start).prefix(end - start))
        }

        let result = try SequenceExtractor.extract(
            request: request(concatenateExons: true), sequenceProvider: provider, chromosomeLength: 100
        )

        XCTAssertTrue(log.ranges.contains([60, 65]), "The 3' flank must be read at 60 to 65, not at \(log.ranges).")
        XCTAssertTrue(result.nucleotideSequence.hasSuffix(bases(60, 65)))
    }
}

/// The ranges a provider was asked for. The provider may run on any thread, so the list sits behind a lock.
private final class RangeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [[Int]] = []

    func add(_ start: Int, _ end: Int) {
        lock.lock()
        defer { lock.unlock() }
        stored.append([start, end])
    }

    var ranges: [[Int]] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
