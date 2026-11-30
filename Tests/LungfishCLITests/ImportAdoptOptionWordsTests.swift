// ImportAdoptOptionWordsTests.swift - the adopts refuse an option in words that are true of it (backlog-zero lane X2-3, IMPORT-RNASEQ-ADOPT-NOT-HOST-BAM-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCLI

/// IMPORT-RNASEQ-ADOPT-NOT-HOST-BAM-WORDS: `import rnaseq --adopt` refused `--not-host-bam` as "the plan the run followed
/// fixed it". A plan fixes no BAM, and the adopt reads none, so the words were false for it. The same phrase stands in
/// `import fastq --adopt`, where each option it names is one that the adopt takes from the plan (`ExecutorRunAdoption.importConfig`,
/// "The import's configuration as the plan fixed it"), or from the recipe the plan names, so those words are true.
final class ImportAdoptOptionWordsTests: XCTestCase {
    func testTheRNASeqAdoptRefusesNotHostBAMBecauseItReadsNoBAM() throws {
        let command = try ImportCommand.RNASeqSubcommand.parse(
            ["/returned", "--adopt", "--project", "/project", "--name", "run", "--not-host-bam", "S1=/runs/S1.bam"])
        XCTAssertEqual(command.adoptRefusal, "--not-host-bam cannot be used with --adopt, because the adopt reads no BAM.")
    }

    /// The other options of the RNA-seq adopt keep the reason each already had.
    func testTheOtherRNASeqAdoptOptionsKeepTheirOwnReasons() throws {
        let base = ["/returned", "--adopt", "--project", "/project", "--name", "run"]
        let cases: [(arguments: [String], sentence: String)] = [
            (["--tx2gene", "/t.tsv"], "--tx2gene cannot be used with --adopt, because the adopt sums genes through the table of the plan's reference set."),
            (["--samples", "/s.tsv"], "--samples cannot be used with --adopt, because the plan names each sample."),
            (["--unit", "reads"], "--unit cannot be used with --adopt, because the plan's counting tool states its own unit."),
            (["--reference-set", "/set"],
             "--reference-set cannot be used with --adopt, because the plan names its reference set, which the adopt reads in the storage root."),
        ]
        for (arguments, sentence) in cases {
            XCTAssertEqual(try ImportCommand.RNASeqSubcommand.parse(base + arguments).adoptRefusal, sentence)
        }
    }

    /// Each setting of `import fastq --adopt` that the phrase names is one the adopt takes from the plan, so the phrase
    /// stays. This pins the words, so that a change to them is a change that is checked against the adopt again.
    func testTheFastqAdoptKeepsThePlanFixedReasonForEachSettingThePlanFixes() throws {
        // The leaf is parsed alone, since parsing the whole command tree for each option takes seconds in a debug build.
        let base = ["/data/returned/S", "--adopt", "--project", "/data/Project.lungfish"]
        let options: [(arguments: [String], option: String)] = [
            (["--platform", "illumina"], "--platform"), (["--pairing", "paired"], "--pairing"),
            (["--quality-binning", "none"], "--quality-binning"), (["--compression", "fast"], "--compression"),
            (["--recipe", "vsp2"], "--recipe"), (["--remove-duplicates"], "--remove-duplicates"),
            (["--no-remove-ribosomal-rna"], "--remove-ribosomal-rna"), (["--no-optimize-storage"], "--no-optimize-storage"),
            (["--clumping-tool", "bbtools"], "--clumping-tool"), (["--clumpify-heap-gb", "8"], "--clumpify-heap-gb"),
            (["--threads", "4"], "--threads"),
        ]
        for (arguments, option) in options {
            let command = try ImportCommand.FastqSubcommand.parse(base + arguments)
            XCTAssertEqual(command.adoptRefusal, "\(option) cannot be used with --adopt, because the plan the run followed fixed it.")
        }
    }
}
