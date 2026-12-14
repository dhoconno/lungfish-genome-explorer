// PrimerSchemePresentationTests.swift - Pickers order built-in schemes by status, group them by organism and label drafts
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// F10 brief item 4: about a hundred built-in schemes, so the pickers group them by organism, order each group by
/// upstream status (validated, tested, draft, deprecated), show organism, amplicon size and status, and label a draft
/// "draft, not validated upstream". A filter narrows the list by name, organism or catalogue id.
final class PrimerSchemePresentationTests: XCTestCase {
    private static let schemes = AmpliconPrimerSchemeResolver.builtInSchemes()

    private func scheme(_ name: String) throws -> PrimerSchemeBundle {
        try XCTUnwrap(Self.schemes.first { $0.manifest.name == name }, name)
    }

    func testStatusesOrderValidatedTestedDraftNoneDeprecated() {
        XCTAssertEqual(["deprecated", nil, "draft", "tested", "validated"]
            .sorted { PrimerSchemePresentation.statusRank($0) < PrimerSchemePresentation.statusRank($1) },
                       ["validated", "tested", "draft", nil, "deprecated"])
        XCTAssertEqual(PrimerSchemePresentation.statusLabel("draft"), "draft, not validated upstream")
        XCTAssertNil(PrimerSchemePresentation.statusLabel(nil))
    }

    func testATitleShowsTheAmpliconSizeAndTheStatus() throws {
        XCTAssertEqual(PrimerSchemePresentation.title(of: try scheme("artic-sars-cov-2-1200-v5.2.0")),
                       "artic-sars-cov-2 1200 bp v5.2.0 · draft, not validated upstream", "a size the name gives shows once")
        XCTAssertEqual(PrimerSchemePresentation.title(of: try scheme("ARTIC-SARS-CoV-2-V5.3.2")),
                       "ARTIC SARS-CoV-2 V5.3.2 · 400 bp · validated")
    }

    func testTheBuiltInsGroupByOrganismAndEachGroupGoesByStatus() throws {
        let groups = PrimerSchemePresentation.organismGroups(Self.schemes)
        XCTAssertEqual(groups.map(\.schemes.count).reduce(0, +), Self.schemes.count)
        let sars = try XCTUnwrap(groups.first { $0.organism == "Severe acute respiratory syndrome coronavirus 2" })
        let ranks = sars.schemes.map { PrimerSchemePresentation.statusRank($0.manifest.catalogue?.status) }
        XCTAssertEqual(ranks, ranks.sorted(), "validated first, deprecated last")
        XCTAssertEqual(sars.schemes.first.map { PrimerSchemePresentation.statusRank($0.manifest.catalogue?.status) }, 0)
        XCTAssertTrue(groups.contains { $0.organism == "Monkeypox virus" })
        XCTAssertEqual(groups.map(\.organism), groups.map(\.organism).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }, "groups go alphabetically")
    }

    func testTheFilterMatchesNameOrganismAndCatalogueId() throws {
        let mpox = try scheme("artic-inrb-mpox-2500-v1.0.1")
        XCTAssertTrue(PrimerSchemePresentation.matches(mpox, filter: "monkeypox"))
        XCTAssertTrue(PrimerSchemePresentation.matches(mpox, filter: "inrb 2500"))
        XCTAssertTrue(PrimerSchemePresentation.matches(mpox, filter: "artic-inrb-mpox/2500/v1.0.1"))
        XCTAssertFalse(PrimerSchemePresentation.matches(mpox, filter: "dengue"))
        XCTAssertTrue(PrimerSchemePresentation.matches(mpox, filter: "  "))
    }
}
