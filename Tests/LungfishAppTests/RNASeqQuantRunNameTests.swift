// RNASeqQuantRunNameTests.swift - The quantify row names its result (BACKLOG RNASEQ-QUANT-NO-NAME-FIELD)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `lungfish-cli rnaseq quant --name` names the result, and the row never passed it, so every result the dialog made carried the
// command's default, RNA-seq counts. The request holds the name now, and its argv, which runs, shows in the Operations row and
// parses back through the real subcommand, passes it. The row has no Threads value, since --threads changes no count.

import XCTest
@testable import LungfishApp
@testable import LungfishCLI
import LungfishCore
import LungfishKit
import LungfishWorkflow

final class RNASeqQuantRunNameTests: XCTestCase {
    private let bundles = [URL(fileURLWithPath: "/tmp/quant-project/Sample A.lungfishfastq")]
    private let project = URL(fileURLWithPath: "/tmp/quant-project")

    func testTheArgvHoldsTheNameThatWasTyped() throws {
        let request = RNASeqQuantRunRequest(
            bundleURLs: bundles, projectURL: project, setID: "grch38-ensembl-112", k: 31, decoys: .genome,
            trim: false, polyGTrimming: false, name: "Tumour and normal counts")
        let at = try XCTUnwrap(request.argv.firstIndex(of: "--name"), "\(request.argv)")
        XCTAssertEqual(request.argv[at + 1], "Tumour and normal counts")
        XCTAssertEqual(request.argv.filter { $0 == "--name" }.count, 1)
    }

    func testTheTypedNameParsesThroughTheRealQuantSubcommandAndTheRecordedCommand() throws {
        let request = RNASeqQuantRunRequest(
            bundleURLs: bundles, projectURL: project, setID: "grch38-ensembl-112", k: 31, decoys: .genome,
            trim: true, polyGTrimming: false, name: "Tumour and normal counts")
        let parsed = try RNASeqCommand.QuantSubcommand.parse(Array(request.argv.dropFirst(2)))
        XCTAssertEqual(parsed.name, "Tumour and normal counts")
        XCTAssertEqual(parsed.setID, "grch38-ensembl-112")
        let recorded = try RecordedCLICommand.parse(request.cliCommand, as: RNASeqCommand.QuantSubcommand.self)
        XCTAssertEqual(recorded.name, "Tumour and normal counts", "the row's command keeps the name when it is copied and run")
    }

    func testARequestWithNoTypedNameNamesTheCommandsDefaultAndPassesNoThreads() throws {
        let request = RNASeqQuantRunRequest(
            bundleURLs: bundles, projectURL: project, setID: "grch38-ensembl-112", k: 31, decoys: .genome,
            trim: false, polyGTrimming: false)
        let at = try XCTUnwrap(request.argv.firstIndex(of: "--name"), "every setting is named in the argv: \(request.argv)")
        XCTAssertEqual(request.argv[at + 1], "RNA-seq counts")
        XCTAssertFalse(request.argv.contains("--threads"), "the command's default of 6 suits a Mac, and the row has no Threads value")
    }
}
