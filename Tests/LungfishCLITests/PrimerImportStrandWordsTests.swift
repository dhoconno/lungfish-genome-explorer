// PrimerImportStrandWordsTests.swift - `primers import` says what happens to a BED file with no strand column
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCLI
@testable import LungfishIO

/// PRIMER-BED-NO-STRAND-WRONG-TRIM (panel decision P5 row P3, P5-UX.md item 1). The import keeps the BED file as the
/// person gave it and prints one line that says whether primer trim and Viral Recon will take each primer's direction
/// from its name or refuse the scheme. A 6-column file prints no such line.
final class PrimerImportStrandWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrimerImportStrandWordsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func importBED(_ lines: [String], name: String) async throws -> (output: String, bed: Data, bundle: URL) {
        let bed = root.appendingPathComponent("\(name).bed")
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: bed)
        let bundle = root.appendingPathComponent("\(name).lungfishprimers")
        let command = try PrimerCommand.ImportSubcommand.parse(["--bed", bed.path, "--output", bundle.path])
        let output = try await captureStandardOutput { try command.run() }
        return (output, try Data(contentsOf: bed), bundle)
    }

    func testAFiveColumnBEDPrintsThatDirectionsComeFromTheNames() async throws {
        let result = try await importBED([
            "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\tnCoV-2019_1",
            "MN908947.3\t385\t410\tnCoV-2019_1_RIGHT\tnCoV-2019_1",
            "MN908947.3\t320\t342\tnCoV-2019_2_LEFT_alt1\tnCoV-2019_2",
            "MN908947.3\t704\t726\tnCoV-2019_2_RIGHT\tnCoV-2019_2",
        ], name: "scheme5")
        XCTAssertTrue(result.output.contains(
            "This BED file has no strand column. Primer trim and Viral Recon will take each primer's direction from the end "
                + "of its name, such as _LEFT or _RIGHT."), result.output)
        XCTAssertEqual(try Data(contentsOf: result.bundle.appendingPathComponent("primers.bed")), result.bed,
                       "the bundle's primers.bed is the file as given")
    }

    /// F10 brief item 8: an imported BED goes through the downsampler's reader, so names that give no amplicon side
    /// are refused at import, naming the file and the line, instead of being kept for primer trim and Viral Recon to
    /// refuse later.
    func testABEDWhoseNamesGiveNoDirectionIsRefusedNamingTheFileAndTheLine() async throws {
        let bed = root.appendingPathComponent("noDirections.bed")
        try Data([
            "MN908947.3\t30\t54\tamp1_LEFT",
            "MN908947.3\t385\t410\tamp1_RIGHT",
            "MN908947.3\t320\t342\tamp2_a",
            "MN908947.3\t704\t726\tamp2_b",
            "MN908947.3\t800\t826\tamp3",
        ].map { $0 + "\n" }.joined().utf8).write(to: bed)
        let bundle = root.appendingPathComponent("noDirections.lungfishprimers")
        let command = try PrimerCommand.ImportSubcommand.parse(["--bed", bed.path, "--output", bundle.path])
        XCTAssertThrowsError(try command.run()) { error in
            XCTAssertEqual(error.localizedDescription,
                           "Line 3 of noDirections.bed names primer amp2_a, which holds neither _LEFT nor _RIGHT. Name each "
                               + "primer for its amplicon, such as amp_1_LEFT and amp_1_RIGHT.")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: bundle.path), "a refused import writes no bundle")
    }

    func testASixColumnBEDPrintsNoStrandLine() async throws {
        let result = try await importBED([
            "MN908947.3\t30\t54\tamp1_LEFT\t1\t+",
            "MN908947.3\t385\t410\tamp1_RIGHT\t1\t-",
        ], name: "scheme6")
        XCTAssertTrue(result.output.contains("Primer scheme bundle written to"), result.output)
        XCTAssertFalse(result.output.contains("strand column"), result.output)
    }

    private func captureStandardOutput(_ operation: () async throws -> Void) async throws -> String {
        let pipe = Pipe()
        let originalStdout = dup(STDOUT_FILENO)
        fflush(stdout)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        do {
            try await operation()
            fflush(stdout)
        } catch {
            fflush(stdout)
            dup2(originalStdout, STDOUT_FILENO)
            close(originalStdout)
            pipe.fileHandleForWriting.closeFile()
            throw error
        }
        dup2(originalStdout, STDOUT_FILENO)
        close(originalStdout)
        pipe.fileHandleForWriting.closeFile()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
