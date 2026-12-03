// AssemblyContigCatalogOpenWritesNothingTests.swift - Opening an assembly result leaves its folder as it was
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X10-5 (ASSEMBLY-FAI-WRITE). The catalog built the index of the contigs file in memory and then wrote
// a `.fai` beside the file when none was there, so viewing a result changed the project folder. The reader takes the index it is
// given, so nothing needs the file on disk.

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

final class AssemblyContigCatalogOpenWritesNothingTests: XCTestCase {
    private let contigs = ">a len=8\nACGTACGT\n>b len=8\nTTTTCCCC\n"

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("catalog-open-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func makeResult(contigs contigsURL: URL) throws -> AssemblyResult {
        let folder = contigsURL.deletingLastPathComponent()
        return AssemblyResult(
            tool: .spades,
            readType: .illuminaShortReads,
            contigsPath: contigsURL,
            graphPath: folder.appendingPathComponent("assembly_graph.gfa"),
            logPath: folder.appendingPathComponent("spades.log"),
            assemblerVersion: "4.0.0",
            commandLine: "spades.py -o \(folder.path)",
            outputDirectory: folder,
            statistics: try AssemblyStatisticsCalculator.compute(from: contigsURL),
            wallTimeSeconds: 1,
            scaffoldsPath: folder.appendingPathComponent("scaffolds.fasta"),
            paramsPath: folder.appendingPathComponent("params.txt")
        )
    }

    /// Each entry of the folder with its size and modification time, so a new file, a removed file or a rewrite all show.
    private func listing(of folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .map { url in
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attributes[.size] as? NSNumber)?.intValue ?? -1
                let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                return "\(url.lastPathComponent) \(size) \(modified)"
            }
            .sorted()
    }

    func testOpeningAResultThatHasNoIndexLeavesTheFolderAsItWas() async throws {
        let contigsURL = try makeFolder().appendingPathComponent("contigs.fasta")
        try contigs.write(to: contigsURL, atomically: true, encoding: .utf8)
        let result = try makeResult(contigs: contigsURL)
        let indexURL = contigsURL.appendingPathExtension("fai")
        XCTAssertFalse(FileManager.default.fileExists(atPath: indexURL.path), "the fixture starts with no index")
        let folderBefore = try listing(of: result.outputDirectory)

        let catalog = try await AssemblyContigCatalog(result: result)

        let b = try await catalog.sequenceFASTA(for: "b", lineWidth: 0)
        XCTAssertEqual(b, ">b len=8\nTTTTCCCC\n", "the contigs read without an index on disk")
        let records = try await catalog.records()
        XCTAssertEqual(records.map(\.name).sorted(), ["a", "b"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: indexURL.path), "opening the result wrote an index into the folder")
        XCTAssertEqual(try listing(of: result.outputDirectory), folderBefore, "opening the result changed the folder")
    }
}
