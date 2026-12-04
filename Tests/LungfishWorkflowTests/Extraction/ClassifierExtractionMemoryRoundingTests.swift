// ClassifierExtractionMemoryRoundingTests.swift - The memory refusal's two figures differ at the half-memory boundary
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X14-4, row READID-MEM-REFUSAL-DIGITS (S4). The refusal says "needs about N GB of memory, more than half
// of this Mac's M GB". At the boundary the need, rounded to the figures `MemoryWords` shows, read as exactly half of the
// Mac's memory ("about 8 GB, more than half of this Mac's 16 GB"). The need is now rounded up to the shown precision.

import XCTest
@testable import LungfishWorkflow

final class ClassifierExtractionMemoryRoundingTests: XCTestCase {
    private let gigabyte: UInt64 = 1 << 30

    private func words(needed: UInt64, physical: UInt64) -> String {
        ClassifierExtractionError.extractionTooLargeForMemory(
            reads: 1_000_000, taxon: "Homo sapiens", neededBytes: needed, physicalMemoryBytes: physical
        ).errorDescription ?? ""
    }

    /// Eight gigabytes and 40 million bytes on a 16 GB Mac read "about 8 GB" before, which is the half it must exceed.
    func testAFigureJustOverHalfOfTheMemoryDoesNotReadAsHalf() {
        let text = words(needed: 8 * gigabyte + 40_000_000, physical: 16 * gigabyte)
        XCTAssertTrue(text.contains("needs about 8.1 GB of memory, more than half of this Mac's 16 GB"), text)
    }

    /// From 10 GB the figure has no decimal, so a need just over half of a 20 GB Mac rounds up to the next whole gigabyte.
    func testAFigureJustOverHalfOfTenOrMoreGigabytesRoundsUpToTheNextWholeGigabyte() {
        let text = words(needed: 10 * gigabyte + 1_000_000, physical: 20 * gigabyte)
        XCTAssertTrue(text.contains("needs about 11 GB of memory, more than half of this Mac's 20 GB"), text)
    }

    /// A need that is already a whole figure is worded as it was.
    func testAWholeFigureReadsAsItDid() {
        XCTAssertTrue(words(needed: 12 * gigabyte, physical: 16 * gigabyte)
            .contains("needs about 12 GB of memory, more than half of this Mac's 16 GB"))
        XCTAssertTrue(words(needed: 5 * gigabyte, physical: 8 * gigabyte)
            .contains("needs about 5 GB of memory, more than half of this Mac's 8 GB"))
    }
}
