// AffectedResultsKraken2SelectionTests.swift - Only the app's Kraken2 extractions can carry a hidden selection
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

final class AffectedResultsKraken2SelectionTests: XCTestCase {
    private let chart = "KRAKEN2-FILTERED-CHART-EXTRACTION"
    private let saved = "KRAKEN2-FILTERED-RESULTS-EXTRACTION"
    private let cell = "KRAKEN2-CELL-ACTION-EXTRACTION"
    private let batch = #"[{"accessions":[],"sample":"S2","taxIds":[42]}]"#
    private let single = #"[{"accessions":[],"sample":null,"taxIds":[42]}]"#

    private func bundle(_ json: String, tool: String = "Kraken2") -> ProvenanceEnvelope {
        var record = ProvenanceEnvelope.fixture(workflowName: "Classifier Read Extraction", toolName: tool)
        record.options = ProvenanceOptions(explicit: ["selectionsJSON": .string(json)])
        return record
    }

    private func file(_ sample: ParameterValue, tool: String = "kraken2") -> ProvenanceEnvelope {
        var record = ProvenanceEnvelope.fixture(workflowName: "lungfish app classifier read extraction")
        record.options = ProvenanceOptions(explicit: [
            "tool": .string(tool),
            "selections": .array([.dictionary(["sample": sample, "accessions": .array([]), "taxIds": .array([.integer(42)])])]),
        ])
        return record
    }

