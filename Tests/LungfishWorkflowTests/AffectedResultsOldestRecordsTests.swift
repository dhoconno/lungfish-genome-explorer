// AffectedResultsOldestRecordsTests.swift - The builds of a `Lungfish <version> (dev)` root an older release's CLI wrote
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog AFFECTED-OLDEST-RECORDS-UNNAMED (ruling BIO-a, lane W8-2 row 4). Until 1349ff499 (build 5807, 2026-09-29) the CLI
// inside the app read no build, so every record it wrote, among them the analyses the app ran through it, named
// `Lungfish <version> (dev)` at its root. Such a root of a published release up to 2026.9.57 (5806) takes the builds of its
// version, as a bare version does. A later `(dev)`, a version that was never published and a version before CalVer stay
// unnamed, since an unpackaged process records `(dev)` too.

import XCTest
import LungfishCore
@testable import LungfishWorkflow

final class AffectedResultsOldestRecordsTests: XCTestCase {
    private func record(_ appVersion: String) -> ProvenanceEnvelope {
        var record = ProvenanceEnvelope.fixture()
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        return record
    }

    func testADevRootOfAReleaseBeforeTheCLIRecordedBuildsTakesTheBuildsOfItsVersion() {
        let old = record("Lungfish 2026.9.10 (dev)")
        XCTAssertEqual(AffectedResults.builds(of: old), 4503...4505, "the builds after 2026.9.9 (4502) up to 2026.9.10")
        let ids = AffectedResults.rows(for: old, kind: .viralRecon).map(\.backlogID)
        XCTAssertTrue(ids.contains("VIRALRECON-READ-ORDER"), "\(ids)")
        XCTAssertTrue(ids.contains("VIRALRECON-LINEAGE-ALL-SAMPLES"), "\(ids)")
        XCTAssertEqual(AffectedResults.builds(of: record("Lungfish 2026.9.57 (dev)")), 5752...5806,
                       "2026.9.57, the last release before 1349ff499")
    }

    func testALaterDevRootAndAVersionNeverPublishedStayUnnamed() {
        for text in ["Lungfish 2026.9.58 (dev)", "Lungfish 2026.11.7 (dev)", "Lungfish 2026.9.5 (dev)",
                     "Lungfish \(LungfishAppVersion.developmentBaseline) (dev)", "Lungfish 2026.9.10 (abc)",
                     "Lungfish 1.2.0 (dev)"] {
            XCTAssertNil(AffectedResults.builds(of: record(text)), text)
        }
        XCTAssertEqual(AffectedResults.rows(for: record("Lungfish 2026.11.7 (dev)"), kind: .viralRecon), [])
    }
}
