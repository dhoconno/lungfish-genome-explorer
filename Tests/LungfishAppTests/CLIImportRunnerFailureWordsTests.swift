// CLIImportRunnerFailureWordsTests.swift - What a failed import row says when `lungfish-cli` ends badly (IMPORT-RUNNER-FAILURE-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The runner is shared by every import, the RNA-seq cards included. A row that ended with an exit status, with no command
// to run, or with a command that would not start used to read `CLI exited with status N`, `lungfish-cli binary not found`
// and `Failed to launch CLI process: <reason>`. Each now says what happened and what to try next. The detail of an exit
// keeps the text the command wrote on standard error. The import sheet shows the message and not the detail, so the message
// names the Operations panel, where the log holds what the command printed (lane X9-8, IMPORT-SHEET-DETAILS-NOT-SHOWN).

import XCTest
@testable import LungfishApp
import LungfishKit

final class CLIImportRunnerFailureWordsTests: XCTestCase {
    private let binary = URL(fileURLWithPath: "/Applications/Lungfish.app/Contents/MacOS/lungfish-cli")

    func testAnExitWithAnErrorStatusSaysWhatToDoAndTheDetailKeepsStandardError() throws {
        let failure = try XCTUnwrap(CLIImportRunner.failure(
            for: .nonZeroExit(status: 3, stderr: "Error: the table holds no samples"), sawStart: true, binaryURL: binary))
        XCTAssertEqual(
            failure.message,
            "The import stopped with an error (lungfish-cli exit status 3). "
                + "Open the Operations panel to read the log of this import, fix what it names, then import again."
        )
        let detail = try XCTUnwrap(failure.detail)
        XCTAssertTrue(detail.contains("Error: the table holds no samples"), "the detail keeps standard error: \(detail)")
    }

    /// The sheet shows the runner's message and the card's hint. Neither may send a person to details the sheet lacks.
    @MainActor
    func testTheSheetNamesTheOperationsPanelWhereTheDetailsAre() throws {
        let failure = try XCTUnwrap(CLIImportRunner.failure(
            for: .nonZeroExit(status: 3, stderr: "Error: the table holds no samples"), sawStart: true, binaryURL: binary))
        let model = RNASeqImportSheetModel(kind: .bulk, inputs: [], projectURL: URL(fileURLWithPath: "/p"))
        model.finish(.refused(failure.message))
        let message = try XCTUnwrap(model.failure)
        XCTAssertTrue(message.contains("Operations panel"), "the message names where the details are: \(message)")
        let hint = try XCTUnwrap(model.hint)
        XCTAssertTrue(hint.contains("Operations panel"), "the hint names the Operations panel: \(hint)")
        XCTAssertTrue(hint.contains("Change what the message names, then choose Import again."), "the hint keeps its step: \(hint)")
    }

    func testAMissingCommandLineToolSaysNothingWasImportedAndToReinstall() throws {
        let failure = try XCTUnwrap(CLIImportRunner.failure(for: .cliNotFound, sawStart: false, binaryURL: binary))
        XCTAssertEqual(
            failure.message,
            "LGE could not find its command-line tool, lungfish-cli, so nothing was imported. Reinstall LGE, then import again."
        )
    }

    func testACommandLineToolThatWouldNotStartNamesTheReasonAndWhatToDo() throws {
        let failure = try XCTUnwrap(CLIImportRunner.failure(for: .launchFailed("Operation not permitted"), sawStart: false, binaryURL: binary))
        XCTAssertEqual(
            failure.message,
            "LGE could not start its command-line tool (Operation not permitted). Quit and reopen LGE, and if it happens again, reinstall LGE."
        )
    }
}
