// ProvenanceInspectorAffectedTests.swift - The Inspector shows the sentence of a result an earlier build made wrong
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorAffectedTests: XCTestCase {
    /// An item of the sidebar type `type`, or a track source of the Source picker when `type` is nil.
    private func item(
        _ type: SidebarItemType?, at url: URL = URL(fileURLWithPath: "/tmp/affected-results-test")
    ) -> ProvenanceInspectableItem {
        ProvenanceInspectableItem(url: url, sidebarType: type, contentMode: .metagenomics, displayName: "result")
    }

    /// Applies the affected rows the way a lookup does, for `item` and the record the model holds: the kind comes from
    /// both, and the model reads only that kind.
    private func apply(_ model: ProvenanceInspectorViewModel, _ item: ProvenanceInspectableItem) {
        model.applyAffectedResults(
            kind: ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: model.resolvedEnvelope)
        )
    }

    /// A record as its writer names it: the root workflow name, the app version at the root and the steps.
    private func record(_ workflow: String, app: String, steps: [ProvenanceStep] = []) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.steps = steps
        return envelope
    }

    private func step(_ tool: String, _ argv: [String], version: String = "1.0") -> ProvenanceStep {
        ProvenanceStep(toolName: tool, toolVersion: version, argv: argv, exitStatus: 0)
    }

    private func words(_ backlogID: String) throws -> String {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == backlogID }, backlogID).words
    }

    /// The Warnings a lookup of `item` that found `envelope` shows, and the rows it told the viewer's strip.
    private func shownAndPosted(
        _ item: ProvenanceInspectableItem, _ envelope: ProvenanceEnvelope
    ) -> (shown: [String], posted: [AffectedResultRow]?) {
        let model = ProvenanceInspectorViewModel()
        model.resolvedEnvelope = envelope
        var posted: [AffectedResultRow]?
        let token = NotificationCenter.default.addObserver(
            forName: .affectedResultsDidChange, object: model, queue: nil
        ) { note in
            posted = note.userInfo?[ProvenanceInspectorViewModel.affectedResultsRowsKey] as? [AffectedResultRow]
        }
        defer { NotificationCenter.default.removeObserver(token) }
        apply(model, item)
        return (shown(model), posted)
    }

    func testKraken2ExtractionShowsOneMatchingWarningInTheInspectorAndViewer() throws {
        let cell = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "KRAKEN2-CELL-ACTION-EXTRACTION" })
        let message = "Kraken 2 could use the previous selection if a filter hid your choice from the chart or saved BLAST results "
            + "or if you used a cell’s Extract Reads accessibility action with other rows selected, even without filters. "
            + cell.whatToDo
        let old = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.12.7 (18697)")
        var bundle = ProvenanceEnvelope.fixture(workflowName: "Classifier Read Extraction", toolName: "Kraken2")
        bundle.runtimeIdentity = old
        bundle.options = ProvenanceOptions(explicit: [
            "selectionsJSON": .string(#"[{"accessions":[],"sample":"S2","taxIds":[42]}]"#),
        ])
        var file = record("lungfish app classifier read extraction", app: "Lungfish 2026.12.7 (18697)")
        file.options = ProvenanceOptions(explicit: [
            "tool": .string("kraken2"),
            "selections": .array([.dictionary(["sample": .null, "taxIds": .array([.integer(42)])])]),
        ])
        for (source, envelope) in [(item(.fastqBundle), bundle), (item(.sequence), file)] {
            let result = shownAndPosted(source, envelope)
            XCTAssertEqual(result.posted?.map(\.backlogID), ["KRAKEN2-FILTERED-RESULTS-EXTRACTION"])
            XCTAssertEqual(result.shown, [message])
            XCTAssertEqual(result.posted?.map(\.words), [message])
        }
        XCTAssertEqual(shownAndPosted(item(.sequence), bundle).shown, [], "a loose file needs its own app sidecar")
        XCTAssertFalse(shownAndPosted(item(.classificationResult), bundle).shown.contains(message))

        let model = ProvenanceInspectorViewModel()
        model.resolvedEnvelope = file
        apply(model, item(.sequence))
        XCTAssertEqual(shown(model), [message])
        file.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.12.8 (18709)")
        model.resolvedEnvelope = file
        apply(model, item(.sequence))
        XCTAssertEqual(shown(model), [cell.words])
        file.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.12.8 (dev)")
        model.resolvedEnvelope = file
        apply(model, item(.sequence))
        XCTAssertEqual(shown(model), [])
    }

    /// DEMUX-GROUPED-DROPS-INPUTS in UX's words (plan D5), then what to do from `docs/plans/BACKLOG.md:28`.
    private let groupedDemultiplexWords = "If you chose Grouped Result for more than one dataset, this demultiplexing "
        + "run read only the first dataset, so the reads of the others are in none of the samples. If you did, run "
        + "Demultiplex Barcodes again on all the datasets with this version, then delete this result."

    /// A Viral Recon result folder of the Analyses folder, whose metadata names the tool `viralrecon`.
    private func viralReconResultFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("affected-viralrecon-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try AnalysesFolder.writeAnalysisMetadata(.init(tool: "viralrecon", isBatch: false), to: url)
        return url
    }

    private func model(build appVersion: String) -> ProvenanceInspectorViewModel {
        let model = ProvenanceInspectorViewModel()
        var envelope = ProvenanceEnvelope.fixture()
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        model.resolvedEnvelope = envelope
        return model
    }

    private func shown(_ model: ProvenanceInspectorViewModel) -> [String] {
        model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message)
    }

    /// The rows of the S1 fixes of 5.6 hold every build up to 14072 or 14223 and have their own pins
    /// (`ProvenanceInspectorLoosePairAffectedTests`), so the pins of the older rows here leave them out.
    private let rowsOf56: Set<String> = [
        "TAXTRIAGE-BUNDLE-NAMES-PAIRED", "GROUPER-CROSS-FOLDER-PAIR", "LOOSE-PAIR-SHORT-MATE", "LOOSE-PAIR-OUT-OF-STEP",
        "CZID-REAL-EXPORT-FORMAT", "FASTQ-INGEST-PAIR-NO-MATE-CHECK", "RIBODETECTOR-TWO-FILES-NO-MATE-CHECK",
        "DEACON-RIBO-TWO-FILES-NO-MATE-CHECK",
    ]

    /// The rows of the S1 sweep hold every build up to 14223 and have their own pins (`AffectedResultsS1SweepTests`), so
    /// the pins of the older rows here leave them out too, as they leave out the nf-core row of the sweep of 2026-11-28,
    /// which holds every Viral Recon build up to 15190 (`AffectedResultsSweep20261128Tests`), and lane AFF4's BLAST row,
    /// which holds every build of the BLAST kinds up to 15288 (`AffectedResultsAFF4Tests`).
    private var newerRows: Set<String> {
        rowsOf56.union(["TT-LEGACY-CLEANUP-REMOVES-TOP", "TT-STRAIN-GROUP", "NAOMGS-DEDUP-READ-COUNT", "BLAST-NAME-PHRASE-LEAK"])
            .union(["BLAST-NOTAXID-CONTAINMENT"])
            .union(rowsOfM2)
            .union(["NFCORE-STAGED-COPY-CASE-ONLY-CLASH", "TAXTRIAGE-CONTROL-PARTIAL-RESULT", "DEMUX-SHARED-NAME-CASE-FOLD"])
            // Lane AFF10's NAO-MGS stream rows hold every NAO-MGS build up to 17377 (`AffectedResultsNaoMgsStreamTests`).
            .union(["NAOMGS-STREAM-R2-NO-REV-START-DUPLICATE", "NAOMGS-STREAM-MATE-SCORES-SHARED"])
    }

    /// The rows of lane AFFECTED-S1 m2, which also hold every build up to 14223.
    private let rowsOfM2: Set<String> = [
        "DEMUXPLAN-LIMITS-S3-GROUP", "DERIVED-STATS-PRESTORAGE", "MERGE-COUNTED-INVENTED-Q",
        "TWELVES-IMPORT-REPLACES-RUN-RECORD", "RECORDS-AFFECTED-OTHER-RESULT-TYPES", "PAIRING-RECORD-LOST",
        "TTL-ONT-CHECKPOINT-REUSE",
    ]

    private func olderRows(_ shown: [String]) -> [String] {
        let left = Set(AffectedResults.rows.filter { newerRows.contains($0.backlogID) }.map(\.words))
        return shown.filter { !left.contains($0) }
    }

    private func olderRowIDs(_ ids: [String]?) -> [String]? { ids?.filter { !newerRows.contains($0) } }

    func testTheInspectorOfARecordOfAnAffectedBuildShowsTheSentenceAndWhatToDo() throws {
        let model = model(build: "Lungfish 2026.10.29 (12045)")
        apply(model,item(.taxTriageResult))
        let reads = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "TTREADS" })
        XCTAssertTrue(shown(model).contains(reads.words), "the sentence then what to do, as the table words them")
        XCTAssertEqual(shown(model).count,
                       AffectedResults.rows(forAppVersion: "Lungfish 2026.10.29 (12045)", kind: .taxTriage).count)
    }

    func testTheInspectorOfARootRecordWithTheBareVersionShowsTheSentence() throws {
        // The root record of a Kraken 2, TaxTriage or EsViritu run names only the version, such as 2026.10.29.
        let model = model(build: "2026.10.29")
        apply(model,item(.taxTriageResult))
        let reads = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "TTREADS" })
        XCTAssertTrue(shown(model).contains(reads.words))
    }

    func testTheCopyTextHoldsTheAffectedResultRows() throws {
        let model = model(build: "Lungfish 2026.10.29 (12045)")
        apply(model,item(.taxTriageResult))
        let reads = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "TTREADS" })
        XCTAssertTrue(model.copyableText.contains("Affected result: " + reads.words),
                      "Copy copies every displayed row, the Warnings among them")
        let fixed = model
        fixed.resolvedEnvelope = ProvenanceEnvelope.fixture()
        apply(fixed, item(.taxTriageResult))
        XCTAssertFalse(fixed.copyableText.contains("Affected result"), "rows that went leave the copy text too")
    }

    func testARecordOfAnUnaffectedOrDevBuildShowsNothing() {
        for appVersion in ["Lungfish 2026.11.7 (12972)", "Lungfish 2026.11.7 (dev)", "Lungfish 2026.11.7"] {
            let model = model(build: appVersion)
            apply(model,item(.taxTriageResult))
            // BLAST-AFFECTED-ROW-ESVIRITU-ONLY (BIO-a): Stable 2026.11.7 lacks the first-word fix of a BLAST check.
            let firstWord = AffectedResults.rows.filter { $0.backlogID == "BLAST-ESVIRITU-FIRST-WORD" }.map(\.words)
            XCTAssertEqual(olderRows(shown(model)), appVersion.hasSuffix("(12972)") ? firstWord : [], appVersion)
        }
    }

    func testAResultOfAnotherKindOrWithNoRecordShowsNothing() {
        let model = model(build: "Lungfish 2026.10.29 (12045)")
        apply(model,item(.sequence))
        XCTAssertEqual(shown(model), [], "no row speaks about a plain sequence")
        model.resolvedEnvelope = nil
        apply(model,item(.taxTriageResult))
        XCTAssertEqual(shown(model), [], "a result with no record has no build to hold")
    }

    func testTheSentenceIsNotAddedTwiceByTwoLookups() {
        let model = model(build: "Lungfish 2026.10.29 (12045)")
        apply(model,item(.taxTriageResult))
        let once = shown(model)
        apply(model,item(.taxTriageResult))
        XCTAssertEqual(shown(model), once)
    }

    func testTheViewersStripIsToldTheMatchedRows() throws {
        let model = model(build: "Lungfish 2026.10.29 (12045)")
        var received: [AffectedResultRow]?
        let token = NotificationCenter.default.addObserver(
            forName: .affectedResultsDidChange, object: model, queue: nil
        ) { note in
            received = note.userInfo?[ProvenanceInspectorViewModel.affectedResultsRowsKey] as? [AffectedResultRow]
        }
        defer { NotificationCenter.default.removeObserver(token) }
        apply(model,item(.taxTriageResult))
        XCTAssertEqual(received, AffectedResults.rows(forAppVersion: "Lungfish 2026.10.29 (12045)", kind: .taxTriage))
        model.resolvedEnvelope = ProvenanceEnvelope.fixture()
        apply(model,item(.taxTriageResult))
        XCTAssertEqual(received, [], "a fixture record names a build with no number")
    }

    func testClearingTheRecordTellsTheViewerThatNoRowMatches() throws {
        // A selection clears the model before its lookup, so a strip of the item before never outlives that item.
        let model = model(build: "Lungfish 2026.10.29 (12045)")
        var received: [AffectedResultRow]?
        let token = NotificationCenter.default.addObserver(
            forName: .affectedResultsDidChange, object: model, queue: nil
        ) { note in
            received = note.userInfo?[ProvenanceInspectorViewModel.affectedResultsRowsKey] as? [AffectedResultRow]
        }
        defer { NotificationCenter.default.removeObserver(token) }
        apply(model,item(.taxTriageResult))
        XCTAssertFalse(try XCTUnwrap(received).isEmpty)

        model.clear()

        XCTAssertEqual(received, [], "the strip goes with the record it spoke for")
        XCTAssertEqual(shown(model), [])
    }

    func testARecordOfPartOfTheShownResultLeavesTheViewersStrip() throws {
        // A click on a detection loads the record of its alignment evidence into this model. The viewer still shows the
        // result, so its strip stays: neither the clear nor the end of that lookup tells the viewer.
        let model = model(build: "Lungfish 2026.10.29 (12045)")
        var notices = 0
        let token = NotificationCenter.default.addObserver(
            forName: .affectedResultsDidChange, object: model, queue: nil
        ) { _ in notices += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        model.clear(speaksForViewer: false)
        model.resolvedEnvelope = ProvenanceEnvelope.fixture()
        apply(model,ProvenanceInspectableItem(
            url: URL(fileURLWithPath: "/tmp/affected-results-test/evidence.bam"), sidebarType: nil,
            contentMode: .metagenomics, displayName: "evidence"
        ))
        XCTAssertEqual(notices, 0, "the evidence's record does not speak for the viewer")

        model.clear()
        XCTAssertEqual(notices, 1, "the next selection's clear does")
        model.resolvedEnvelope = ProvenanceEnvelope.fixture()
        apply(model,item(.taxTriageResult))
        XCTAssertEqual(notices, 2, "the flag does not stay false into the next selection's lookup")
    }

    func testTheKindOfAnItemFollowsItsSidebarType() {
        let kinds: [(SidebarItemType, AffectedResultKind)] = [
            (.taxTriageResult, .taxTriage), (.esvirituResult, .esViritu), (.classificationResult, .kraken2),
            (.naoMgsResult, .naoMgs), (.nvdResult, .nvd),
        ]
        for (type, kind) in kinds {
            XCTAssertEqual(ProvenanceInspectorViewModel.affectedResultKind(for: item(type)), kind)
        }
        XCTAssertEqual(ProvenanceInspectorViewModel.affectedResultKind(forTool: "spades"), .assembly)
        XCTAssertNil(ProvenanceInspectorViewModel.affectedResultKind(forTool: "primer-order"))
    }

    // MARK: - Kinds the record names (AFFECTED-KINDS-NOT-MAPPED)

    func testADemultiplexedSampleOfStable20261107ShowsTheGroupedSentenceAndTellsTheStrip() throws {
        // A sample bundle of a demultiplexing run reads the run folder's record, `lungfish fastq demultiplex`.
        let demultiplex = record("lungfish fastq demultiplex", app: "Lungfish 2026.11.7 (12972)")
        let sample = shownAndPosted(item(.fastqBundle), demultiplex)
        // DEMUX-SHARED-NAME-CASE-FOLD holds every demux build up to 15288 too and has its own pins, so these leave it out.
        // FASTQ-MOVED-ROOT-OTHER-SAMPLE (lane L8, F4) holds every kind of a demultiplexing record from build 409 to 18532,
        // so it comes last, after the grouped row.
        let moved = try words("FASTQ-MOVED-ROOT-OTHER-SAMPLE")
        let expected = [groupedDemultiplexWords, moved]
        XCTAssertEqual(olderRows(sample.shown), expected, "the sentence then what to do, under Warnings")
        XCTAssertEqual(sample.posted.map { olderRows($0.map(\.words)) }, expected, "the viewer's strip is told the rows")
        XCTAssertEqual(olderRows(shownAndPosted(item(.folder), demultiplex).shown), expected, "the run's folder")
    }

    func testATrimRecordShowsBothTrimRowsForEitherTrimCommand() throws {
        let both = [try words("FASTQ-TRIM-READ-ORDER"), try words("FASTQ-SE-ADAPTER-GUESS")]
        for root in ["lungfish fastq trim", "lungfish fastq adapter-trim"] {
            let trim = record(root, app: "Lungfish 2026.11.7 (12972)", steps: [step("fastp", ["fastp", "-i", "in.fq"])])
            let bundle = shownAndPosted(item(.fastqBundle), trim)
            XCTAssertEqual(olderRows(bundle.shown), both, root)
            XCTAssertEqual(bundle.posted.map { olderRows($0.map(\.words)) }, both, root)
        }
    }

    // MARK: - The two newer demultiplex kinds (AFFECTED-DEMUX-NEW-KINDS-NO-INSPECTOR-TEST)

    /// A record of `lungfish fastq demultiplex` from Preview 2026.11.11 (13672), the last build that DEMUX-FLOOR-SATURATED-KIT
    /// and DEMUX-EXACT-BARE-NO-FLOOR hold, with the options its writer records (`FastqCommand.swift`).
    private func previewDemultiplexRecord(_ options: [String: ParameterValue]) -> ProvenanceEnvelope {
        var envelope = record("lungfish fastq demultiplex", app: "Lungfish 2026.11.11 (13672)")
        envelope.options = ProvenanceOptions(explicit: options)
        return envelope
    }

    /// Cutadapt finds the bare barcodes of the built-in Fluidigm kit anywhere in a read, so a Cutadapt run of that kit is the
    /// saturated-kit kind. A sample bundle reads its run folder's record, so the bundle and the folder both show the row
    /// under Warnings and tell the viewer's strip the same row, and no other row but FASTQ-MOVED-ROOT-OTHER-SAMPLE (lane L8,
    /// F4), which every demultiplexing record from build 409 to 18532 shows after the row of its kind.
    func testASaturatedKitRunShowsItsRowAndTellsTheStripOnASampleBundleAndTheRunFolder() throws {
        let fluidigm = BarcodeKitRegistry.fluidigmAccessArray.id
        let run = previewDemultiplexRecord([
            "kit": .string(fluidigm), "resolvedKit": .string(fluidigm), "engine": .string("cutadapt"),
            "location": .string("bothends"), "errorRate": .number(0.15),
        ])
        let row = try words("DEMUX-FLOOR-SATURATED-KIT")
        let moved = try words("FASTQ-MOVED-ROOT-OTHER-SAMPLE")
        for type in [SidebarItemType.fastqBundle, .folder] {
            let lookup = shownAndPosted(item(type), run)
            XCTAssertEqual(lookup.shown, [row, moved], "the Warnings of a \(type)")
            XCTAssertEqual(lookup.posted?.map(\.backlogID), ["DEMUX-FLOOR-SATURATED-KIT", "FASTQ-MOVED-ROOT-OTHER-SAMPLE"],
                           "the strip of a \(type)")
        }
        // Another built-in kit is not searched anywhere in the read, so its run is no such kind.
        let other = previewDemultiplexRecord(["kit": .string("ont-nbd114"), "engine": .string("cutadapt"), "errorRate": .number(0.15)])
        XCTAssertFalse(shownAndPosted(item(.fastqBundle), other).shown.contains(row), "another built-in kit")
    }

    /// An Exact Bare Barcode run on reads whose names carry two or more of the kit's barcodes is the read-names kind. The
    /// kind is read from the input and the kit the record names, so the test writes both, as the run kept them. The record is
    /// of build 13672, so FASTQ-MOVED-ROOT-OTHER-SAMPLE (lane L8, F4) shows after the row of the kind.
    func testAnExactBareRunOnReadNameBarcodesShowsItsRowAndTellsTheStripOnASampleBundleAndTheRunFolder() throws {
        let folder = try TestTempDirectory.make(prefix: "affected-inspector-exactbare")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let barcodes = ["ATTACTCG", "TCCGGAGA", "CGCTCATT", "GAGATTCC", "ATTCAGAA", "GAATTCGT", "CTGAAGCT", "TAATGCGC",
                        "CGGCTATG", "TCCGCGAA", "TCTCGCGC", "AGCGATAG"]
        let kit = folder.appendingPathComponent("Twelve.csv")
        let rows = barcodes.enumerated().map { "BC\(String(format: "%02d", $0.offset + 1)),\($0.element)" }
        try (["id,sequence"] + rows).joined(separator: "\n").write(to: kit, atomically: true, encoding: .utf8)
        /// 2,000 reads whose names carry the comment `comment(index)`, or none when it gives nil.
        func reads(_ name: String, comment: (Int) -> String?) throws -> URL {
            let url = folder.appendingPathComponent(name)
            let text = (0..<2_000).map { "@r\($0)" + (comment($0).map { " " + $0 } ?? "") + "\nACGTACGTAC\n+\nIIIIIIIIII\n" }
            try text.joined().write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        func run(on input: URL) -> ProvenanceEnvelope {
            previewDemultiplexRecord([
                "input": .file(input), "kit": .string(kit.path), "engine": .string("exact-bare"),
                "searchMode": .string("whole-read"), "chanceCheck": .string("none"),
            ])
        }
        let indexed = try reads("indexed.fastq") { "1:N:0:\(barcodes[$0 % 2])" }
        let plain = try reads("plain.fastq") { _ in nil }
        let row = try words("DEMUX-EXACT-BARE-NO-FLOOR")
        let moved = try words("FASTQ-MOVED-ROOT-OTHER-SAMPLE")
        for type in [SidebarItemType.fastqBundle, .folder] {
            let lookup = shownAndPosted(item(type), run(on: indexed))
            XCTAssertEqual(lookup.shown, [row, moved], "the Warnings of a \(type)")
            XCTAssertEqual(lookup.posted?.map(\.backlogID), ["DEMUX-EXACT-BARE-NO-FLOOR", "FASTQ-MOVED-ROOT-OTHER-SAMPLE"],
                           "the strip of a \(type)")
        }
        // Names that carry no index are not read-name barcodes, so the same engine and kit make no such kind.
        XCTAssertFalse(shownAndPosted(item(.fastqBundle), run(on: plain)).shown.contains(row), "names with no index")
    }

    // MARK: - Lane AFFECTED-S1 m2 (RECORDS-BIO R4, CKPT-DEPTH-BIO SF1, BIO-MERGE Q3)

    /// A 12S result's sidebar type and the root of a metadata import's record name the 12S row (RECORDS-BIO R4), and an
    /// EsViritu result's shows the other-type row. A FASTQ bundle the import gave its first record shows neither.
    func testAResultWhoseRunRecordAMetadataImportReplacedShowsItsRow() throws {
        let imported = record("Sample metadata import", app: "Lungfish 2026.11.16 (14223)")
        let twelveS = shownAndPosted(item(.twelveSAmpliconResultBundle), imported)
        XCTAssertEqual(twelveS.shown, [try words("TWELVES-IMPORT-REPLACES-RUN-RECORD")])
        XCTAssertEqual(twelveS.posted?.map(\.backlogID), ["TWELVES-IMPORT-REPLACES-RUN-RECORD"])
        let run = record("lungfish fastq 12s-match", app: "Lungfish 2026.11.16 (14223)")
        XCTAssertEqual(shownAndPosted(item(.twelveSAmpliconResultBundle), run).shown, [], "the run's own record")
        XCTAssertEqual(shownAndPosted(item(.esvirituResult), imported).shown.filter(rowsOfM2Words.contains),
                       [try words("RECORDS-AFFECTED-OTHER-RESULT-TYPES")])
        XCTAssertEqual(shownAndPosted(item(.fastqBundle), imported).shown, [])
    }

    /// A genotyping result's record that holds the reuse step names the checkpoint row (CKPT-DEPTH-BIO SF1).
    func testAGenotypeResultThatReusedASampleShowsTheCheckpointRow() throws {
        let root = "lungfish fastq full-length-ont-mhc-genotype"
        let reuse = step("lungfish full-length ONT MHC sample checkpoint reuse", ["lungfish-cli", "fastq"])
        let reused = record(root, app: "Lungfish 2026.11.16 (14223)", steps: [step("savont", ["savont"]), reuse])
        XCTAssertEqual(shownAndPosted(item(.genotypeResultBundle), reused).shown, [try words("TTL-ONT-CHECKPOINT-REUSE")])
        let fresh = record(root, app: "Lungfish 2026.11.16 (14223)", steps: [step("savont", ["savont"])])
        XCTAssertEqual(shownAndPosted(item(.genotypeResultBundle), fresh).shown, [])
    }

    /// Lane AFF4 review B1: a genotype result shows the sample-bundle row and the auto-mode row of its record.
    func testAGenotypeResultShowsTheSampleBundleAndAutoModeRows() throws {
        let one = "FLD-CHIMERA-HIGH-ERROR-ONE-READ-CALL", auto = "FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE"
        let bundles = shownAndPosted(
            item(.genotypeResultBundle), record("ONT Sample Bundle Amplicon Genotyping", app: "Lungfish 2026.11.27 (18228)"))
        XCTAssertEqual(bundles.shown, [try words(one)])
        XCTAssertEqual(bundles.posted?.map(\.backlogID), [one])
        var paired = record("Illumina Paired Amplicon Genotyping", app: "Lungfish 2026.11.27 (18228)")
        paired.argv = ["lungfish-cli", "fastq", "genotype", "/p/A01.lungfishfastq", "/p/A02.lungfishfastq",
                       "--mode", "auto", "--read-type", "auto", "--output-dir", "/p/out", "--min-support", "1"]
        XCTAssertEqual(shownAndPosted(item(.genotypeResultBundle), paired).shown, [try words(auto)])
        paired.argv += ["--barcodes", "/p/barcodes.csv"]
        XCTAssertEqual(shownAndPosted(item(.genotypeResultBundle), paired).shown, [], "a barcode run took the demux route")
        XCTAssertEqual(shownAndPosted(
            item(.genotypeResultBundle), record("ONT Barcode Demux Genotyping", app: "Lungfish 2026.11.27 (18228)")).shown, [])
    }

    /// Lane AFF4 review SF1: a loose Variants or Genotypes table under only the High impact chip shows its row.
    func testALooseTableUnderOnlyTheHighImpactChipShowsItsRow() throws {
        for tab in ["variants", "genotypes"] {
            var export = record("lungfish bundle export-annotation-table", app: "Lungfish 2026.11.27 (18228)")
            export.argv = ["lungfish-cli", "bundle", "export-annotation-table", "/p/b.lungfishref", "--tab", tab]
            export.options = ProvenanceOptions(
                explicit: ["tab": .string(tab)],
                resolvedDefaults: ["query": .array(["text=", "tokens=highImpactBiological"].map(ParameterValue.string))]
            )
            XCTAssertEqual(shownAndPosted(item(.document), export).shown, [try words("VARIANT-CALLED-HIGH-IMPACT-RAW-INFO")], tab)
        }
    }

    /// Lane AFF4 review SF2: a merged reference bundle shows the three merge rows, and a merge that dropped the annotations none.
    func testAMergedReferenceBundleShowsTheThreeMergeRows() throws {
        var merged = record("lungfish bundle merge", app: "Lungfish 2026.11.27 (18228)")
        merged.options = ProvenanceOptions(explicit: ["mergeMode": .string("sequence-and-annotations")], resolvedDefaults: [:])
        let ids = ["GFF3-EXPORT-NON-CDS-ACROSS-ORIGIN-ONE-LINE", "GFF3-MERGE-SPLICED-MRNA-KEEPS-INTRON",
                   "GFF3-MERGE-MULTIBLOCK-ROW-ONE-PART"]
        let result = shownAndPosted(item(.referenceBundle), merged)
        XCTAssertEqual(result.shown, try ids.map { try words($0) })
        XCTAssertEqual(result.posted?.map(\.backlogID), ids)
        merged.options = ProvenanceOptions(explicit: ["mergeMode": .string("sequence-only")], resolvedDefaults: [:])
        XCTAssertEqual(shownAndPosted(item(.referenceBundle), merged).shown, [])
    }

    /// A FASTQ bundle of a counted merge reads its record's kind (BIO-MERGE Q3).
    func testACountedMergeBundleShowsTheMergeRow() throws {
        let counted = record("lungfish fastq merge", app: "Lungfish 2026.11.16 (14223)",
                             steps: [step("bbmerge", ["bbmerge.sh"]), step("lungfish fastq merge count-duplicates", [])])
        XCTAssertEqual(shownAndPosted(item(.fastqBundle), counted).shown, [try words("MERGE-COUNTED-INVENTED-Q")])
    }

    private var rowsOfM2Words: Set<String> {
        Set(AffectedResults.rows.filter { rowsOfM2.contains($0.backlogID) }.map(\.words))
    }

    func testATrimStepInsideAnotherWorkflowOrAQualityTrimShowsNothing() {
        // Both trim commands name their steps with their root name as a prefix (`stepNamePrefix`), and quality-trim
        // turns fastp's adapter trimming off (`FastpTrimOptions.swift:86`).
        let steps = [step("lungfish fastq trim", ["fastp", "-i", "in.fq"]), step("fastp", ["fastp", "-i", "in.fq"])]
        for root in ["lungfish.taxtriage.run", "lungfish fastq quality-trim", "lungfish fastq trim (fastp)"] {
            let other = record(root, app: "Lungfish 2026.11.7 (12972)", steps: steps)
            XCTAssertEqual(shownAndPosted(item(.fastqBundle), other).shown, [], root)
        }
    }

    func testARecordOfABuildAfterTheLastAffectedOneShowsNothing() throws {
        // Build 13300 is after the last build of every older row. FASTQ-MOVED-ROOT-OTHER-SAMPLE (lane L8, F4) holds every kind
        // of a demultiplexing record up to 18532, so a demultiplexing record of 13300 shows it and no older row, and a trim
        // record shows nothing.
        let moved = try words("FASTQ-MOVED-ROOT-OTHER-SAMPLE")
        let expected: [(root: String, rows: [String])] = [("lungfish fastq demultiplex", [moved]), ("lungfish fastq trim", [])]
        for (root, rows) in expected {
            let fixed = record(root, app: "Lungfish 2026.11.9 (13300)")
            XCTAssertEqual(olderRows(shownAndPosted(item(.fastqBundle), fixed).shown), rows, root)
        }
    }

    func testARecipeImportThatLetFastpGuessTheAdapterShowsTheRecipeRowAndNeverTheTrimRows() throws {
        // The recipe's fastp trim passed --detect_adapter_for_pe until dbadae4f5 named the TruSeq pair. The record keeps
        // the step's argv (`FASTQBatchImporter.swift:1607`), as the adopted import of 2026.10.25 build 11392 shows.
        let guessing = step("fastp", ["/opt/lge/env/bin/fastp", "-i", "r1.fq", "-I", "r2.fq", "--detect_adapter_for_pe"])
        let recipe = record("lungfish import fastq", app: "Lungfish 2026.10.25 (11392)",
                            steps: [step("clumpify.sh", ["clumpify.sh"]), guessing])
        let bundle = shownAndPosted(item(.fastqBundle), recipe)
        XCTAssertEqual(olderRows(bundle.shown), [try words("FASTQ-TRIM-RECIPE-READ-ORDER")])
        XCTAssertEqual(olderRowIDs(bundle.posted?.map(\.backlogID)), ["FASTQ-TRIM-RECIPE-READ-ORDER"])
        XCTAssertFalse(bundle.shown.contains(try words("FASTQ-TRIM-READ-ORDER")), "a recipe import is never a trim result")
    }

    func testAnImportWhoseFastpStepsGuessNoAdapterShowsNothing() {
        let app = "Lungfish 2026.10.25 (11392)"
        let plain = record("lungfish import fastq", app: app, steps: [step("clumpify.sh", ["clumpify.sh"])])
        XCTAssertEqual(shownAndPosted(item(.fastqBundle), plain).shown, [], "an import with no fastp step")
        // Dedup turns adapter trimming off (`FastpDedupStep.swift:35`), and a paired merge trims by mate overlap.
        let dedupAndMerge = record("lungfish import fastq", app: app, steps: [
            step("fastp", ["fastp", "-i", "r1.fq", "-I", "r2.fq", "-D", "-A", "-G", "-Q", "-L"]),
            step("fastp", ["fastp", "-i", "r1.fq", "-I", "r2.fq", "--merge"]),
        ])
        XCTAssertEqual(shownAndPosted(item(.fastqBundle), dedupAndMerge).shown, [], "fastp steps that guess no adapter")
    }

    func testAViralReconResultShowsTheRowsOfItsBuild() throws {
        let folder = try viralReconResultFolder()
        let readOrder = try words("VIRALRECON-READ-ORDER")
        let singleEnd = try words("VIRALRECON-SE-ADAPTER-GUESS")
        let stable = shownAndPosted(item(.analysisResult, at: folder), record("Viral Recon", app: "Lungfish 2026.11.7 (12972)"))
        XCTAssertEqual(olderRows(stable.shown), [try words("VIRALRECON-LINEAGE-PREFIX"), readOrder, singleEnd])
        XCTAssertEqual(olderRowIDs(stable.posted?.map(\.backlogID)),
                       ["VIRALRECON-LINEAGE-PREFIX", "VIRALRECON-READ-ORDER", "VIRALRECON-SE-ADAPTER-GUESS"])
        // 5500 is a candidate of 2026.9.53 packaged before 8739d18dd (build 5524), which ended the all-samples row and brought in
        // the prefix defect, so it shows the all-samples row (AFFECTED-TABLE-BUILD-GAPS).
        let older = shownAndPosted(item(.analysisResult, at: folder), record("Viral Recon", app: "Lungfish 2026.9.53 (5500)"))
        XCTAssertEqual(olderRows(older.shown), [try words("VIRALRECON-LINEAGE-ALL-SAMPLES"), readOrder, singleEnd])
    }

    func testAnIVarTrackShowsTheCodonMergeRowAndAnotherCallerNothing() throws {
        // A track is a source of its bundle's picker with no sidebar type. `lungfish variants call` names
        // `lungfish-cli <version>` at its root and the app's build in its staging steps, as the record of the 2026.9.58
        // demo project does (`Analyses/minimap2-2026-09-25T00-00-00/.../variants/vc-3c4d560b-....lungfish-provenance.json`).
        let staging = step("lungfish reference-staging", ["lungfish-internal"], version: "Lungfish 2026.9.58 (5822)")
        let ivar = record("lungfish variants call", app: "lungfish-cli 2026.9.58",
                          steps: [staging, step("ivar", ["ivar", "variants", "-g", "genes.gff3"])])
        let track = shownAndPosted(item(nil), ivar)
        // Lane AFF4B's CDS row holds iVar runs with codon merging from 4974 to 18228, and 5822 lies in it.
        XCTAssertEqual(track.shown, [try words("IVAR-CODON-MERGE"), try words("GFF3-EXPORT-CDS-PHASE-ACROSS-ORIGIN")])
        XCTAssertEqual(track.posted?.map(\.backlogID), ["IVAR-CODON-MERGE", "GFF3-EXPORT-CDS-PHASE-ACROSS-ORIGIN"])
        let lofreq = record("lungfish variants call", app: "lungfish-cli 2026.9.58",
                            steps: [staging, step("lofreq", ["lofreq", "call-parallel"])])
        XCTAssertEqual(shownAndPosted(item(nil), lofreq).shown, [], "the row speaks of iVar calls only")
    }
}