    private func shown(_ original: ProvenanceEnvelope, _ version: String) -> [String] {
        var record = original
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: version)
        guard let kind = AffectedResults.kind(of: record) else { return [] }
        return AffectedResults.rows(for: record, kind: kind).map(\.backlogID)
    }

    func testBothAppWritersIncludeSingleAndBatchSelectionsAndGiveOneWarning() {
        for record in [bundle(single), bundle(batch), file(.null), file(.string("S2"))] {
            XCTAssertEqual(AffectedResults.kind(of: record), .kraken2AppReadExtraction)
            XCTAssertEqual(shown(record, "Lungfish 2026.8.1 (4192)"), [chart])
            XCTAssertEqual(shown(record, "Lungfish 2026.11.14 (13927)"), [chart], "patch from 2026.11.7")
            XCTAssertEqual(shown(record, "Lungfish 2026.11.24 (16793)"), [chart])
            XCTAssertEqual(shown(record, "Lungfish 2026.11.24 (16794)"), [saved])
            XCTAssertEqual(shown(record, "Lungfish 2026.12.7 (18697)"), [saved])
            XCTAssertEqual(shown(record, "Lungfish 2026.12.8 (18707)"), [saved])
            XCTAssertEqual(shown(record, "Lungfish 2026.12.8 (18708)"), [chart])
            XCTAssertEqual(shown(record, "Lungfish 2026.12.8 (18709)"), [cell])
            XCTAssertEqual(shown(record, "Lungfish 2026.12.8 (18710)"), [cell])
            XCTAssertEqual(shown(record, "Lungfish 2026.12.8 (18744)"), [cell])
        }
    }

    func testEachRouteKeepsItsOwnBuildBoundsAndWords() throws {
        let chartRow = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == chart })
        let savedRow = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == saved })
        XCTAssertFalse(chartRow.holds(build: 1054))
        XCTAssertTrue(chartRow.holds(build: 1055))
        XCTAssertFalse(savedRow.holds(build: 16793))
        XCTAssertTrue(savedRow.holds(build: 16794))
        XCTAssertTrue(savedRow.mayHold(build: 18707))
        XCTAssertFalse(savedRow.mayHold(build: 18708))
        XCTAssertTrue(chartRow.mayHold(build: 18708))
        XCTAssertFalse(chartRow.mayHold(build: 18709))
        XCTAssertFalse(chartRow.words.contains("BLAST"))
        XCTAssertTrue(savedRow.words.contains("chart"))
        XCTAssertTrue(savedRow.words.contains("BLAST"))
        for row in [chartRow, savedRow] {
            XCTAssertEqual(row.kinds, [.kraken2AppReadExtraction])
            XCTAssertEqual(row.lastBuild, 18697)
            XCTAssertTrue(row.words.contains("extract again"))
        }
    }

    func testCellActionHasItsOwnBoundsAndDoesNotReplaceTheOtherRegistryRows() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == cell })
        XCTAssertEqual(row.firstBuild, 5934)
        XCTAssertEqual(row.lastBuild, 18697)
        XCTAssertEqual(row.kinds, [.kraken2AppReadExtraction])
        XCTAssertFalse(row.holds(build: 5933))
        XCTAssertTrue(row.holds(build: 5934))
        let fixed = try XCTUnwrap(AffectedResults.fixCommitBuilds[row.fixCommit])
        XCTAssertGreaterThan(fixed, 18744)
        XCTAssertTrue(row.mayHold(build: fixed - 1))
        XCTAssertFalse(row.mayHold(build: fixed))
        XCTAssertEqual(shown(bundle(single), "Lungfish 2026.12.8 (\(fixed - 1))"), [cell])
        XCTAssertEqual(shown(bundle(single), "Lungfish 2026.12.8 (\(fixed))"), [])
        let ids = AffectedResults.rows(forBuilds: 18697...18697, kind: .kraken2AppReadExtraction).map(\.backlogID)
        XCTAssertEqual(ids, [chart, saved, cell])
    }

    func testOnlyApplicableRoutesAppearInOneWarning() throws {
        func notice(_ version: String) throws -> AffectedResultRow {
            var record = file(.string("S2"))
            record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: version)
            let matches = AffectedResults.rows(for: record, kind: .kraken2AppReadExtraction)
            XCTAssertEqual(matches.count, 1, version)
            return try XCTUnwrap(matches.first)
        }
        for version in ["Lungfish 2026.9.73 (5933)", "2026.9.73"] {
            let early = try notice(version)
            XCTAssertEqual(early.backlogID, chart)
            XCTAssertFalse(early.words.contains("accessibility"))
        }
        for version in ["Lungfish 2026.9.73 (5934)", "Lungfish 2026.11.14 (13927)", "2026.11.24",
                        "Lungfish 2026.12.8 (18708)"] {
            let mixed = try notice(version)
            XCTAssertEqual(mixed.backlogID, chart)
            XCTAssertTrue(mixed.words.contains("chart"))
            XCTAssertTrue(mixed.words.contains("accessibility"))
            XCTAssertFalse(mixed.words.contains("BLAST"))
        }
        for version in ["Lungfish 2026.11.24 (16794)", "2026.12.7", "Lungfish 2026.12.8 (18707)"] {
            let all = try notice(version)
            XCTAssertEqual(all.backlogID, saved)
            XCTAssertTrue(all.words.contains("chart"))
            XCTAssertTrue(all.words.contains("BLAST"))
            XCTAssertTrue(all.words.contains("accessibility"))
            XCTAssertEqual(all.words.components(separatedBy: "extract again").count, 2)
        }
        let only = try notice("Lungfish 2026.12.8 (18744)")
        XCTAssertEqual(only.backlogID, cell)
        XCTAssertTrue(only.words.contains("accessibility"))
        XCTAssertTrue(only.words.contains("extract again"))
        XCTAssertFalse(only.words.contains("chart"))
        XCTAssertFalse(only.words.contains("BLAST"))
    }

    func testAmbiguousAndUnpackagedVersions() {
        let record = bundle(batch)
        XCTAssertEqual(shown(record, "2026.11.24"), [chart], "the range straddles the start of saved Results")
        XCTAssertEqual(shown(record, "2026.12.7"), [saved])
        for version in ["unknown", "Lungfish 2026.12.7 (1)", "Lungfish 2026.12.7 (dev)", "2026.12.8",
                        "Lungfish 2026.12.8 (18697)", "Lungfish 2026.12.9 (18707)"] {
            XCTAssertEqual(shown(record, version), [], version)
        }
    }

    // ExtractReadsCommand records the same nested selectors as the app File writer in its final CLI record.
    func testOnlyTheAppFileWarnsWhenTheFinalCLIRecordHasTheSameKraken2Selection() {
        let version = "Lungfish 2026.12.7 (18697)"
        let runtime = ProvenanceRuntimeIdentity(appVersion: version)
        let options = file(.string("S2")).options
        let appName = LungfishAppIdentity.recordedToolName
        let app = ProvenanceEnvelope(
            workflowName: "lungfish app classifier read extraction", workflowVersion: version,
            toolName: appName, toolVersion: version, tool: ProvenanceToolIdentity(name: appName, version: version, kind: "gui"),
            options: options, runtimeIdentity: runtime, exitStatus: 0
        )
        var explicit = options.explicit
        explicit["strategy"] = .string("Classifier")
        explicit["selectionArgv"] = .array([.string("--sample"), .string("S2"), .string("--taxon"), .string("42")])
        explicit["taxIds"] = .array([.integer(42)])
        explicit["resolvedTaxIds"] = .array([.integer(42)])
        explicit["includeChildren"] = .boolean(true)
        let cliName = "lungfish extract reads"
        let cli = ProvenanceEnvelope(
            workflowName: cliName, workflowVersion: version,
            toolName: cliName, toolVersion: version, tool: ProvenanceToolIdentity(name: cliName, version: version, kind: "cli"),
            options: ProvenanceOptions(explicit: explicit), runtimeIdentity: runtime, exitStatus: 0
        )

        XCTAssertEqual(AffectedResults.kind(of: app), .kraken2AppReadExtraction)
        XCTAssertEqual(shown(app, version), [saved])
        XCTAssertNil(AffectedResults.kind(of: cli))
        XCTAssertEqual(shown(cli, version), [])

        // Isolate the workflow name from the tool identity and the CLI's additional options.
        var changedRoot = app
        changedRoot.workflowName = cliName
        XCTAssertNil(AffectedResults.kind(of: changedRoot))
    }

    func testNoGuessFromTheCLIClassifierAloneOrDamagedSelections() {
        var cli = bundle(batch, tool: "Classifier")
        cli.options = ProvenanceOptions(explicit: ["tool": .string("kraken2"), "strategy": .string("Classifier")])
        XCTAssertNil(AffectedResults.kind(of: cli))
        cli.workflowName = "lungfish extract reads"
        XCTAssertNil(AffectedResults.kind(of: cli))
        var failed = file(.null)
        failed.status = .failed
        var missing = file(.null)
        missing.options = ProvenanceOptions(explicit: ["tool": .string("kraken2")])
        var ambiguous = bundle(batch)
        ambiguous.options = ProvenanceOptions(explicit: ["strategy": .string("Classifier"), "selectionsJSON": .string(batch)])
        for record in [failed, missing, ambiguous, bundle("["), bundle("[]"), bundle(#"[{"sample":"S1","taxIds":[]}]"#),
                       bundle(batch, tool: "NVD"), file(.null, tool: "esviritu")] {
            XCTAssertNil(AffectedResults.kind(of: record))
        }
        XCTAssertEqual(AffectedResults.kind(of: file(.null, tool: "taxtriage")), .taxTriageReadExtraction)
        XCTAssertEqual(AffectedResults.kind(of: bundle(batch, tool: "TaxTriage")), .taxTriageReadExtraction)
    }
}
