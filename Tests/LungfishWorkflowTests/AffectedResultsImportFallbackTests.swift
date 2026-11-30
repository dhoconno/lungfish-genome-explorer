// AffectedResultsImportFallbackTests.swift - The results a sample metadata import reached, by route
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RECORDS-IMPORT-FALLBACK-TYPES (BIO-a). The resolver's fallback (`ResultBundleSampleMetadataResolver.swift:38`) reaches
// no NVD folder, whose `hits.sqlite` it opens as NAO-MGS's, and no CZ ID folder, which holds no sample folder. The
// Inspector's import reaches an NVD result, whose display installs the classifier presentation
// (`MainSplitViewController+ClassifierDisplay.swift:1147-1154`), and up to Preview 2026.11.16 that import wrote its record
// over the NVD import's. So an NVD result whose record is a metadata import's of those builds shows
// RECORDS-AFFECTED-OTHER-RESULT-TYPES, and a CZ ID result, whose viewer offers no import, shows nothing.

import XCTest
@testable import LungfishWorkflow

final class AffectedResultsImportFallbackTests: XCTestCase {
    private let replaced = "RECORDS-AFFECTED-OTHER-RESULT-TYPES"

    private func record(_ workflow: String, app: String) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture(workflowName: workflow)
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        return envelope
    }

    private func ids(_ envelope: ProvenanceEnvelope, _ kind: AffectedResultKind) -> [String] {
        AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testAnNVDResultWhoseRecordAMetadataImportReplacedShowsTheReplacedRecordRow() {
        let imported = record("Sample metadata import", app: "Lungfish 2026.11.16 (14223)")
        XCTAssertTrue(ids(imported, .nvd).contains(replaced), "\(ids(imported, .nvd))")
        XCTAssertFalse(ids(record("Sample metadata import", app: "Lungfish 2026.11.17 (14707)"), .nvd).contains(replaced),
                       "an import since RECORDS adds a step to the run's record")
        XCTAssertFalse(ids(record("NVD import", app: "Lungfish 2026.11.16 (14223)"), .nvd).contains(replaced),
                       "the NVD import's own record")
    }

    func testACZIDResultWhichNoImportReachesShowsNoReplacedRecordRow() {
        let imported = record("Sample metadata import", app: "Lungfish 2026.11.16 (14223)")
        XCTAssertFalse(ids(imported, .czIdImport).contains(replaced))
    }
}
