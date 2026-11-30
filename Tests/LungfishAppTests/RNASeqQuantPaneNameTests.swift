// RNASeqQuantPaneNameTests.swift - The quantify pane's Name field (BACKLOG RNASEQ-QUANT-NO-NAME-FIELD)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The request already passes `--name` (`RNASeqQuantRunNameTests`). The pane had no field, so a person could not name the result
// and every one the dialog made was called RNA-seq counts. The pane's model holds the name now. It starts with the command's own
// default, passes the trimmed name to the request and refuses a blank one in the words of the import sheet. The pane has no Threads
// value, since --threads changes no count.

import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqQuantPaneNameTests: XCTestCase {
    private let inputs = [URL(fileURLWithPath: "/tmp/quant-project/Sample A.lungfishfastq")]
    private let project = URL(fileURLWithPath: "/tmp/quant-project")

    private func readyModel() -> RNASeqQuantDialogModel {
        let model = RNASeqQuantDialogModel()
        model.availableSets = [RNASeqQuantReferenceSetChoice(id: "grch38", species: "Homo sapiens")]
        model.referenceSetID = "grch38"
        return model
    }

    func testThePaneStartsWithTheNameTheCommandGives() throws {
        let model = readyModel()
        XCTAssertEqual(model.name, "RNA-seq counts")
        XCTAssertNil(model.blockingMessage(inputs: inputs, projectURL: project), "the starting name lets Run go")
        let request = try XCTUnwrap(model.makeRequest(inputs: inputs, projectURL: project))
        XCTAssertEqual(request.name, "RNA-seq counts")
    }

    func testATypedNameReachesTheRequestAndTheArgvWithoutItsEdgeSpaces() throws {
        let model = readyModel()
        model.name = "  Tumour counts \n"
        let request = try XCTUnwrap(model.makeRequest(inputs: inputs, projectURL: project))
        XCTAssertEqual(request.name, "Tumour counts", "the name is trimmed, as the import sheet's is")
        let at = try XCTUnwrap(request.argv.firstIndex(of: "--name"), "\(request.argv)")
        XCTAssertEqual(request.argv[at + 1], "Tumour counts")
        XCTAssertFalse(request.argv.contains("--threads"), "the pane has no Threads value")
    }

    func testABlankNameIsRefusedInWordsAndMakesNoRequest() {
        let model = readyModel()
        model.name = " \t "
        XCTAssertEqual(model.blockingMessage(inputs: inputs, projectURL: project), "Give the result a name.")
        XCTAssertNil(model.makeRequest(inputs: inputs, projectURL: project), "a blank name makes no request")
    }
}
