// AffectedResultsTests.swift - The table of results an earlier build made wrong and its matcher
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

final class AffectedResultsTests: XCTestCase {
    /// The builds of the published releases from Stable 2026.10.27 on, each the commit count of its packaged commit,
    /// and 2026.9.52 (`git rev-list --count v2026.9.52`), the last build without the older Viral Recon lineage fix.
    private let publishedBuilds: Set<Int> = [
        5442, 11609, 11807, 12045, 12518, 12591, 12803, 12818, 12859, 12962, 12972, 13190, 13300, 13603, 13672, 13764,
        13924, 14072, 14223, 14707, 14772, 15171, 15188, 15190, 15276, 15288, 17377, 18076, 18222, 18228, 18372, 18407,
        18532, 18650, 18678, 18689, 18695, 18697,
    ]

    private func version(_ build: Int) -> String { "Lungfish 2026.10.29 (\(build))" }

    /// The rows of the S1 fixes of 5.6 (`AffectedResults.loosePairAndImportRows`). They hold every build up to 14072 or
    /// 14223 and have their own pins (`AffectedResultsLoosePairAndImportTests`), so the pins of the older rows here leave
    /// them out.
    private static let rowsOf56: Set<String> = [
        "TAXTRIAGE-BUNDLE-NAMES-PAIRED", "GROUPER-CROSS-FOLDER-PAIR", "LOOSE-PAIR-SHORT-MATE", "LOOSE-PAIR-OUT-OF-STEP",
        "CZID-REAL-EXPORT-FORMAT", "FASTQ-INGEST-PAIR-NO-MATE-CHECK", "RIBODETECTOR-TWO-FILES-NO-MATE-CHECK",
        "DEACON-RIBO-TWO-FILES-NO-MATE-CHECK",
    ]

    /// The rows of the S1 sweep (`AffectedResults.s1SweepRows`). They hold every build up to 14223 and have their own pins
    /// (`AffectedResultsS1SweepTests`), so the pins of the older rows here leave them out too.
    private static let rowsOfS1Sweep = Set(AffectedResults.s1SweepRows.map(\.backlogID))

    /// The rows from the sweep of 2026-11-28 on (`AffectedResults.sweep20261128Rows`), with their own pins
    /// (`AffectedResultsSweep20261128Tests`, `AffectedResultsGeneiousImportTests`).
    private static let rowsOfSweep20261128 = Set(AffectedResults.sweep20261128Rows.map(\.backlogID))

    private func olderRows(_ ids: [String]) -> [String] {
        ids.filter { !Self.rowsOf56.contains($0) && !Self.rowsOfS1Sweep.contains($0) && !Self.rowsOfSweep20261128.contains($0) }
    }

    /// Every row a build holds for `kind`, in table order.
    private func allIDs(_ build: Int, _ kind: AffectedResultKind) -> [String] {
        AffectedResults.rows(forAppVersion: version(build), kind: kind).map(\.backlogID)
    }

    /// The older rows a build holds for `kind`, in table order.
    private func ids(_ build: Int, _ kind: AffectedResultKind) -> [String] { olderRows(allIDs(build, kind)) }

    func testTheBuildIsTheNumberInBracketsAndNothingElse() {
        XCTAssertEqual(AffectedResults.build(fromAppVersion: "Lungfish 2026.10.29 (12045)"), 12045)
        for text in ["Lungfish 2026.11.7 (dev)", "Lungfish 2026.11.7", "Lungfish fixture", "Lungfish 1.0 ()",
                     "Lungfish 1.0 (12a)", "Lungfish 1.0 (-5)", "", "(12045"] {
            XCTAssertNil(AffectedResults.build(fromAppVersion: text), text)
        }
        XCTAssertNil(AffectedResults.build(fromAppVersion: nil))
    }

    func testARecordOfAnAffectedBuildMatchesTheRowsOfItsKind() {
        // Stable 2026.10.29 counted TaxTriage Reads on the first reference only and could fit a sibling's BAM.
        let taxTriage = ids(12045, .taxTriage)
        XCTAssertTrue(taxTriage.contains("TTREADS"))
        XCTAssertTrue(taxTriage.contains("BUILDDB-BAM-FIT"))
        XCTAssertFalse(taxTriage.contains("NAOMGS-UNALIGNED-MATE-HIT"), "that row speaks about another kind")
        XCTAssertTrue(ids(12045, .naoMgs).contains("NAOMGS-UNALIGNED-MATE-HIT"))
        XCTAssertFalse(ids(12045, .assembly).contains("ASSEMBLY-RECORDED-PATH"), "that row ends at 11807")
        XCTAssertTrue(ids(11807, .assembly).contains("ASSEMBLY-RECORDED-PATH"))
    }

    func testTheBuildBeforeTheFirstAndAfterTheLastDoNotMatch() {
        func holdsBAMFit(_ build: Int) -> Bool { ids(build, .taxTriage).contains("BUILDDB-BAM-FIT") }
        XCTAssertFalse(holdsBAMFit(2978), "one build before the commit that brought the defect in")
        XCTAssertTrue(holdsBAMFit(2979))
        XCTAssertTrue(holdsBAMFit(12859), "Preview 2026.11.5, the last build without the fix")
        XCTAssertFalse(holdsBAMFit(12860))
        XCTAssertEqual(ids(12962, .taxTriage), ["BLAST-ESVIRITU-FIRST-WORD"], "Preview 2026.11.6 lacks only the BLAST first-word fix")
        XCTAssertEqual(ids(12972, .taxTriage), ["BLAST-ESVIRITU-FIRST-WORD"], "Stable 2026.11.7 lacks only the BLAST first-word fix")
        XCTAssertFalse(ids(11610, .nvd).contains("NVD-UNIQUE-READS-DOUBLE-COUNT"), "that row ends at Stable 2026.10.27")
        XCTAssertTrue(ids(11609, .nvd).contains("NVD-UNIQUE-READS-DOUBLE-COUNT"))
    }

