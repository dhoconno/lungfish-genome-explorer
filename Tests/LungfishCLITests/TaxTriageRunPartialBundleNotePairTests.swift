// TaxTriageRunPartialBundleNotePairTests.swift - `taxtriage run` gives the partial-sample Note for --input2 and samplesheet rows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3C-14, row TAXTRIAGE-INPUT2-CHUNK-NO-NOTE. Lane X10-6 made `taxtriage run` print a Note on standard error
// when an --input names one file of a multi-file bundle, but only when no --input2 was given, and never for the files of a
// samplesheet row. So a pair of chunk files, or a row that names them, ran on part of a sample with no word. Each file of a
// pair or a row now gets the same Note, once. A pair that names every file of its bundle is planned as that bundle, so it
// gets none. Each case runs the command in this process on the stand-in engine and reads standard error from a file, as
// `TaxTriageRunPartialBundleNoteTests` does. No Nextflow runs.

import Darwin
import Foundation
import XCTest
@testable import LungfishCLI
@testable import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class TaxTriageRunPartialBundleNotePairTests: XCTestCase {
    /// The Note `TaxTriageCommand.RunSubcommand.partialBundleNote(forInput:)` writes for `file` of a bundle of `count` files.
    private static func note(file: String, bundle: String, count: Int) -> String {
        "Note: \(file) is one file of the multi-file bundle \(bundle), which holds \(count) files. "
            + "TaxTriage reads that file only, so the result covers part of the sample. Give the bundle itself to read all of it.\n"
    }

    /// How many times `needle` is in `text`.
    private static func count(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    /// A bundle named `name` in `folder` whose chunk files, listed in `source-files.json` as an ONT import lists them, hold
    /// the reads given. It returns each chunk file in the order given.
    private static func multiFileBundle(_ name: String, in folder: URL, chunks: [(String, [String])]) throws -> [URL] {
        let bundle = folder.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        let chunkFolder = bundle.appendingPathComponent("chunks", isDirectory: true)
        try FileManager.default.createDirectory(at: chunkFolder, withIntermediateDirectories: true)
        var files: [URL] = []
        for (file, reads) in chunks {
            let url = chunkFolder.appendingPathComponent(file)
            try BundleShapeFixtures.fastq(reads).write(to: url, atomically: true, encoding: .utf8)
            files.append(url)
        }
        try FASTQSourceFileManifest(files: chunks.map { file, _ in
            .init(filename: "chunks/\(file)", originalPath: "/orig/\(file)", sizeBytes: 1, isSymlink: false)
        }).save(to: bundle)
        return files
    }

    /// A three-file bundle whose first chunk is a pair, run_0_R1 and run_0_R2, and whose second chunk is run_1.
    private static func threeFileBundle(in folder: URL) throws -> [URL] {
        try multiFileBundle("three", in: folder, chunks: [
            ("run_0_R1.fastq", ["p1/1", "p2/1"]),
            ("run_0_R2.fastq", ["p1/2", "p2/2"]),
            ("run_1.fastq", ["q1", "q2"]),
        ])
    }

    /// What `taxtriage run` with `arguments`, and an output folder and a database of its own, wrote to standard error. The
    /// Note is written before the run is planned, so how the run ends is not read here.
    private func standardError(_ arguments: (URL) throws -> [String]) async throws -> String {
        let folder = try TestTempDirectory.make(prefix: "taxtriage-partial-pair")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let engine = try TaxTriageStandInEngine(
            root: folder.appendingPathComponent("engine", isDirectory: true),
            behaviour: .completes
        )
        addTeardownBlock { await engine.stopLeftoverProcesses() }
        let database = folder.appendingPathComponent("kraken2-db", isDirectory: true)
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
        let command = try TaxTriageCommand.RunSubcommand.parse(["run"] + arguments(folder) + [
            "--output", folder.appendingPathComponent("output", isDirectory: true).path,
            "--db", database.path,
            "--nf-profile", TaxTriageStandInEngine.profile,
            "--max-cpus", "2",
            "--no-color",
        ])
        let captured = folder.appendingPathComponent("stderr.txt")
        try await Self.capture(STDERR_FILENO, to: captured) {
            try? await TaxTriageCommand.RunSubcommand.$makePipeline.withValue({ engine.makePipeline() }) {
                try await command.run()
            }
        }
        return try String(contentsOf: captured, encoding: .utf8)
    }

    /// --input and --input2 that name the R1 and R2 files of one chunk of a three-file bundle run on part of the sample, so
    /// each file gets the Note once.
    func testAnInput2PairOfChunkFilesGetsTheNoteForEachFileOnce() async throws {
        let text = try await standardError { folder in
            let files = try Self.threeFileBundle(in: folder.appendingPathComponent("Imports", isDirectory: true))
            return ["--input", files[0].path, "--input2", files[1].path, "--sample", "S1"]
        }

        for file in ["run_0_R1.fastq", "run_0_R2.fastq"] {
            let note = Self.note(file: file, bundle: "three.lungfishfastq", count: 3)
            XCTAssertEqual(Self.count(of: note, in: text), 1, "standard error did not hold one Note for \(file): \(text)")
        }
    }

    /// A samplesheet row that names the R1 and R2 files of one chunk of a three-file bundle reads them as named, so each
    /// file gets the Note once.
    func testASamplesheetRowOfChunkFilesGetsTheNoteForEachFileOnce() async throws {
        let text = try await standardError { folder in
            let files = try Self.threeFileBundle(in: folder.appendingPathComponent("Imports", isDirectory: true))
            let sheet = folder.appendingPathComponent("samples.csv")
            try "sample,fastq_1,fastq_2,platform\nS1,\(files[0].path),\(files[1].path),ILLUMINA\n"
                .write(to: sheet, atomically: true, encoding: .utf8)
            return ["--samplesheet", sheet.path]
        }

        for file in ["run_0_R1.fastq", "run_0_R2.fastq"] {
            let note = Self.note(file: file, bundle: "three.lungfishfastq", count: 3)
            XCTAssertEqual(Self.count(of: note, in: text), 1, "standard error did not hold one Note for \(file): \(text)")
        }
    }

    /// --input and --input2 that name every file of one bundle are planned as that bundle, so the run reads all of the
    /// sample and a Note would say something false.
    func testAnInput2PairThatNamesEveryFileOfItsBundleGetsNoNote() async throws {
        let text = try await standardError { folder in
            let files = try Self.multiFileBundle("pair", in: folder.appendingPathComponent("Imports", isDirectory: true), chunks: [
                ("run_0_R1.fastq", ["p1/1", "p2/1"]),
                ("run_0_R2.fastq", ["p1/2", "p2/2"]),
            ])
            return ["--input", files[0].path, "--input2", files[1].path, "--sample", "S1"]
        }

        XCTAssertFalse(text.contains("multi-file bundle"), "a pair that is its whole bundle got a Note: \(text)")
    }

    /// A samplesheet row whose fastq_1 and fastq_2 are every file of one bundle is planned as that bundle, so the run
    /// reads all of the sample and a Note would say something false.
    func testASamplesheetRowThatNamesEveryFileOfItsBundleGetsNoNote() async throws {
        let text = try await standardError { folder in
            let files = try Self.multiFileBundle("pair", in: folder.appendingPathComponent("Imports", isDirectory: true), chunks: [
                ("run_0_R1.fastq", ["p1/1", "p2/1"]),
                ("run_0_R2.fastq", ["p1/2", "p2/2"]),
            ])
            let sheet = folder.appendingPathComponent("samples.csv")
            try "sample,fastq_1,fastq_2,platform\nS1,\(files[0].path),\(files[1].path),ILLUMINA\n"
                .write(to: sheet, atomically: true, encoding: .utf8)
            return ["--samplesheet", sheet.path]
        }

        XCTAssertFalse(text.contains("multi-file bundle"), "a samplesheet row that is its whole bundle got a Note: \(text)")
    }

    /// Runs `operation` with standard error pointed at `file`, and puts it back afterwards.
    private static func capture(_ descriptor: Int32, to file: URL, _ operation: () async throws -> Void) async throws {
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        fflush(nil)
        let saved = dup(descriptor)
        dup2(handle.fileDescriptor, descriptor)
        var thrown: Error?
        do {
            try await operation()
        } catch {
            thrown = error
        }
        fflush(nil)
        dup2(saved, descriptor)
        close(saved)
        try? handle.close()
        if let thrown { throw thrown }
    }
}
