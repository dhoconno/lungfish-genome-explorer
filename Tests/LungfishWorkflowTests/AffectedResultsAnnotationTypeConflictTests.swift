// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

final class AffectedResultsAnnotationTypeConflictTests: XCTestCase {
    private let id = "ANNOTATION-TYPE-INTERSECTION"

    private func record(
        _ text: String = "Turn type=exon", buttons: String = "gene", tab: String = "annotations",
        app: String = "Lungfish 2026.12.7 (18697)", oldWriter: Bool = false, scope: String = "allMatching",
        count: Int = 1, identities: [String] = ["features:7"], extra: [String] = []
    ) -> ProvenanceEnvelope {
        let root = oldWriter ? "lungfish app annotation table export" : "lungfish bundle export-annotation-table"
        var result = ProvenanceEnvelope.fixture(workflowName: root)
        result.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        var explicit: [String: ParameterValue] = ["tab": .string(tab), "outputFormat": .string("tsv")]
        if oldWriter { explicit["scope"] = .string(scope) }
        let fields = ["allowedChromosomes=chr1", "columnFilters=", "sort=database-default:ascending",
                      "text=\(text)", "types=\(buttons)"] + extra
        result.options = ProvenanceOptions(
            explicit: explicit,
            resolvedDefaults: [
                "query": .array(fields.map(ParameterValue.string)), "rowCount": .integer(count),
                "rowIdentities": .array(identities.map(ParameterValue.string))
            ]
        )
        return result
    }

    private func warnings(_ record: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: record) else { return [] }
        return AffectedResults.rows(for: record, kind: kind).map(\.backlogID)
    }

    func testBothWritersAndReleaseBounds() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id })
        XCTAssertEqual(row.firstBuild, 4963)
        XCTAssertEqual(row.lastBuild, 18697)
        XCTAssertFalse(row.holds(build: 4962))
        XCTAssertTrue(row.holds(build: 4963))
        XCTAssertFalse(row.holds(build: 18698))
        let fixed = try XCTUnwrap(AffectedResults.fixCommitBuilds[row.fixCommit])
        XCTAssertGreaterThan(fixed, 18737)
        XCTAssertTrue(row.mayHold(build: 18737))
        XCTAssertFalse(row.mayHold(build: fixed))
        for text in ["Turn type:exon", "Turn; type=exon"] {
            XCTAssertEqual(warnings(record(text, app: "Lungfish 2026.9.36 (4963)", oldWriter: true)), [id])
            XCTAssertEqual(warnings(record(text, app: "2026.9.35", oldWriter: true)), [])
        }
        XCTAssertEqual(warnings(record("type:exon", app: "2026.9.36", oldWriter: true, scope: "selected")), [id])
        // Before the bar fix, type=exon without a semicolon was a name word, not an applied type.
        XCTAssertFalse(warnings(record(app: "2026.9.36", oldWriter: true)).contains(id))
        for app in ["2026.12.7", "lungfish-cli 2026.12.7", "Lungfish 2026.12.7 (18697)"] {
            for text in ["Turn type=exon", "type:exon", "type = exon", "Turn; type=exon,CDS", "type=gene; TYPE=exon"] {
                XCTAssertEqual(warnings(record(text, app: app)), [id], text)
            }
        }
        XCTAssertFalse(warnings(record(app: "Lungfish 2026.12.7 (dev)")).contains(id))
        let both = record("type=exon; region=chr1", app: "Lungfish 2026.11.24 (17377)")
        XCTAssertEqual(AffectedResults.kind(of: both), .annotationTableExportDroppedRule)
        XCTAssertEqual(warnings(both), ["ANNOTATION-BAR-DROPPED-RULE", id])
    }

    func testGroupedColonWithAnOperatorIsNotATypeRule() {
        XCTAssertFalse(warnings(record("Turn; type:exon=gene")).contains(id))
        XCTAssertEqual(warnings(record("Turn; type:exon")), [id])
    }

    func testRecordedRowsMayUseColonsInTrackIDsAndOldAppUUIDs() {
        let distinct = record(count: 2, identities: ["t:a:7", "b:7"])
        XCTAssertEqual(warnings(distinct), [id, "ANNOTATION-RELATED-SELECTION"])
        let oldID = "features:00000000-0000-0000-0000-000000000007"
        XCTAssertEqual(warnings(record("type:exon", app: "2026.9.36", oldWriter: true, identities: [oldID])), [id])
        for bad in [" ", "features:", "features:none", oldID] {
            XCTAssertFalse(warnings(record(identities: [bad])).contains(id))
        }
    }

    func testRejectsOverlapEmptyMalformedAndUnrelatedQueries() {
        for result in [
            record("type=exon,gene"), record("type=exon; type=gene"), record("type!=exon"),
            record("name=type:exon"), record("Turn"), record(buttons: ""), record(count: 0, identities: []),
            record(identities: []), record(identities: [""]), record(count: 2),
            record(buttons: "CDS,exon,gene"), record(tab: "variants"), record(tab: "samples"),
            record(tab: "genotypes"), record(extra: ["text=type=gene"]), record(extra: ["types=exon"])
        ] {
            XCTAssertFalse(warnings(result).contains(id))
        }
        var other = record()
        other.status = .cancelled
        XCTAssertFalse(warnings(other).contains(id))
        other = record()
        other.workflowName = "lungfish unrelated export"
        XCTAssertFalse(warnings(other).contains(id))
    }
}
