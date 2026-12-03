// TaxTriageRunPartialBundleNoteTests.swift - `taxtriage run` says when --input names one file of a multi-file bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X10-6, row TAXTRIAGE-CLI-CHUNK-PARTIAL. The help of --input says a file inside a bundle is read as named,
// so one file of a multi-file bundle (an ONT import's chunk, a merge's member) runs TaxTriage on that file only and the
// result covers part of the sample. The `fastq` commands read such a file as its whole bundle with a stderr Note, so a
// person who gave a chunk got no word that the run was partial. The command now writes a Note on standard error that names
// the bundle and its file count, and still runs the file as named. Each case runs the command in this process on the
// stand-in engine and reads standard error from a file, as `TaxTriageRunTextOutputTests` does. No Nextflow runs.

import Darwin
import Foundation
import XCTest
@testable import LungfishCLI
import LungfishTestSupport
@testable import LungfishWorkflow

final class TaxTriageRunPartialBundleNoteTests: XCTestCase {
    /// What `taxtriage run --input <the file `input` names>` wrote to standard error.
    private func standardError(giving input: (BundleShapeFixtures) -> URL) async throws -> String {
        let folder = try TestTempDirectory.make(prefix: "taxtriage-partial-bundle")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let engine = try TaxTriageStandInEngine(
            root: folder.appendingPathComponent("engine", isDirectory: true),
            behaviour: .completes
        )
        addTeardownBlock { await engine.stopLeftoverProcesses() }
        let fixtures = try BundleShapeFixtures(in: folder.appendingPathComponent("Imports", isDirectory: true))
        let database = folder.appendingPathComponent("kraken2-db", isDirectory: true)
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
        let command = try TaxTriageCommand.RunSubcommand.parse([
            "run",
            "--input", input(fixtures).path,
            "--sample", "S1",
            "--output", folder.appendingPathComponent("output", isDirectory: true).path,
            "--db", database.path,
            "--nf-profile", TaxTriageStandInEngine.profile,
            "--max-cpus", "2",
            "--no-color",
        ])
        let captured = folder.appendingPathComponent("stderr.txt")
        try await Self.capture(STDERR_FILENO, to: captured) {
            try await TaxTriageCommand.RunSubcommand.$makePipeline.withValue({ engine.makePipeline() }) {
                try await command.run()
            }
        }
        return try String(contentsOf: captured, encoding: .utf8)
    }

    /// One chunk of a two-file bundle runs alone, so the Note names the file, the bundle and its two files, and says what
    /// the run reads and how to read all of it.
    func testOneFileOfAMultiFileBundleGetsANoteNamingTheBundleAndItsFileCount() async throws {
        let text = try await standardError { $0.multiFileChunks[0] }

        let note = "Note: run_0.fastq is one file of the multi-file bundle multi.lungfishfastq, which holds 2 files. "
            + "TaxTriage reads that file only, so the result covers part of the sample. Give the bundle itself to read all of it.\n"
        XCTAssertTrue(text.contains(note), "the standard error held no Note for a file of a two-file bundle: \(text)")
    }

    /// A file of a bundle that lists no chunks is the whole sample, so a Note would say something false.
    func testAFileOfASingleFileBundleGetsNoNote() async throws {
        let text = try await standardError { $0.single.appendingPathComponent("single.fastq") }

        XCTAssertFalse(text.contains("multi-file bundle"), "a file that is a whole sample got a Note: \(text)")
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