    func testEveryRowHoldsItsOwnBoundsAndNothingBeyond() {
        for row in AffectedResults.rows {
            XCTAssertTrue(row.holds(build: row.lastBuild), row.backlogID)
            XCTAssertFalse(row.holds(build: row.lastBuild + 1), row.backlogID)
            if let first = row.firstBuild {
                XCTAssertTrue(row.holds(build: first), row.backlogID)
                XCTAssertFalse(row.holds(build: first - 1), row.backlogID)
            }
            for kind in row.kinds {
                XCTAssertTrue(allIDs(row.lastBuild, kind).contains(row.backlogID), "\(row.backlogID) \(kind)")
                XCTAssertFalse(allIDs(row.lastBuild + 1, kind).contains(row.backlogID), "\(row.backlogID) \(kind)")
            }
        }
    }

    func testADevBuildOrNoBuildMatchesNothing() {
        for kind in AffectedResultKind.allCases {
            XCTAssertEqual(AffectedResults.rows(forAppVersion: "Lungfish 2026.11.7 (dev)", kind: kind), [], "\(kind)")
            XCTAssertEqual(AffectedResults.rows(forAppVersion: "Lungfish 2026.11.7", kind: kind), [], "\(kind)")
            XCTAssertEqual(AffectedResults.rows(forAppVersion: "", kind: kind), [], "\(kind)")
            XCTAssertEqual(AffectedResults.rows(forAppVersion: nil, kind: kind), [], "\(kind)")
        }
    }

    func testARecordIsReadThroughItsRuntimeIdentity() {
        var affected = ProvenanceEnvelope.fixture()
        affected.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.10.29 (12045)")
        XCTAssertTrue(AffectedResults.rows(for: affected, kind: .taxTriage).contains { $0.backlogID == "TTREADS" })

        var current = ProvenanceEnvelope.fixture()
        current.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.7 (12972)")
        XCTAssertEqual(olderRows(AffectedResults.rows(for: current, kind: .taxTriage).map(\.backlogID)), ["BLAST-ESVIRITU-FIRST-WORD"])

        var dev = ProvenanceEnvelope.fixture()
        dev.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.7 (dev)")
        XCTAssertEqual(AffectedResults.rows(for: dev, kind: .taxTriage), [])
    }

    func testTheTableIsWellFormed() {
        let rows = AffectedResults.rows
        let newestPublished = AffectedResults.publishedReleases.last?.build ?? 0
        XCTAssertEqual(Set(rows.map(\.backlogID)).count, rows.count, "one row for each backlog id")
        for row in rows {
            XCTAssertFalse(row.kinds.isEmpty, row.backlogID)
            XCTAssertTrue(publishedBuilds.contains(row.lastBuild),
                          "\(row.backlogID) ends at the newest published build that lacks the fix")
            // A row may end at the newest published build when no release holds its fix yet (the Viral Recon prefix
            // match), and never beyond it.
            XCTAssertLessThanOrEqual(row.lastBuild, newestPublished, "\(row.backlogID) ends at a published build")
            if let first = row.firstBuild { XCTAssertLessThanOrEqual(first, row.lastBuild, row.backlogID) }
            XCTAssertNotNil(row.fixCommit.range(of: "^[0-9a-f]{9}$", options: .regularExpression), row.backlogID)
            for words in [row.sentence, row.whatToDo] {
                XCTAssertTrue(words.hasSuffix("."), row.backlogID)
                XCTAssertFalse(words.contains("\u{2014}") || words.contains(";") || words.contains(":"),
                               "\(row.backlogID) follows the prose rules")
                XCTAssertEqual(words.components(separatedBy: ". ").count, 1, "\(row.backlogID) is one sentence")
            }
            XCTAssertEqual(row.words, row.sentence + " " + row.whatToDo)
        }
    }

    // Trust session FIX-VR review BIO, section 4, ruling 5. SAD sets one row for each fix of an S1. The older, wider
    // copy (every sample of a batch took every sample's lineage tables) and the prefix match (S1 took S1.1's) are two
    // fixes with two build spans that do not overlap. No Viral Recon file names a build yet, so no record can show
    // either row until AFFECTED-VIRALRECON-NO-BUILD is done. The read-order row (VIRALRECON-READ-ORDER, FIX-F5)
    // shares the kind and has its own test, so this one counts the two lineage rows only.
    func testTheTwoViralReconLineageRowsHoldTheirOwnBuilds() throws {
        let rows = AffectedResults.rows.filter { $0.kinds.contains(.viralRecon) && $0.backlogID.hasPrefix("VIRALRECON-LINEAGE") }
        func lineageIDs(_ build: Int) -> [String] { ids(build, .viralRecon).filter { $0.hasPrefix("VIRALRECON-LINEAGE") } }
        XCTAssertEqual(Set(rows.map(\.backlogID)), ["VIRALRECON-LINEAGE-PREFIX", "VIRALRECON-LINEAGE-ALL-SAMPLES"])
        let prefix = try XCTUnwrap(rows.first { $0.backlogID == "VIRALRECON-LINEAGE-PREFIX" })
        let allSamples = try XCTUnwrap(rows.first { $0.backlogID == "VIRALRECON-LINEAGE-ALL-SAMPLES" })
        XCTAssertEqual(prefix.kinds, [.viralRecon])
        XCTAssertEqual(allSamples.kinds, [.viralRecon])
        XCTAssertEqual(prefix.firstBuild, 5524, "8739d18dd, which brought the prefix match in")
        XCTAssertEqual(prefix.lastBuild, 12972, "Stable 2026.11.7, the newest build, lacks the fix")
        XCTAssertEqual(allSamples.firstBuild, 4400, "0f8b6d1dd, the batch ingest")
        XCTAssertEqual(allSamples.lastBuild, 5442, "2026.9.52, the newest build before 8739d18dd")
        XCTAssertEqual(allSamples.fixCommit, "8739d18dd")

        XCTAssertEqual(lineageIDs(4399), [])
        XCTAssertEqual(lineageIDs(4400), ["VIRALRECON-LINEAGE-ALL-SAMPLES"])
        XCTAssertEqual(lineageIDs(5442), ["VIRALRECON-LINEAGE-ALL-SAMPLES"])
        XCTAssertEqual(lineageIDs(5524), ["VIRALRECON-LINEAGE-PREFIX"])
        XCTAssertEqual(lineageIDs(12972), ["VIRALRECON-LINEAGE-PREFIX"], "Stable 2026.11.7")
        XCTAssertEqual(lineageIDs(12973), [])
        for kind in AffectedResultKind.allCases where kind != .viralRecon {
            XCTAssertFalse(ids(5442, kind).contains("VIRALRECON-LINEAGE-ALL-SAMPLES"), "\(kind)")
            XCTAssertFalse(ids(12972, kind).contains("VIRALRECON-LINEAGE-PREFIX"), "\(kind)")
        }

        XCTAssertTrue(prefix.sentence.contains("such as S1.1 beside S1"), "the example needs the dotted name")
        XCTAssertTrue(prefix.whatToDo.hasPrefix("Run the batch again with this version"))
        XCTAssertEqual(allSamples.whatToDo, prefix.whatToDo, "the same redo line")
    }

