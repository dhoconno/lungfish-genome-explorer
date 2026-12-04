// ConvertGenBankRemotePartTests.swift - A GenBank convert leaves out a feature it cannot place and says so
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GENBANK-STRICT-READ-STOPS-ON-ONE-FEATURE (S3, backlog-zero W3A-3 row 2, review X1-4 section 4.1). One feature whose
// location names bases in another record stopped a whole `lungfish-cli convert` of a GenBank file. The convert now reads
// the file as the bundle import does: it writes the other features and prints one `Warning:` line on standard error for
// the left-out feature, naming the record, the feature, its location and the line of its feature key.

import Foundation
import XCTest
import LungfishTestSupport

final class ConvertGenBankRemotePartTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "convert-genbank-remote-part")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The CDS on line 8 names bases in AB123456.1. The GFF3 holds the gene and no CDS, and standard error holds one
    /// warning that names the CDS, its location's accession and line 8.
    func testAGenBankFileWithARemotePartConvertsWithoutThatFeatureAndSaysSo() throws {
        let input = root.appendingPathComponent("remote.gb")
        try Self.recordWithARemotePart.write(to: input, atomically: true, encoding: .utf8)
        let output = root.appendingPathComponent("remote.gff3")

        let run = try runCLI([
            "convert", input.path, "--to", output.path, "--to-format", "gff3", "--include-annotations",
        ])

        XCTAssertEqual(run.status, 0, run.stdout + run.stderr)
        let gff3 = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        let types = gff3.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { line -> String? in
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            return columns.count > 2 ? String(columns[2]) : nil
        }
        XCTAssertEqual(types, ["gene"], gff3)
        let warnings = run.stderr.split(separator: "\n").filter { $0.hasPrefix("Warning: ") }
        XCTAssertEqual(warnings.count, 1, run.stderr)
        let warning = warnings.first.map(String.init) ?? ""
        XCTAssertTrue(warning.contains("names bases in another record (AB123456.1)"), warning)
        XCTAssertTrue(warning.contains("feature CDS"), warning)
        XCTAssertTrue(warning.contains("line 8"), warning)
    }

    /// A linear record whose gene reads and whose CDS, on line 8, names bases in another record.
    static let recordWithARemotePart = """
        LOCUS       REMOTE1                 20 bp    DNA     linear   UNK 01-JAN-2024
        DEFINITION  One feature names bases in another record.
        ACCESSION   REMOTE1
        VERSION     REMOTE1.1
        FEATURES             Location/Qualifiers
             gene            1..20
                             /gene="g1"
             CDS             join(AB123456.1:1..5,7..9)
                             /gene="g1"
        ORIGIN
                1 atgcatgcat gcatgcatgc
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
