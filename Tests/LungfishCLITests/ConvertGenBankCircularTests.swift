// ConvertGenBankCircularTests.swift - A circular GenBank convert keeps its topology and its origin site
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN (BIO S1, review W3A-3 B1). The writer prints a span or a site across the origin
// as read only for a circular record, and `lungfish-cli convert` wrote every GenBank output with a linear LOCUS. So a
// circular record's site `20^1` still came out as the two-base `join(20,1)` and the record lost its topology.

import Foundation
import XCTest
import LungfishTestSupport

final class ConvertGenBankCircularTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "convert-genbank-circular")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testACircularGenBankConvertKeepsItsTopologyAndItsOriginSite() throws {
        let input = root.appendingPathComponent("in.gb")
        try Self.circularRecord.write(to: input, atomically: true, encoding: .utf8)
        let output = root.appendingPathComponent("out.gb")

        let run = try runCLI([
            "convert", input.path, "--to", output.path, "--to-format", "genbank", "--include-annotations",
        ])

        XCTAssertEqual(run.status, 0, run.stdout + run.stderr)
        let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        let lines = text.components(separatedBy: "\n")
        XCTAssertTrue(lines.first?.contains(" circular") ?? false, lines.first ?? text)
        XCTAssertTrue(lines.contains("     misc_feature    16..5"), text)
        XCTAssertTrue(lines.contains("     misc_feature    20^1"), text)
        XCTAssertFalse(text.contains("join(20,1)"), text)
    }

    /// A linear record keeps its linear LOCUS.
    func testALinearGenBankConvertStaysLinear() throws {
        let input = root.appendingPathComponent("linear.gb")
        try Self.circularRecord.replacingOccurrences(of: "circular", with: "linear  ")
            .replacingOccurrences(of: "16..5", with: "5..16").replacingOccurrences(of: "20^1", with: "9^10")
            .write(to: input, atomically: true, encoding: .utf8)
        let output = root.appendingPathComponent("linear-out.gb")

        let run = try runCLI([
            "convert", input.path, "--to", output.path, "--to-format", "genbank", "--include-annotations",
        ])

        XCTAssertEqual(run.status, 0, run.stdout + run.stderr)
        let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        XCTAssertTrue(text.components(separatedBy: "\n").first?.contains(" linear") ?? false, text)
        XCTAssertTrue(text.contains("     misc_feature    9^10"), text)
    }

    /// The 20 bp circular record of `GenBankFeatureLineTests.circularRecord` with a span and a site across the origin.
    static let circularRecord = """
        LOCUS       circA                     20 bp    DNA     circular SYN 01-JAN-2026
        DEFINITION  Synthetic circular record for the feature line rule.
        FEATURES             Location/Qualifiers
             misc_feature    16..5
             misc_feature    20^1
        ORIGIN
                1 acgtacgtac ggttaaccgg
        //

        """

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
