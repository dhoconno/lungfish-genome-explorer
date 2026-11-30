// Kraken2ViewStateDecodeTests.swift - A Kraken2 view kept before its closed-taxa field still decodes (W12-3 review SF3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishTaxonomyUI

/// The Kraken2 view state gained `closedTopLevelTaxa` for VS-RESET-KRAKEN2 and kept its schema version at 1, since the
/// field is optional and synthesized Codable reads a key that is not there as nil. The store holds views kept before the
/// field, so this pins that such an entry decodes, keeps the rest of its view and reads as no taxon closed. A later
/// `CodingKeys` or a custom decoder that required the key would turn every older kept view into a lost one.
final class Kraken2ViewStateDecodeTests: XCTestCase {
    func testAKraken2ViewKeptBeforeClosedTopLevelTaxaStillDecodes() throws {
        var view = TaxonomyViewMemory()
        view.filterText = "Ribo"
        let encoded = try JSONEncoder().encode(Kraken2ViewState(view: view, closedTopLevelTaxa: ["x"]))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNotNil(object["closedTopLevelTaxa"], "the field is written")

        object.removeValue(forKey: "closedTopLevelTaxa")
        let older = try JSONDecoder().decode(
            Kraken2ViewState.self, from: JSONSerialization.data(withJSONObject: object)
        )

        XCTAssertNil(older.closedTopLevelTaxa, "an entry kept before the field reads as none closed")
        XCTAssertEqual(older.view.filterText, "Ribo", "the rest of the kept view comes back")
    }
}
