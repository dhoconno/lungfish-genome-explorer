// RNASeqCellMapComputeMemoryWordsTests.swift - The memory refusal of rnaseq cell-map compute offers only steps that exist (backlog-zero lane W4-3, row CELLMAP-COMPUTE-MEMORY-CHOOSE-FEWER)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The command takes a whole result and has no way to take fewer of its cells, so the refusal keeps the Mac with more memory
// and Import Embedding, the two steps a person has, and drops "Choose fewer cells".

import XCTest
@testable import LungfishWorkflow

final class RNASeqCellMapComputeMemoryWordsTests: XCTestCase {
    func testTheMemoryRefusalOffersNoStepThatDoesNotExist() {
        let prediction = RNASeqCellMapCompute.MemoryPrediction(cells: 152_425, entries: 164_171_876, physicalMemory: 16 << 30)
        let words = RNASeqCellMapComputeRefusal.memory(prediction).errorDescription ?? ""
        XCTAssertFalse(words.contains("fewer cells"), words)
        XCTAssertTrue(words.hasSuffix("Use a Mac with more memory, or compute the embedding elsewhere and bring it in with Import Embedding."), words)
    }
}
