// SalmonQuantFolderStrandRefusalWordsTests.swift - the strand refusal names the folders and the step (backlog-zero lane X2-3, SALMON-STRAND-REFUSAL-NO-FOLDER)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// SALMON-STRAND-REFUSAL-NO-FOLDER: folders run with two strands of salmon's `-l` are refused as two routes. The refusal
/// named no folder and no next step, so a person with many folders could not tell which of them ran which `-l`.
final class SalmonQuantFolderStrandRefusalWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "salmon-strand-refusal") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private func folder(_ name: String, libType: String) throws -> SalmonQuantFolder {
        let url = try SalmonQuantFolderStrandRouteTests.copy(
            "SRR896663", as: name, into: root, file: "cmd_info.json", replacing: "\"libType\": \"A\"", with: "\"libType\": \"\(libType)\"")
        return try SalmonQuantFolderReader.read(folder: url)
    }

    /// S1 and S3 ran `-l ISR` and S2 ran `-l IU`. The words name the samples of each strand and say what to do.
    func testTheRefusalNamesTheFoldersOfEachStrandAndTheStep() throws {
        let folders = [try folder("S1", libType: "ISR"), try folder("S2", libType: "IU"), try folder("S3", libType: "ISR")]
        XCTAssertThrowsError(try SalmonQuantFolderReader.route(folders, tx2geneName: nil)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "The salmon folders differ in their library strand set by salmon's -l "
                    + "(SR in S1, S3; U in S2. Import one strand at a time, or run salmon again with one -l for all), "
                    + "so their counts come from two routes and cannot share one table.")
        }
    }

    /// A folder whose `cmd_info.json` states no `-l` is named too, as a strand that is not recorded.
    func testAFolderThatStatesNoLibTypeIsNamedAsNotRecorded() throws {
        let folders = [try folder("S1", libType: "ISR"), try folder("S2", libType: "ISR")]
        var unstated = folders[1]
        unstated.quality.libTypeOption = nil
        XCTAssertThrowsError(try SalmonQuantFolderReader.route([folders[0], unstated], tx2geneName: nil)) { error in
            let words = error.localizedDescription
            XCTAssertTrue(words.contains("(Not recorded in S2; SR in S1."), words)
        }
    }

    /// The other route keys name the samples of each value too, with the general step, since salmon's -l is not their
    /// setting (SALMON-ROUTES-DIFFER-OTHER-LABELS-NO-FOLDER).
    func testTheOtherRouteKeysNameTheFoldersOfEachValueAndTheGeneralStep() throws {
        var folders = [try folder("S1", libType: "ISR"), try folder("S2", libType: "ISR")]
        folders[1].quality.optType = "other"
        folders[0].quality.optType = "vb"
        XCTAssertThrowsError(try SalmonQuantFolderReader.route(folders, tx2geneName: nil)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "The salmon folders differ in their optimization method (opt_type) (other in S2; vb in S1. "
                    + "Import the folders of one value at a time, or quantify them again with one setting), "
                    + "so their counts come from two routes and cannot share one table.")
        }
    }
}
