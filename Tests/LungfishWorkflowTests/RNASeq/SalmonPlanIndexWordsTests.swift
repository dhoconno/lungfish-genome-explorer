// SalmonPlanIndexWordsTests.swift - The no-index refusal of a salmon plan names the salmon of the plan's image
// (backlog-zero 2026-11-29 lane W3-2, SALMON-PLAN-NO-INDEX-WORDS-KEY-VERSION)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

/// The plan's key takes the image's salmon version and `rnaseq index` builds with this Mac's salmon, so with another
/// salmon on the Mac the old words sent the person round "build it" with no end. The words name the version the key needs.
final class SalmonPlanIndexWordsTests: XCTestCase {
    func testTheNoIndexRefusalNamesTheSalmonVersionOfThePlansImage() throws {
        let storage = try TestTempDirectory.make(prefix: "salmon-plan-index-words")
        defer { TestTempDirectory.cleanup(storage) }
        let key = SalmonIndexKey(setID: "set-0123456789ab", salmonVersion: "2.11.0", k: 31, decoys: .genome)
        XCTAssertThrowsError(try SalmonPlan.indexEntries(key: key, storageRoot: storage)) { error in
            let words = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(words.contains("The plan's image runs salmon 2.11.0, so the index must be one that salmon 2.11.0 built."),
                          words)
            XCTAssertTrue(words.contains("which uses this Mac's salmon, check that the index it names is "
                + "salmon-2.11.0-k31-genome-decoys, then write the plan again."), words)
            XCTAssertTrue(words.contains("lungfish-cli rnaseq index --set set-0123456789ab"), words)
            // The next step when this Mac's salmon is not the image's (review W3-2 SF-1).
            XCTAssertTrue(words.contains("If it names another folder, this Mac's salmon is not salmon 2.11.0, and no plan of this "
                + "image can be written until it is."), words)
        }
    }
}
