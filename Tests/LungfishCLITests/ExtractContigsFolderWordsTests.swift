// ExtractContigsFolderWordsTests.swift - `extract contigs --contigs <a folder>` says the path is a folder
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import XCTest
@testable import LungfishCLI
@testable import LungfishCore
@testable import LungfishIO

/// EXTRACTBUNDLE (walk of Preview 2026.11.28, W2 b). `--contigs` takes a FASTA file. Given a folder, the command read it
/// as a file and said "The file "alias60.lungfishref" doesn't exist.", which is false, since the folder exists. It now
/// says the path is a folder, and for a reference bundle names the genome FASTA its manifest names and the command
/// that extracts from the bundle itself.
final class ExtractContigsFolderWordsTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("extract-contigs-folder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    /// The words the command's checks give for `arguments`, or "" when it accepts them.
    private func words(_ arguments: [String]) -> String {
        do {
            _ = try ExtractContigsSubcommand.parse(arguments)
            return ""
        } catch {
            return ExtractContigsSubcommand.message(for: error)
        }
    }

    func testAReferenceBundleFolderNamesItsGenomeFASTAAndExtractSequence() throws {
        let bundleURL = scratch.appendingPathComponent("alias60.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "alias60", identifier: "org.lungfish.tests.extract-contigs-folder",
            source: SourceInfo(organism: "Test organism", assembly: "alias60"),
            genome: GenomeInfo(
                path: "genome/sequence.fa.gz", indexPath: "genome/sequence.fa.gz.fai", totalLength: 60,
                chromosomes: [ChromosomeInfo(name: "NC_045512.2", length: 60, offset: 13, lineBases: 60, lineWidth: 61)]
            )
        )
        try manifest.save(to: bundleURL)

        let said = words([
            "--contigs", bundleURL.path, "--contig", "aliasRegion", "--bundle", "--project-root", scratch.path,
        ])
        XCTAssertTrue(said.contains("alias60.lungfishref is a reference bundle folder"), "says what the path is: \(said)")
        XCTAssertTrue(
            said.contains(bundleURL.appendingPathComponent("genome/sequence.fa.gz").path), "names the genome FASTA: \(said)"
        )
        XCTAssertTrue(said.contains("lungfish-cli extract sequence"), "names the bundle's own route: \(said)")
    }

    func testAPlainFolderSaysItIsAFolder() throws {
        let folder = scratch.appendingPathComponent("contigs", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let said = words(["--contigs", folder.path, "--contig", "contig_1"])
        XCTAssertTrue(said.contains("--contigs takes a FASTA file, and contigs is a folder"), said)
    }

    /// A FASTA file goes on to the command, as before.
    func testAFASTAFileIsAccepted() throws {
        let fasta = scratch.appendingPathComponent("contigs.fa")
        try ">contig_1\nACGT\n".write(to: fasta, atomically: true, encoding: .utf8)
        XCTAssertEqual(words(["--contigs", fasta.path, "--contig", "contig_1"]), "")
    }
}
