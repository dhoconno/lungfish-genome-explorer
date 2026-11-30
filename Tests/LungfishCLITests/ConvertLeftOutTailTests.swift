// ConvertLeftOutTailTests.swift - Convert's left-out words end on the step of `convert`
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// CONVERT-TAIL-SAYS-EXPORT-AGAIN (S4, backlog-zero W5-5). `lungfish-cli convert` ended its left-out words on "Then
// export again.", which names a step that is not a command of the CLI. It now ends on "Then convert again.". The app's
// routes keep "export" (`AnnotationLeftOutTrackCompletionTests`), since a person there exports.

import Foundation
import XCTest
import LungfishCore
import LungfishTestSupport

final class ConvertLeftOutTailTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "convert-left-out-tail")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testConvertOfABundleWithAMissingTrackEndsOnConvertAgain() throws {
        let bundle = try AnnotationLeftOutTrackCLITests.makeBundle(in: root, removing: ["track-c"])
        let output = root.appendingPathComponent("NG-4tracks.gb")

        let run = try runCLI([
            "convert", bundle.path, "--to", output.path, "--to-format", "genbank", "--include-annotations",
        ])

        XCTAssertEqual(run.status, 0, "the conversion still writes. \(run.stdout) \(run.stderr)")
        let words = run.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(
            words.hasSuffix("Reopen the bundle, and if this repeats, import those annotations again. Then convert again."),
            "the words end on the step of convert. \(words)"
        )
    }

    /// Runs the built lungfish-cli and returns its exit status, standard output and standard error.
    private func runCLI(_ arguments: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
        let binary = try XCTUnwrap(
            CLISIGTERMHarness.cliBinaryURL(for: Self.self),
            "Inject LUNGFISH_CLI with the resolved swiftbuild product or build it beside the test bundle"
        )
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.environment = CLISIGTERMHarness.childEnvironment(overriding: [:])
        process.currentDirectoryURL = root
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self))
    }
}
