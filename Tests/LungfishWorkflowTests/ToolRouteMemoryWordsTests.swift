// ToolRouteMemoryWordsTests.swift - The two shared tool routes word a tool the Mac stopped for memory as EsViritu does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import XCTest
@testable import LungfishWorkflow

/// MEM-WORDS-ROUTES (S3). macOS ends a tool with SIGKILL when the Mac runs out of memory. `micromamba run` reports that as
/// exit 137 and the native runner reports the signal's own number, 9. Both shared routes worded it as the tool's own failure,
/// "Tool 'kraken2' failed with exit code 137: Killed", with no next step. Each now gives the words of
/// ``ToolProcessMemoryStop``, the one route that EsViritu, the cell map and the Salmon index already use.
final class ToolRouteMemoryWordsTests: XCTestCase {
    private static let killedCodes: [Int32] = [137, 9]

    /// What the shared route says for `tool`, as the person reads it.
    private func sharedWords(_ tool: String) throws -> String {
        try XCTUnwrap(ToolProcessMemoryStop(tool: tool, exitCode: ToolProcessMemoryStop.killedExitCode)?.message())
    }

    func testACondaToolEndedByExit137OrSignal9ReadsAsOutOfMemory() throws {
        for code in Self.killedCodes {
            let words = CondaError.executionFailed(tool: "kraken2", exitCode: code, stderr: "Killed").errorDescription ?? ""
            XCTAssertEqual(words, try sharedWords("kraken2"), "exit \(code): \(words)")
            XCTAssertTrue(words.contains("ran out of memory"), words)
            XCTAssertFalse(words.contains("failed with exit code"), words)
        }
    }

    func testANativeToolEndedByExit137OrSignal9ReadsAsOutOfMemory() throws {
        for code in Self.killedCodes {
            let words = NativeToolError.executionFailed("samtools", code, "Killed: 9").errorDescription ?? ""
            XCTAssertEqual(words, try sharedWords("samtools"), "exit \(code): \(words)")
            XCTAssertTrue(words.contains("ran out of memory"), words)
            XCTAssertFalse(words.contains("failed with exit code"), words)
        }
    }

    /// Guard: any other end keeps the tool's own words and its stderr, as before.
    func testAnyOtherExitKeepsTheToolsOwnWords() {
        for code: Int32 in [1, 2, 8, 10, 136, 138, 143] {
            XCTAssertEqual(
                CondaError.executionFailed(tool: "kraken2", exitCode: code, stderr: "bad database").errorDescription,
                "Tool 'kraken2' failed with exit code \(code): bad database"
            )
            XCTAssertEqual(
                NativeToolError.executionFailed("samtools", code, "bad index").errorDescription,
                "Tool 'samtools' failed with exit code \(code): bad index"
            )
        }
    }

    /// W4-5 review SF1. The micromamba version probe throws `executionFailed(tool: "micromamba", ...)` with the process's
    /// status, which is the signal number for a process the system ended. A micromamba that macOS ends at launch (a signature
    /// or quarantine refusal prints "Killed: 9") is not a memory stop, since a version probe reads no data, so the probe keeps
    /// its own words and the person is not told to close other apps.
    func testTheMicromambaProbeEndedBySignal9KeepsItsOwnWords() {
        for code in Self.killedCodes {
            XCTAssertEqual(
                CondaError.executionFailed(tool: "micromamba", exitCode: code, stderr: "Killed: 9").errorDescription,
                "Tool 'micromamba' failed with exit code \(code): Killed: 9"
            )
        }
    }
}
