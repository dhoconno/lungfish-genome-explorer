// CLIMissingBinaryWordsTests.swift - A missing lungfish-cli says what did not run and what to do (lane X9-8, CLI-BINARY-NOT-FOUND-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The primer trim, BLAST submit and variant calling runners said `lungfish-cli binary not found` and no step. Each now says
// what did not run and to reinstall LGE, in the shape of the import runner's words (`CLIImportRunner.cliNotFoundWords`).

import XCTest
@testable import LungfishApp

final class CLIMissingBinaryWordsTests: XCTestCase {
    func testPrimerTrimSaysNoPrimersWereTrimmedAndToReinstall() {
        XCTAssertEqual(
            CLIPrimerTrimRunnerError.cliBinaryNotFound.errorDescription,
            "LGE could not find its command-line tool, lungfish-cli, so the primers were not trimmed. Reinstall LGE, then trim again."
        )
    }

    func testBlastSubmitSaysTheSearchWasNotSentAndToReinstall() {
        XCTAssertEqual(
            CLIBlastSubmitRunnerError.cliBinaryNotFound.errorDescription,
            "LGE could not find its command-line tool, lungfish-cli, so the BLAST search was not sent. Reinstall LGE, then send it again."
        )
    }

    func testVariantCallingSaysNoVariantsWereCalledAndToReinstall() {
        XCTAssertEqual(
            CLIVariantCallingRunnerError.cliBinaryNotFound.errorDescription,
            "LGE could not find its command-line tool, lungfish-cli, so no variants were called. Reinstall LGE, then call variants again."
        )
    }
}
