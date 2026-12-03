// ClassifierDatabaseBuildSamtoolsWordsTests.swift - A build that needs samtools names Required Setup (lane X9-8, BUILDDB-SAMTOOLS-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A TaxTriage batch with BAMs, opened before Required Setup installed samtools, showed `Build failed: lungfish-cli exited with
// status 1: Error: Managed samtools is required ... rerun build-db.` The words are the CLI's, which stay as they are, so the
// app maps the case. It names Required Setup and the step, and shows no command-line term. Any other failure keeps its words.

import XCTest
import LungfishKit
@testable import LungfishApp

final class ClassifierDatabaseBuildSamtoolsWordsTests: XCTestCase {
    /// The sentence of `BuildDbCommand.swift:52`. The enum that holds it is private, so the sentence is copied.
    private static let cliSentence = "Managed samtools is required to compute build-db read counts. "
        + "Install the managed samtools environment and rerun build-db."

    /// What the placeholder shows after the CLI exits 1 with `stderr`, as `LungfishCLIRunner` words the exit.
    private func shown(afterStandardError stderr: String) -> String {
        MainSplitViewController.databaseBuildFailureWords(
            LungfishCLIRunner.RunError.nonZeroExit(status: 1, stderr: stderr).localizedDescription)
    }

    func testTheSamtoolsRefusalNamesRequiredSetupAndTheStepToTake() {
        let words = shown(afterStandardError: "Error: " + Self.cliSentence)
        XCTAssertTrue(words.contains("Required Setup"), "the words name Required Setup: \(words)")
        XCTAssertTrue(
            words.contains("Welcome window") && words.contains("Install"), "the words say where to install it: \(words)")
        XCTAssertTrue(words.contains("Retry"), "the words say to choose Retry after it: \(words)")
    }

    func testTheSamtoolsRefusalShowsNoCommandLineTerm() {
        let words = shown(afterStandardError: "Error: " + Self.cliSentence)
        for term in ["build-db", "managed samtools environment", "lungfish-cli", "exited with status"] {
            XCTAssertFalse(words.contains(term), "\(term) is a command-line term a person cannot use: \(words)")
        }
    }

    func testAnotherFailureKeepsItsWords() {
        XCTAssertEqual(
            shown(afterStandardError: "Error: the disk is full"),
            "Build failed: lungfish-cli exited with status 1: Error: the disk is full"
        )
    }
}
