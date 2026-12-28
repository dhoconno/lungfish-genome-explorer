// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

final class AffectedResultsRelatedAnnotationTests: XCTestCase {
    private let id = "ANNOTATION-RELATED-SELECTION"

    private func notices(
        _ version: String = "2026.12.7", legacy: Bool = false, scope: String? = nil,
        count: Int = 2, ids: [String]? = ["A:1", "A:2"], tab: String = "annotations",
        root: String? = nil, text: String = ""
    ) -> [String] {
        var result = ProvenanceEnvelope.fixture(workflowName: root ?? (legacy
            ? "lungfish app annotation table export" : "lungfish bundle export-annotation-table"))
        result.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: version)
        var explicit: [String: ParameterValue] = ["tab": .string(tab), "outputFormat": .string("tsv")]
        if let scope { explicit["scope"] = .string(scope) }
        var resolved: [String: ParameterValue] = ["rowCount": .integer(count)]
        if let ids {
            resolved["rowIdentities"] = .array(ids.map(ParameterValue.string))
            resolved["query"] = .array([.string("types=gene"), .string("text=" + text)])
        }
        result.options = ProvenanceOptions(explicit: explicit, resolvedDefaults: resolved)
        guard let kind = AffectedResults.kind(of: result) else { return [] }
        return AffectedResults.rows(for: result, kind: kind).map(\.backlogID)
    }

    func testFirstWriterHasOnlyTheExplicitScopeAndCount() {
        for version in ["Lungfish 2026.8.1 (4192)", "2026.9.35"] {
            XCTAssertEqual(notices(version, legacy: true, scope: "selected", ids: nil), [id])
            XCTAssertEqual(notices(version, legacy: true, scope: "visible", ids: nil), [])
            XCTAssertEqual(notices(version, legacy: true, scope: "selected", count: 1, ids: nil), [])
        }
    }

    func testAppSnapshotsDistinguishSelectedFromAllMatching() {
        for version in ["2026.9.36", "2026.10.20"] {
            XCTAssertEqual(notices(version, legacy: true, scope: "selected"), [id])
            XCTAssertEqual(notices(version, legacy: true, scope: "allMatching"), [])
            XCTAssertEqual(notices(version, legacy: true), [])
        }
    }

    func testUnrecordedScopeAndBothKindsOfNameOrNumberCollision() {
        for version in ["2026.10.21", "2026.11.14", "lungfish-cli 2026.12.7", "Lungfish 2026.12.7 (18697)"] {
            XCTAssertEqual(notices(version), [id])
            XCTAssertEqual(notices(version, ids: ["A:1", "B:1"]), [id])
        }
        XCTAssertEqual(notices(scope: "allMatching"), [])
        XCTAssertEqual(notices(count: 1, ids: ["A:1"]), [])
        XCTAssertEqual(notices(ids: ["A:1"]), [])
        XCTAssertEqual(notices(tab: "variants"), [])
        XCTAssertEqual(notices(root: "lungfish unrelated"), [])
        XCTAssertEqual(notices("Lungfish 2026.12.7 (dev)"), [])
    }

    func testRejectsMalformedAndDuplicateRowIDs() {
        for bad in ["", ":2", "A:", "A:1", "A:01", "A:no", "A:00000000-0000-0000-0000-000000000007"] {
            XCTAssertEqual(notices(ids: ["A:1", bad]), [])
        }
        XCTAssertEqual(notices("2026.8.1", legacy: true, scope: "selected", ids: ["A:1"]), [])
        XCTAssertEqual(notices("2026.9.36", legacy: true, scope: "selected", ids: nil), [])
        XCTAssertEqual(notices("2026.9.36", legacy: true, scope: "selected",
                               ids: ["A:1", "B:00000000-0000-0000-0000-000000000007"]), [id])
    }

    func testNoticeIsConditionalAndBoundedAtTheRepair() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id })
        XCTAssertEqual(row.firstBuild, 4192)
        XCTAssertEqual(row.lastBuild, 18697)
        XCTAssertTrue(row.words.contains("If you used Select Related Gene Features"))
        XCTAssertTrue(row.words.contains("Selected Rows"))
        XCTAssertFalse(row.holds(build: 4191))
        XCTAssertTrue(row.mayHold(build: 18740))
        XCTAssertFalse(row.mayHold(build: 18741))
    }
}
