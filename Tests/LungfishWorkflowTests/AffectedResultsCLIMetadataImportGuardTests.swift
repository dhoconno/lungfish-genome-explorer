// AffectedResultsCLIMetadataImportGuardTests.swift - The records the CLI metadata import row must not reach
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane X1-6A, the clean-record guard of IMPORT-METADATA-CLI-OVERWRITES-RUN-RECORD (`AffectedResultsCLIMetadataImportTests`).
/// Green at the base, where the row does not exist, and after it: the app's import, a CLI import outside 14224 to 15288,
/// a run's own record and a result type whose run writes no root record show no CLI row.
final class AffectedResultsCLIMetadataImportGuardTests: XCTestCase {
    private typealias Row = AffectedResultsCLIMetadataImportTests

    private func ids(_ envelope: ProvenanceEnvelope, _ kind: AffectedResultKind) -> [String] {
        AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    /// The app's import from 14224 on adds itself to the record, and writes its own record only in a result that has none
    /// (d9939b95f). Its argv names the app and `import-sample-metadata` (`SampleMetadataBundleImportService.swift:76-82`),
    /// so its record shows no row of a replaced record.
    func testTheAppsImportRecordFrom14224OnShowsNoRowOfAReplacedRecord() {
        var record = ProvenanceEnvelope.fixture(
            workflowName: "Sample metadata import", toolName: LungfishAppIdentity.recordedToolName,
            argv: [LungfishAppIdentity.recordedToolName, "import-sample-metadata", "--metadata", "/Data/sheet.csv",
                   "--bundle", "/Project/Analyses/esviritu-2026-11-20", "--sample-column-index", "0"]
        )
        for version in ["Lungfish 2026.11.17 (14370)", "Lungfish 2026.11.17 (14707)", "Lungfish 2026.11.23 (15288)"] {
            record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: version)
            for kind in Row.resultKinds {
                let shown = ids(record, kind)
                for id in [Row.id] + Row.olderReplacedIDs {
                    XCTAssertFalse(shown.contains(id), "\(version) \(kind) \(id)")
                }
            }
        }
    }

    /// A CLI import up to 14223 shows the older row of its result type and not the CLI row. A build after 15288 holds the
    /// fix, and a dev build names no build, so neither shows a row of a replaced record. The later build names a later
    /// version too, since `builds(of:)` reads a build outside its version's range as the whole range
    /// (`AffectedResults.swift:205,209`), and 2026.11.23 with 15289 would read as 15277...15288.
    /// Neither fixture reaches `lastBuild`, which `testTheRowNamesTheCLIKindBuildsFixAndWords` pins with `holds(build:)`.
    func testACLIImportOutsideTheRangeShowsNoCLIRow() {
        let older = Row.cliRecord("Lungfish 2026.11.16 (14223)")
        XCTAssertEqual(ids(older, .twelveSRunRecordReplaced).filter { ([Row.id] + Row.olderReplacedIDs).contains($0) },
                       ["TWELVES-IMPORT-REPLACES-RUN-RECORD"])
        for kind in Row.resultKinds where kind != .twelveSRunRecordReplaced {
            XCTAssertEqual(ids(older, kind).filter { ([Row.id] + Row.olderReplacedIDs).contains($0) },
                           ["RECORDS-AFFECTED-OTHER-RESULT-TYPES"], "\(kind)")
        }
        for version in ["Lungfish 2026.11.28 (17400)", "Lungfish 2026.11.23 (dev)"] {
            for kind in Row.resultKinds {
                let shown = ids(Row.cliRecord(version), kind)
                for id in [Row.id] + Row.olderReplacedIDs {
                    XCTAssertFalse(shown.contains(id), "\(version) \(kind) \(id)")
                }
            }
        }
    }

    /// From the fix on the CLI keeps the run's root and adds itself as a step, so the result's record is the run's own.
    func testARunsOwnRecordInTheRangeShowsNoCLIRow() {
        var run = ProvenanceEnvelope.fixture(
            workflowName: "lungfish.esviritu.run", toolName: CLICommandIdentity.executableName,
            argv: [CLICommandIdentity.executableName, "esviritu", "run"]
        )
        run.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.21 (15190)")
        for kind in Row.resultKinds {
            XCTAssertFalse(ids(run, kind).contains(Row.id), "\(kind)")
        }
    }

    /// The record alone is no kind, so a FASTQ bundle or a folder that held no record and got the CLI import's record
    /// shows no row of it. Only the result types whose run writes a root record name the CLI kind beside their own.
    func testACLIImportRecordAloneIsNoKindAndOtherKindsShowNoCLIRow() {
        let record = Row.cliRecord("Lungfish 2026.11.23 (15288)")
        XCTAssertNil(AffectedResults.kind(of: record))
        for kind in AffectedResultKind.allCases where !Row.resultKinds.contains(kind) && kind.rawValue != Row.cliKind {
            XCTAssertFalse(ids(record, kind).contains(Row.id), "\(kind)")
        }
    }
}
