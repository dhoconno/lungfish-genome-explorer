// CLIEventTranscriptCoverageTests+ScratchSpelling.swift - The scratch folder in both spellings of a /tmp path
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest

/// A checkout under /private/tmp has a scratch folder that a command may print as /tmp/..., since Foundation drops a
/// leading /private when it standardizes a path. A transcript must hold /work for either spelling, or the class fails
/// from such a checkout and passes from any other (UNIT-TIER-TMP-PATH-SPELLING). This lives here because the main file
/// is past 800 lines.
extension CLIEventTranscriptCoverageTests {
    private static let privateFolder = URL(
        fileURLWithPath: "/private/tmp/wt/.build/test-artifacts/CLIEventTranscripts-A1", isDirectory: true)

    func testScratchFolderBecomesWorkWhenTheLineSpellsItWithoutPrivate() {
        let folder = Self.privateFolder
        let given = "/private/tmp/wt/.build/test-artifacts/CLIEventTranscripts-A1/out.vcf"
        let standardized = "/tmp/wt/.build/test-artifacts/CLIEventTranscripts-A1/out.vcf"
        XCTAssertEqual(ImportStreamCapture.rewrittenToWork(given, folder: folder), "/work/out.vcf")
        XCTAssertEqual(ImportStreamCapture.rewrittenToWork(standardized, folder: folder), "/work/out.vcf",
                       "The same folder spelled without /private is still the scratch folder")
        let escaped = standardized.replacingOccurrences(of: "/", with: "\\/")
        XCTAssertEqual(ImportStreamCapture.rewrittenToWork("{\"path\":\"\(escaped)\"}", folder: folder),
                       "{\"path\":\"\\/work\\/out.vcf\"}", "The slash-escaped spelling goes too")
    }

    func testOneLineHoldingBothSpellingsNeverLeavesPrivateBehind() {
        let folder = Self.privateFolder
        let line = "/private/tmp/wt/.build/test-artifacts/CLIEventTranscripts-A1/a.fa and "
            + "/tmp/wt/.build/test-artifacts/CLIEventTranscripts-A1/b.fa"
        XCTAssertEqual(ImportStreamCapture.rewrittenToWork(line, folder: folder), "/work/a.fa and /work/b.fa",
                       "The longer spelling goes first, so no /private/work is left")
    }

    func testScratchFolderGivenWithoutPrivateAlsoMatchesTheSpellingWithIt() {
        let folder = URL(fileURLWithPath: "/tmp/wt/.build/test-artifacts/CLIEventTranscripts-A1", isDirectory: true)
        let line = "/private/tmp/wt/.build/test-artifacts/CLIEventTranscripts-A1/out.vcf"
        XCTAssertEqual(ImportStreamCapture.rewrittenToWork(line, folder: folder), "/work/out.vcf")
    }

    func testAFolderOutsideTmpIsRewrittenOnlyBySpellingItWasGiven() {
        let folder = URL(fileURLWithPath: "/Users/someone/wt/.build/test-artifacts/CLIEventTranscripts-A1", isDirectory: true)
        let line = "/Users/someone/wt/.build/test-artifacts/CLIEventTranscripts-A1/out.vcf /Users/other/out.vcf"
        XCTAssertEqual(ImportStreamCapture.rewrittenToWork(line, folder: folder), "/work/out.vcf /Users/other/out.vcf")
    }
}