    // Trust session FIX-F5 review BIO, SF-2. F5 (viralrecon got the reads in the order the import stored them) holds
    // a Viral Recon result made from the first Viral Recon commit to Stable 2026.11.7, a span that overlaps both
    // lineage rows.
    func testTheViralReconReadOrderRowHoldsItsBuilds() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "VIRALRECON-READ-ORDER" })
        XCTAssertEqual(row.kinds, [.viralRecon])
        XCTAssertEqual(row.firstBuild, 1618, "be56a5d8e, the first Viral Recon commit")
        XCTAssertEqual(row.lastBuild, 12972, "Stable 2026.11.7, the newest build, lacks the fix")

        XCTAssertEqual(ids(1617, .viralRecon), [])
        // VIRALRECON-SE-ADAPTER-GUESS (VR-SE-ADAPTERS) starts at the same build and ends at Preview 2026.11.11 (13672).
        let singleEnd = "VIRALRECON-SE-ADAPTER-GUESS"
        let held: Set = ["VIRALRECON-LINEAGE-PREFIX", "VIRALRECON-READ-ORDER", singleEnd]
        XCTAssertEqual(ids(1618, .viralRecon), ["VIRALRECON-READ-ORDER", singleEnd])
        XCTAssertEqual(Set(ids(5524, .viralRecon)), held)
        XCTAssertEqual(Set(ids(12972, .viralRecon)), held, "Stable 2026.11.7")
        XCTAssertEqual(ids(12973, .viralRecon), [singleEnd], "the read-order row ends at Stable 2026.11.7")
        for kind in AffectedResultKind.allCases where kind != .viralRecon {
            XCTAssertFalse(ids(12972, kind).contains("VIRALRECON-READ-ORDER"), "\(kind)")
        }

        XCTAssertTrue(row.sentence.contains("the reads in the order the import stored them"))
        XCTAssertTrue(row.whatToDo.hasPrefix("Run Viral Recon again on the same samples with this version"))
    }

    // Trust session FIX-F6 review BIO, final affected row. IVAR-CODON-MERGE holds iVar Call Variants from the build
    // that wired the converter in (7bc9c34bf, 1728) to Stable 2026.11.7, and no other kind.
    func testTheIVarCodonMergeRowHoldsItsBuilds() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "IVAR-CODON-MERGE" })
        XCTAssertEqual(row.kinds, [.variantCallsWithCodonMerging], "iVar calls whose step got an annotation file")
        XCTAssertEqual(ids(1727, .variantCallsWithCodonMerging), [])
        XCTAssertEqual(ids(1728, .variantCallsWithCodonMerging), ["IVAR-CODON-MERGE"])
        // Lane AFF4B's CDS row holds the same kind from 4974 to 18228 (the -g file came from the database exporter).
        let cdsPhase = "GFF3-EXPORT-CDS-PHASE-ACROSS-ORIGIN"
        XCTAssertEqual(ids(12972, .variantCallsWithCodonMerging), ["IVAR-CODON-MERGE", cdsPhase], "Stable 2026.11.7")
        XCTAssertEqual(ids(12973, .variantCallsWithCodonMerging), [cdsPhase])
    }

    // Trust session FIX-ESV review BIO, fold 1. ESV-STAGING-SYMBOL-NAMES holds an EsViritu result from the build that
    // brought in the spaces-in-path staging (a9762b9fd, 520) to Stable 2026.11.7, and no other kind. The table matches
    // by build alone, so the sentence says "could" and names the two conditions that the record can show.
    func testTheEsVirituStagingRowHoldsItsBuilds() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "ESV-STAGING-SYMBOL-NAMES" })
        XCTAssertEqual(row.kinds, [.esViritu])
        XCTAssertEqual(row.firstBuild, 520, "a9762b9fd, the spaces-in-path staging")
        XCTAssertEqual(row.lastBuild, 12972, "Stable 2026.11.7, the newest build, lacks the fix")
        XCTAssertFalse(ids(519, .esViritu).contains(row.backlogID))
        XCTAssertTrue(ids(520, .esViritu).contains(row.backlogID))
        XCTAssertTrue(ids(12972, .esViritu).contains(row.backlogID), "Stable 2026.11.7")
        XCTAssertFalse(ids(12973, .esViritu).contains(row.backlogID))
        for kind in AffectedResultKind.allCases where kind != .esViritu {
            XCTAssertFalse(ids(12972, kind).contains(row.backlogID), "\(kind)")
        }

        XCTAssertTrue(row.sentence.contains("the second of two input files of one name twice and the first not at all"))
        XCTAssertTrue(row.sentence.contains("a folder in the input or output path held a space"))
        XCTAssertTrue(row.whatToDo.hasPrefix("If this sample had two input files of the same name"))
        XCTAssertTrue(row.whatToDo.hasSuffix("run the sample again with this version."))
    }

    // Trust session FIX-TRIM review BIO, affected rows (5). FASTQ-TRIM-READ-ORDER holds a result of `fastq trim` or
    // `fastq adapter-trim` from the build that brought the clumped bundle order in (75c319483, 344) to Stable
    // 2026.11.7, and no other kind. The single-end Viral Recon rows are fixed by 2102ef1ef (landed as 3b0f0c233), so the
    // Viral Recon read-order row takes that hash in place of the F5 one.
    func testTheFastqTrimReadOrderRowHoldsItsBuilds() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "FASTQ-TRIM-READ-ORDER" })
        XCTAssertEqual(row.kinds, [.fastqTrim])
        XCTAssertEqual(row.firstBuild, 344, "75c319483")
        XCTAssertEqual(row.lastBuild, 12972, "Stable 2026.11.7, the newest build, lacks the fix")
        XCTAssertEqual(ids(343, .fastqTrim), [])
        XCTAssertTrue(ids(344, .fastqTrim).contains("FASTQ-TRIM-READ-ORDER"))
        XCTAssertTrue(ids(12972, .fastqTrim).contains("FASTQ-TRIM-READ-ORDER"), "Stable 2026.11.7")
        XCTAssertEqual(ids(12973, .fastqTrim), [])
        for kind in AffectedResultKind.allCases where kind != .fastqTrim {
            XCTAssertFalse(ids(12972, kind).contains(row.backlogID), "\(kind)")
        }
        // SE-NAMED-ADAPTERS review BIO, Q5: the row speaks about read pairs, and FASTQ-SE-ADAPTER-GUESS carries the
        // single reads, since the seeded order of 1cf7f7b28 did not cure them.
        XCTAssertTrue(row.sentence.contains("gave fastp the read pairs in the order the import stored them"))
        XCTAssertFalse(row.sentence.contains("single reads"))
        XCTAssertTrue(row.whatToDo.contains("or name your adapter in the trim dialog"))
        let viralRecon = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "VIRALRECON-READ-ORDER" })
        XCTAssertEqual(viralRecon.fixCommit, "3b0f0c233", "2102ef1ef, which fixed the single-end rows")
    }

    // Trust session SE-NAMED-ADAPTERS review BIO, part 4 Q5. FASTQ-SE-ADAPTER-GUESS holds a result of `fastq trim` or
    // `fastq adapter-trim` on single-end reads, from the build that brought the clumped bundle order in (75c319483,
    // 344) to Stable 2026.11.7, and no other kind. It shares the kind and the span of FASTQ-TRIM-READ-ORDER.
    func testTheFastqSingleReadAdapterGuessRowHoldsItsBuilds() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "FASTQ-SE-ADAPTER-GUESS" })
        XCTAssertEqual(row.kinds, [.fastqTrim])
        XCTAssertEqual(row.firstBuild, 344, "75c319483")
        XCTAssertEqual(row.lastBuild, 12972, "Stable 2026.11.7, the newest build, lacks the fix")
        let both: Set<String> = ["FASTQ-TRIM-READ-ORDER", "FASTQ-SE-ADAPTER-GUESS"]
        XCTAssertEqual(ids(343, .fastqTrim), [])
        XCTAssertEqual(Set(ids(344, .fastqTrim)), both)
        XCTAssertEqual(Set(ids(12972, .fastqTrim)), both, "Stable 2026.11.7")
        XCTAssertEqual(ids(12973, .fastqTrim), [])
        for kind in AffectedResultKind.allCases where kind != .fastqTrim {
            XCTAssertFalse(ids(12972, kind).contains(row.backlogID), "\(kind)")
        }
        XCTAssertTrue(row.sentence.contains("let fastp guess the adapter of single-end reads from the reads it saw first"))
        XCTAssertTrue(row.whatToDo.contains("which names the Illumina TruSeq, Nextera and small RNA adapters for single reads"))
        XCTAssertTrue(row.whatToDo.contains("or name your adapter in the trim dialog if your library used another"))
    }

    // Trust session RECIPE-NAMED-ADAPTERS review BIO, Q5. FASTQ-TRIM-RECIPE-READ-ORDER holds a FASTQ bundle made by an
    // import that ran a recipe's fastp step, from the build that brought the recipe steps in (a382f8b2b, 802) to Stable
    // 2026.11.7, and no other kind. Its fix is 1542f138d, landed as dbadae4f5. The Inspector maps no sidebar item to the
    // kind yet (AFFECTED-KINDS-NOT-MAPPED), so the row shows nothing in the app until it does.
    func testTheFastqRecipeReadOrderRowHoldsItsBuilds() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "FASTQ-TRIM-RECIPE-READ-ORDER" })
        XCTAssertEqual(row.kinds, [.fastqRecipeImport])
        XCTAssertEqual(row.firstBuild, 802, "a382f8b2b, the recipe step executors")
        XCTAssertEqual(row.lastBuild, 12972, "Stable 2026.11.7, the newest build, lacks the fix")
        XCTAssertEqual(row.fixCommit, "dbadae4f5", "1542f138d, which named the TruSeq pair")
        XCTAssertEqual(ids(801, .fastqRecipeImport), [])
        XCTAssertEqual(ids(802, .fastqRecipeImport), ["FASTQ-TRIM-RECIPE-READ-ORDER"])
        XCTAssertEqual(ids(12972, .fastqRecipeImport), ["FASTQ-TRIM-RECIPE-READ-ORDER"], "Stable 2026.11.7")
        XCTAssertEqual(ids(12973, .fastqRecipeImport), [])
        for kind in AffectedResultKind.allCases where kind != .fastqRecipeImport {
            XCTAssertFalse(ids(12972, kind).contains(row.backlogID), "\(kind)")
        }
        XCTAssertEqual(row.sentence, "If the reads you imported with this recipe were exported from a Lungfish bundle, the "
                       + "version that made this result let fastp choose the adapter from the order Lungfish had stored "
                       + "them in, which can leave adapter bases on some reads.")
        XCTAssertEqual(row.whatToDo, "Import the original sequencer files again with this version.")
    }

    // AFFECTED-KINDS-NOT-MAPPED, plan D5. DEMUX-GROUPED-DROPS-INPUTS holds a demultiplexing result up to Stable
    // 2026.11.7 (12972), since its fix 367ba1fed is first in v2026.11.8. The defect is older than any build a row names.
    func testTheGroupedDemultiplexRowHoldsItsBuilds() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "DEMUX-GROUPED-DROPS-INPUTS" })
        let demultiplex = try XCTUnwrap(AffectedResultKind(rawValue: "fastqDemultiplex"))
        // DEMUX-SATKIT: the narrower kind of a kit the floor cannot judge is a demultiplexing result too, and so is the
        // narrower kind of an Exact Bare run on barcodes in the read names (DEMUX-EXACTBARE-NAMES), and so is the narrower
        // kind of a custom dual kit searched anywhere in the read (DEMUX-DUAL-ANCHOR), and so is the narrower kind of a
        // custom dual kit searched at one read end (DEMUX-DUAL-BARE-REVERSE), and so is the narrower kind of a custom dual
        // kit whose two rows could swap (DEMUX-DUAL-FORM), and so is the narrower kind of a single-index kit searched at an
        // offset (DEMUX-SINGLE-OFFSET-SHIFT), and so is the narrower kind of a built-in dual kit searched at an offset
        // (DEMUX-LINKED-OFFSET-SHIFT), and so is the narrower kind of a dual kit whose gzip outputs shared a name
        // (DEMUX-SHARED-NAME-GZIP), read by its raw value so the pin builds at the base.
        XCTAssertEqual(row.kinds, [
            demultiplex, .fastqDemultiplexSaturatedKit, .fastqDemultiplexExactBareNames, .fastqDemultiplexDualSearchedAnywhere,
            .fastqDemultiplexDualOneEnd, try XCTUnwrap(AffectedResultKind(rawValue: "fastqDemultiplexDualFormSwap")),
            try XCTUnwrap(AffectedResultKind(rawValue: "fastqDemultiplexSingleOffset")),
            try XCTUnwrap(AffectedResultKind(rawValue: "fastqDemultiplexBuiltInDualOffset")),
            try XCTUnwrap(AffectedResultKind(rawValue: "fastqDemultiplexSharedNameGzip")),
        ])
        XCTAssertNil(row.firstBuild)
        XCTAssertEqual(row.lastBuild, 12972, "Stable 2026.11.7, the newest build, lacks the fix")
        XCTAssertEqual(row.fixCommit, "367ba1fed")
        XCTAssertEqual(row.sentence, "If you chose Grouped Result for more than one dataset, this demultiplexing run read "
                       + "only the first dataset, so the reads of the others are in none of the samples.")
        XCTAssertEqual(row.whatToDo, "If you did, run Demultiplex Barcodes again on all the datasets with this version, "
                       + "then delete this result.")
        // FASTQ-MOVED-ROOT-OTHER-SAMPLE (lane L8, F4) holds every kind of a demultiplexing record from build 409 to 18532,
        // so it shows after this row, and alone from 12973.
        let moved = "FASTQ-MOVED-ROOT-OTHER-SAMPLE"
        XCTAssertEqual(ids(4192, demultiplex), ["DEMUX-GROUPED-DROPS-INPUTS", moved], "2026.8.1, the first published build")
        XCTAssertEqual(ids(12972, demultiplex), ["DEMUX-GROUPED-DROPS-INPUTS", moved], "Stable 2026.11.7")
        XCTAssertEqual(ids(12973, demultiplex), [moved])
        for kind in AffectedResultKind.allCases where !row.kinds.contains(kind) {
            XCTAssertFalse(ids(12972, kind).contains(row.backlogID), "\(kind)")
        }
    }

    // MARK: - The kind a record names (AFFECTED-KINDS-NOT-MAPPED, plan D4)

    private func named(_ workflow: String, _ steps: [ProvenanceStep] = []) -> ProvenanceEnvelope {
        var record = ProvenanceEnvelope.fixture()
        record.workflowName = workflow
        record.steps = steps
        return record
    }

    private func step(_ tool: String, _ argv: [String], version: String = "1.0") -> ProvenanceStep {
        ProvenanceStep(toolName: tool, toolVersion: version, argv: argv, exitStatus: 0)
    }

    /// A record in `Tests/Fixtures`, read as the Inspector's lookup reads it.
    private func fixtureRecord(_ path: String) throws -> ProvenanceEnvelope {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(path)")
        return try XCTUnwrap(try ProvenanceEnvelopeReader.read(fromSidecar: url), path).envelope
    }

    func testAKindIsReadFromTheRootNameAndTheSteps() {
        typealias Name = AffectedResults.RecordName
        XCTAssertEqual(AffectedResults.kind(of: named(Name.fastqTrim)), .fastqTrim)
        XCTAssertEqual(AffectedResults.kind(of: named(Name.fastqAdapterTrim)), .fastqTrim)
        XCTAssertEqual(AffectedResults.kind(of: named(Name.fastqDemultiplex)), .fastqDemultiplex)
        XCTAssertNil(AffectedResults.kind(of: named("lungfish fastq quality-trim")), "quality-trim trims no adapter")
        let trimStep = step(Name.fastqTrim, ["fastp", "-i", "in.fq"])
        XCTAssertNil(AffectedResults.kind(of: named("lungfish.taxtriage.run", [trimStep])), "a trim step of another run")

        let guess = step("fastp", ["/opt/lge/env/bin/fastp", "-i", "r1.fq", "-I", "r2.fq", "--detect_adapter_for_pe"])
        let dedup = step("fastp", ["fastp", "-i", "r1.fq", "-I", "r2.fq", "-D", "-A", "-G", "-Q", "-L"])
        XCTAssertEqual(AffectedResults.kind(of: named(Name.fastqImport, [dedup, guess])), .fastqRecipeImport)
        XCTAssertNil(AffectedResults.kind(of: named(Name.fastqImport, [dedup])), "a fastp step that guesses no adapter")
        XCTAssertNil(AffectedResults.kind(of: named(Name.fastqImport)), "an import that ran no recipe fastp step")
        XCTAssertNil(AffectedResults.kind(of: named(Name.fastqTrim + " run", [guess])), "only the exact root name")

        XCTAssertEqual(AffectedResults.kind(of: named(Name.variantsCall, [step("ivar", ["ivar", "variants"])])), .variantCalls)
        XCTAssertNil(AffectedResults.kind(of: named(Name.variantsCall, [step("lofreq", ["lofreq", "call"])])))
        XCTAssertNil(AffectedResults.kind(of: named("Viral Recon", [step("ivar", ["ivar", "variants"])])),
                     "a Viral Recon run takes its kind from the Analyses metadata")
    }

    func testATrimThatNamedItsAdapterOrTurnedAdapterTrimmingOffIsNoKind() {
        typealias Name = AffectedResults.RecordName
        let adapter = "AGATCGGAAGAGC"
        /// A trim record whose writer kept `explicit` as its options (`FastqTrimSubcommand.swift:158-166`,
        /// `FastqAdapterTrimSubcommand.swift:85-89`).
        func trim(
            _ workflow: String, _ explicit: [String: ParameterValue], _ steps: [ProvenanceStep] = []
        ) -> ProvenanceEnvelope {
            var record = named(workflow, steps)
            record.options = ProvenanceOptions(explicit: explicit)
            return record
        }

        // fastp was handed its adapter, or told to trim none, so it had no adapter to guess.
        XCTAssertNil(AffectedResults.kind(of: trim(Name.fastqTrim, ["adapterSequence": .string(adapter)])),
                     "fastq trim with an adapter sequence")
        XCTAssertNil(AffectedResults.kind(of: trim(Name.fastqTrim, ["adapterTrimming": .boolean(false)])),
                     "fastq trim with adapter trimming off")
        XCTAssertNil(AffectedResults.kind(of: trim(Name.fastqAdapterTrim, ["adapter": .string(adapter)])),
                     "fastq adapter-trim with an adapter")

        // No adapter named and trimming left on, a blank adapter, and a record with no option key leave fastp to guess.
        let unnamed: [String: ParameterValue] = ["adapterSequence": .null, "adapterTrimming": .boolean(true)]
        XCTAssertEqual(AffectedResults.kind(of: trim(Name.fastqTrim, unnamed)), .fastqTrim)
        XCTAssertEqual(AffectedResults.kind(of: trim(Name.fastqAdapterTrim, ["adapter": .null])), .fastqTrim)
        XCTAssertEqual(AffectedResults.kind(of: trim(Name.fastqTrim, ["adapterSequence": .string("  ")])), .fastqTrim,
                       "a blank adapter names none")
        XCTAssertEqual(AffectedResults.kind(of: named(Name.fastqTrim)), .fastqTrim, "a record with no option key")

        // A step that passed the paired guess keeps the rows, whatever the options say.
        let guess = step("fastp", ["fastp", "-i", "r1.fq", "-I", "r2.fq", "--detect_adapter_for_pe"])
        XCTAssertEqual(AffectedResults.kind(of: trim(Name.fastqTrim, ["adapterSequence": .string(adapter)], [guess])),
                       .fastqTrim, "fastp may have guessed")

        // Whether the reads were interleaved never narrows a trim: a mixed file runs its unpaired reads single-end.
        XCTAssertEqual(AffectedResults.kind(of: trim(Name.fastqTrim, ["interleaved": .boolean(true)])), .fastqTrim)
        XCTAssertEqual(AffectedResults.kind(of: trim(Name.fastqTrim, ["interleaved": .boolean(false)])), .fastqTrim)
    }

    /// AFFECTED-TRIM-STATUS-WORDS. Neither trim command writes a record for a run that did not complete (PR-13), so a trim
    /// record that is not completed is no result the trim rows speak about and gets no trim kind. The trim pins above read
    /// a completed record, the `named` fixture, and a completed trim keeps its kind.
    func testATrimRecordThatDidNotCompleteIsNoKind() {
        typealias Name = AffectedResults.RecordName
        for workflow in [Name.fastqTrim, Name.fastqAdapterTrim] {
            var record = named(workflow)
            XCTAssertEqual(record.status, .completed, "the fixture of the trim pins is a completed run")
            XCTAssertEqual(AffectedResults.kind(of: record), .fastqTrim, "\(workflow) completed")
            for status in [RunStatus.running, .failed, .cancelled] {
                record.status = status
                XCTAssertNil(AffectedResults.kind(of: record), "\(workflow) \(status.rawValue)")
            }
        }
    }

    func testTheRootNamesAreTheNamesTheirWritersRecord() throws {
        // The compat fixture holds the record of a `lungfish fastq trim` whose run was cancelled, which gets no kind
        // (AFFECTED-TRIM-STATUS-WORDS), and the same record of a completed run has the trim kind. The CHTC adoption of
        // 2026.10.25 build 11392 wrote the import whose recipe fastp trim passed --detect_adapter_for_pe (fixture README).
        let cancelled = try fixtureRecord(
            "provenance-compat/cases/s1-cancelled-single-step/Analyses/fastq-trim-cancelled/.lungfish-provenance.json"
        )
        XCTAssertEqual(cancelled.workflowName, AffectedResults.RecordName.fastqTrim)
        XCTAssertEqual(cancelled.status, .cancelled)
        XCTAssertNil(AffectedResults.kind(of: cancelled))
        var trim = cancelled
        trim.status = .completed
        XCTAssertEqual(AffectedResults.kind(of: trim), .fastqTrim)
        let adopted = try fixtureRecord("provenance-adopted-run/Imports/SRR24403534.lungfishfastq/.lungfish-provenance.json")
        XCTAssertEqual(adopted.workflowName, AffectedResults.RecordName.fastqImport)
        XCTAssertEqual(AffectedResults.kind(of: adopted), .fastqRecipeImport)
        XCTAssertEqual(olderRows(backlogIDs(adopted, .fastqRecipeImport)), ["FASTQ-TRIM-RECIPE-READ-ORDER"], "build 11392")
        XCTAssertEqual(AffectedResults.RecordName.fastqAdapterTrim, "lungfish fastq adapter-trim")
        XCTAssertEqual(AffectedResults.RecordName.variantsCall, "lungfish variants call")
        XCTAssertEqual(AffectedResults.RecordName.fastqDemultiplex, "lungfish fastq demultiplex")
    }

    func testAVariantCallRecordOfTheCLINamesTheBuildOfItsStepsOrItsVersion() {
        // `lungfish variants call` names `lungfish-cli <version>` at its root (`VariantsCommand.swift:1061`) and the app's
        // build in its staging steps, as the record of the 2026.9.58 demo project does.
        var record = named(AffectedResults.RecordName.variantsCall, [
            step("lungfish reference-staging", ["lungfish-internal"], version: "Lungfish 2026.9.58 (5822)"),
            step("ivar", ["ivar", "variants", "-g", "genes.gff3"]),
        ])
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "lungfish-cli 2026.9.58")
        XCTAssertEqual(AffectedResults.builds(of: record), 5822...5822)
        XCTAssertEqual(backlogIDs(record, .variantCalls), ["IVAR-CODON-MERGE", "GFF3-EXPORT-CDS-PHASE-ACROSS-ORIGIN"])
        record.steps = [step("ivar", ["ivar", "variants"])]
        XCTAssertEqual(AffectedResults.builds(of: record), AffectedResults.builds(ofVersion: "2026.9.58"))
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "lungfish-cli \(LungfishAppVersion.developmentBaseline)")
        XCTAssertNil(AffectedResults.builds(of: record), "an unpackaged CLI names no packaged build")
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "lungfish-cli fixture")
        XCTAssertNil(AffectedResults.builds(of: record))
    }

    // MARK: - Records as the app wrote them, with the bare version at the root

    private func backlogIDs(_ record: ProvenanceEnvelope, _ kind: AffectedResultKind) -> [String] {
        AffectedResults.rows(for: record, kind: kind).map(\.backlogID)
    }

    /// A classifier golden record (`Tests/Fixtures/golden/classifiers/<name>`) as the app of `version` wrote it. The
    /// root names the bare version, as `AnalysisRunExecutor` writes it, and `stepApp` takes the place of each step's
    /// `Lungfish <APP_VERSION> (dev)`. The other placeholders take values the reader accepts.
    private func goldenRecord(_ name: String, version: String, stepApp: String) throws -> ProvenanceEnvelope {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/golden/classifiers/\(name)/lungfish-provenance.json")
        var text = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "Lungfish <APP_VERSION> (dev)", with: stepApp)
            .replacingOccurrences(of: "<APP_VERSION>", with: version)
            .replacingOccurrences(of: "\"<TIMESTAMP>\"", with: "\"2026-11-03T12:00:00Z\"")
            .replacingOccurrences(of: "\"<DURATION>\"", with: "1")
        text = text.replacingOccurrences(of: #""<SIZE-R[0-9]+>""#, with: "1", options: .regularExpression)
            .replacingOccurrences(of: #""<UUID-([0-9]+)>""#, with: "\"00000000-0000-0000-0000-00000000000$1\"",
                                  options: .regularExpression)
        return try ProvenanceEnvelopeReader.decode(Data(text.utf8))
    }

    /// A record built the way its writer builds it: `AnalysisRunExecutor+RootRecord.swift` for a TaxTriage run and
    /// `AssembleCommand.swift` for an assembly, both with the bare version at the root.
    private func writtenRecord(
        workflow: String, tool: String, toolVersion: String, version: String, steps: [ProvenanceStep]
    ) throws -> ProvenanceEnvelope {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("affected-results-\(UUID().uuidString).txt")
        try Data("result\n".utf8).write(to: output)
        addTeardownBlock { try? FileManager.default.removeItem(at: output) }
        var builder = ProvenanceRunBuilder(
            workflowName: workflow, workflowVersion: version, toolName: tool, toolVersion: toolVersion
        )
        .argv(["lungfish-cli", workflow])
        .runtime(ProvenanceRuntimeIdentity(appVersion: version))
        for step in steps { builder = builder.step(step) }
        builder = try builder.output(output, role: .output)
        let now = Date()
        return try builder.complete(exitStatus: 0, status: .completed, startedAt: now, endedAt: now)
    }

    func testAKraken2RecordOfStable20261029MatchesTheRowsOfItsBuild() throws {
        // Since 2026-09-29 the bundled CLI names the app's build in each step it runs.
        let record = try goldenRecord("kraken2", version: "2026.10.29", stepApp: "Lungfish 2026.10.29 (12045)")
        XCTAssertEqual(record.runtimeIdentity.appVersion, "2026.10.29", "the root names only the version")
        let expected = AffectedResults.rows(forAppVersion: "Lungfish 2026.10.29 (12045)", kind: .kraken2).map(\.backlogID)
        XCTAssertTrue(expected.contains("READ-LAYOUT-PARTIAL-SCAN"))
        XCTAssertEqual(backlogIDs(record, .kraken2), expected)
    }

    func testAnEsVirituRecordWhoseStepsNameNoBuildMatchesByItsVersion() throws {
        // Before 2026-09-29 the bundled CLI wrote `(dev)` in every step, so the version alone names the build.
        let record = try goldenRecord("esviritu", version: "2026.9.40", stepApp: "Lungfish 2026.9.40 (dev)")
        let expected = AffectedResults.rows(forAppVersion: "Lungfish 2026.9.40 (5263)", kind: .esViritu).map(\.backlogID)
        XCTAssertTrue(expected.contains("BLAST-MATES"))
        XCTAssertEqual(backlogIDs(record, .esViritu), expected)
        let fixed = try goldenRecord("esviritu", version: "2026.11.7", stepApp: "Lungfish 2026.11.7 (dev)")
        XCTAssertEqual(
            olderRows(backlogIDs(fixed, .esViritu)), ["BLAST-ESVIRITU-FIRST-WORD", "ESV-STAGING-SYMBOL-NAMES"],
            "Stable 2026.11.7 holds every fix but the first-word rule of a BLAST check (BLAST-FIRSTWORD) and the staging of same-named inputs (FIX-ESV)"
        )
    }

    func testARecordOfAnUnpackagedBuildMatchesNothing() throws {
        // `swift test` and a SwiftPM lungfish-cli record the development baseline, and an Xcode build stamps 1.
        let baseline = LungfishAppVersion.developmentBaseline
        for stepApp in ["Lungfish \(baseline) (dev)", "Lungfish \(baseline) (1)"] {
            for (name, kind) in [("kraken2", AffectedResultKind.kraken2), ("esviritu", .esViritu)] {
                let record = try goldenRecord(name, version: baseline, stepApp: stepApp)
                XCTAssertEqual(backlogIDs(record, kind), [], "\(name) \(stepApp)")
            }
        }
        var xcodeImport = ProvenanceEnvelope.fixture()
        xcodeImport.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish \(baseline) (1)")
        XCTAssertEqual(backlogIDs(xcodeImport, .naoMgs), [], "an import an Xcode build made")
    }

    func testATaxTriageRootRecordMatchesByItsStepOrByItsVersion() throws {
        // The read-layout steps of `TaxTriagePipeline+ReadLayout.swift` name the app's build.
        let split = ProvenanceStep(
            toolName: "Lungfish TaxTriage Interleaved Split", toolVersion: "Lungfish 2026.10.29 (12045)",
            argv: ["LungfishWorkflow", "deinterleave-fastq"],
            runtimeIdentity: ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.10.29 (12045)"), exitStatus: 0
        )
        let pipeline = ProvenanceStep(toolName: "nextflow", toolVersion: "25.04.6", argv: ["nextflow", "run"], exitStatus: 0)
        let withSteps = try writtenRecord(
            workflow: "lungfish.taxtriage.run", tool: "lungfish-cli", toolVersion: "2026.10.29", version: "2026.10.29",
            steps: [split, pipeline]
        )
        XCTAssertEqual(withSteps.runtimeIdentity.appVersion, "2026.10.29")
        XCTAssertEqual(backlogIDs(withSteps, .taxTriage),
                       AffectedResults.rows(forAppVersion: "Lungfish 2026.10.29 (12045)", kind: .taxTriage).map(\.backlogID))
        XCTAssertTrue(backlogIDs(withSteps, .taxTriage).contains("TTREADS"))

        // A run of Preview 2026.11.5 with no read-layout step names only its version.
        let preview = try writtenRecord(
            workflow: "lungfish.taxtriage.run", tool: "lungfish-cli", toolVersion: "2026.11.5", version: "2026.11.5",
            steps: [pipeline]
        )
        XCTAssertEqual(olderRows(backlogIDs(preview, .taxTriage)), ["BUILDDB-BAM-FIT", "BLAST-ESVIRITU-FIRST-WORD"], "TTREADS was fixed in 2026.11.1")
        let fixed = try writtenRecord(
            workflow: "lungfish.taxtriage.run", tool: "lungfish-cli", toolVersion: "2026.11.6", version: "2026.11.6",
            steps: [pipeline]
        )
        XCTAssertEqual(olderRows(backlogIDs(fixed, .taxTriage)), ["BLAST-ESVIRITU-FIRST-WORD"], "Preview 2026.11.6 lacks only the BLAST first-word fix")
    }

    func testAnAssemblyRecordMatchesByItsVersion() throws {
        // `AssembleCommand` names the bare version at the root and in its steps, and no build anywhere.
        func assembly(_ version: String) throws -> ProvenanceEnvelope {
            let spades = ProvenanceStep(toolName: "spades", toolVersion: "4.0.0", argv: ["spades.py"], exitStatus: 0)
            return try writtenRecord(
                workflow: "lungfish.assemble", tool: "spades", toolVersion: "4.0.0", version: version, steps: [spades]
            )
        }
        let stable1028 = try backlogIDs(assembly("2026.10.28"), .assembly)
        XCTAssertTrue(stable1028.contains("ASSEMBLY-RECORDED-PATH"))
        XCTAssertTrue(stable1028.contains("READ-LAYOUT-PARTIAL-SCAN"))
        XCTAssertEqual(try olderRows(backlogIDs(assembly("2026.10.29"), .assembly)), ["READ-LAYOUT-PARTIAL-SCAN"])
        XCTAssertEqual(try olderRows(backlogIDs(assembly("2026.11.1"), .assembly)), [])
    }

    func testAVersionNamesTheBuildsOfItsRelease() {
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.10.29"), 11808...12045, "after 2026.10.28, up to its own")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.8.1"), 4192...4192, "the first published release")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.9.5"), 4363...4440, "never published, between 9.4 and 9.6")
        for text in ["9999.12.1", "2026.7.30", "Lungfish 2026.10.29 (12045)", "2026.10.29.1", "dev", ""] {
            XCTAssertNil(AffectedResults.builds(ofVersion: text), text)
        }
        var fixture = ProvenanceEnvelope.fixture()
        fixture.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.10.14 (4701)")
        XCTAssertEqual(AffectedResults.builds(of: fixture), 7255...7526, "a number its version does not hold")
        fixture.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.10.29 (12045)")
        XCTAssertEqual(AffectedResults.builds(of: fixture), 12045...12045)
    }

    func testThePublishedReleasesAreInOrderAndHoldEveryRowsLastBuild() {
        let releases = AffectedResults.publishedReleases
        for (older, newer) in zip(releases, releases.dropFirst()) {
            XCTAssertLessThan(older.build, newer.build, newer.version)
            XCTAssertTrue(AffectedResults.versionKey(older.version)!
                .lexicographicallyPrecedes(AffectedResults.versionKey(newer.version)!), newer.version)
        }
        let builds = Dictionary(uniqueKeysWithValues: releases.map { ($0.version, $0.build) })
        let verified = ["2026.10.27": 11609, "2026.10.28": 11807, "2026.10.29": 12045, "2026.11.1": 12518,
                        "2026.11.2": 12591, "2026.11.3": 12803, "2026.11.4": 12818, "2026.11.5": 12859,
                        "2026.11.6": 12962, "2026.11.7": 12972]
        for (version, build) in verified { XCTAssertEqual(builds[version], build, version) }
        for row in AffectedResults.rows {
            XCTAssertTrue(builds.values.contains(row.lastBuild), "\(row.backlogID) ends at a published release")
        }
    }

    func testTheBundleRowNamesTheFixItsSentenceSpeaksAbout() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.sentence.contains("multi-file FASTQ bundle") })
        XCTAssertEqual(row.backlogID, "BUNDLE-COUNTED-TWICE", "notes 2026.11.3:37, not the one-file operations of :80")
        XCTAssertEqual(row.fixCommit, "f8dcd190e")
        XCTAssertEqual(row.lastBuild, 12591)
        XCTAssertFalse(row.whatToDo.contains("one file of the bundle"), "the one-file remedy belongs to another fix")
        XCTAssertTrue(row.whatToDo.contains("same bundle"))
    }

    func testWhatToDoNamesTheMenuItemAndReadsWithoutAContradiction() throws {
        for row in AffectedResults.rows {
            XCTAssertFalse(row.whatToDo.hasPrefix("Send "), "\(row.backlogID) names the menu item")
            if row.whatToDo.contains("BLAST"), !row.whatToDo.contains("BLAST Contig") {
                XCTAssertTrue(row.whatToDo.contains("Verify with BLAST\u{2026}"), "\(row.backlogID) names the menu item")
            }
        }
        let layout = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "READ-LAYOUT-PARTIAL-SCAN" })
        XCTAssertFalse(layout.whatToDo.contains("without --unpaired"), "one step, not with and without the option")
        let controls = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "TAXTRIAGE-FAILED-CONTROL-READS-CLEAN" })
        XCTAssertTrue(controls.sentence.hasSuffix("could say No for contamination."))
    }
}
