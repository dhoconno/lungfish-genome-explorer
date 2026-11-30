// ImportRNASeqAdoptGenomeTests.swift - `import rnaseq --adopt` takes the genomes of a two-genome single-cell reference
// (Backlog zero lane W13-7, SOLO-ADOPT-HGMM-GENOMES-NOT-NAMED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCLI

final class ImportRNASeqAdoptGenomeTests: XCTestCase {
    private func parse(_ extra: [String]) throws -> ImportCommand.RNASeqSubcommand {
        try ImportCommand.RNASeqSubcommand.parse(["/returned", "--adopt", "--project", "/project", "--name", "hgmm"] + extra)
    }

    /// The plan of a STARsolo run names no genome, so the genomes of the hgmm_1k_v3 return (hg19 and mm10) are the
    /// person's to name, as `import rnaseq` takes them. The adopt must not refuse them for "the plan fixed it".
    func testAdoptTakesTheGenomesOfATwoGenomeReference() throws {
        let command = try parse(["--genome", "hg19", "--genome", "mm10"])
        XCTAssertEqual(command.genomes, ["hg19", "mm10"])
        XCTAssertNil(command.adoptRefusal)
    }

    /// The options that set a count stay refused, each in the one sentence that names the option and why.
    func testAdoptStillRefusesAnOptionThatSetsACountAndSaysWhy() throws {
        XCTAssertEqual(
            try parse(["--unit", "reads"]).adoptRefusal,
            "--unit cannot be used with --adopt, because the plan's counting tool states its own unit.")
    }
}
