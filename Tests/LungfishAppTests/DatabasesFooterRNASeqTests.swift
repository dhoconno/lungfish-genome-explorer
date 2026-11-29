// DatabasesFooterRNASeqTests.swift - The Databases footer counts the RNA-seq reference sets that are installed
// (backlog row DATABASES-FOOTER-MISSES-RNASEQ)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishApp
@testable import LungfishWorkflow

/// The footer of Plugin Manager > Databases read "Total: Zero KB used" with an 18 GB RNA-seq reference set installed,
/// since its total summed the database registry alone. The footer now adds each set that is ready, by the catalog's
/// figure for it (`installedBytes`, the one the row shows), and a set that is not ready adds nothing.
@MainActor
final class DatabasesFooterRNASeqTests: XCTestCase {
    private func row(_ index: Int, _ state: ReferenceSetInstallState) -> RNASeqReferenceCatalogModel.Row {
        RNASeqReferenceCatalogModel.Row(entry: ReferenceSetCatalog.entries[index], state: state)
    }

    func testOneInstalledSetAndNoDatabasesIsMoreThanZero() {
        let total = RNASeqReferenceCatalogModel.footerBytes(databases: 0, rows: [row(0, .ready(setID: "s"))])
        XCTAssertGreaterThan(total, 0)
        XCTAssertEqual(total, 18_600_000_000)
        XCTAssertEqual(LungfishFormatters.formatBytes(total), "18.6 GB")
    }

    func testTheTotalAddsTheDatabasesAndEveryInstalledSet() {
        let total = RNASeqReferenceCatalogModel.footerBytes(
            databases: 536_870_912, rows: [row(0, .ready(setID: "a")), row(1, .ready(setID: "b"))])
        XCTAssertEqual(total, 536_870_912 + 18_600_000_000 + 15_000_000_000)
    }

    func testASetThatIsNotReadyAddsNothing() {
        let rows = [row(0, .notInstalled), row(1, .setWithoutIndex(setID: "s")), row(2, .ready(setID: "r"))]
        XCTAssertEqual(RNASeqReferenceCatalogModel.footerBytes(databases: 100, rows: rows), 100 + 10_900_000_000)
        XCTAssertEqual(RNASeqReferenceCatalogModel.footerBytes(databases: 0, rows: [row(0, .notInstalled)]), 0)
    }

    func testTheFooterHelpSaysASetCountsAtItsCatalogSizeAndIsNotMeasured() {
        XCTAssertTrue(RNASeqReferenceCatalogModel.footerHelp.contains("catalog size"))
        XCTAssertTrue(RNASeqReferenceCatalogModel.footerHelp.contains("not measured"))
    }
}
