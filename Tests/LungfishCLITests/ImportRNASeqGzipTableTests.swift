// ImportRNASeqGzipTableTests.swift - `import rnaseq` on a gzip count table (RNASEQ-IMPORT-GZIP-QUOTED-TABLES)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Compression
import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ImportRNASeqGzipTableTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "import-rnaseq-gzip") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private func project(_ name: String) throws -> URL {
        let url = root.appendingPathComponent("\(name).lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func run(_ arguments: [String]) async throws {
        let command = try ImportCommand.RNASeqSubcommand.parse(arguments + ["--quiet"])
        try await command.run()
    }

    private func results(in project: URL) -> [String] {
        let folder = project.appendingPathComponent("Analyses", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            .filter { $0.contains(".lungfishrnaseq") }
    }

    /// One gzip member (RFC 1952) around the raw DEFLATE of `bytes` that the Compression framework writes.
    private static func gzipMember(_ bytes: [UInt8]) -> Data {
        var data = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff])
        var deflated = [UInt8](repeating: 0, count: bytes.count + 1_024)
        let count = compression_encode_buffer(&deflated, deflated.count, bytes, bytes.count, nil, COMPRESSION_ZLIB)
        data.append(contentsOf: deflated.prefix(count))
        var crc: UInt32 = 0xffff_ffff
        let table: [UInt32] = (0..<256).map { index in
            (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xedb8_8320 ^ (value >> 1) : value >> 1 }
        }
        for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8) }
        for word in [crc ^ 0xffff_ffff, UInt32(truncatingIfNeeded: bytes.count)] {
            withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    private func gzipOfTheC9Table() throws -> Data {
        Self.gzipMember(Array(try Data(contentsOf: RNASeqFixtures.umiCounts)))
    }

    /// The gzip of the C9 table imports the counts of the plain table, and `source/tables/` keeps the .gz as given.
    func testTheGzipOfATableImportsTheCountsOfThePlainTableAndKeepsTheGzipAsGiven() async throws {
        let plain = try project("Plain")
        let zipped = try project("Zipped")
        let gz = root.appendingPathComponent("counts.tsv.gz")
        let gzipped = try gzipOfTheC9Table()
        try gzipped.write(to: gz)
        try await run([RNASeqFixtures.umiCounts.path, "--project", plain.path, "--name", "c9", "--unit", "umis"])
        try await run([gz.path, "--project", zipped.path, "--name", "c9", "--unit", "umis"])
        let plainResult = plain.appendingPathComponent("Analyses/\(try XCTUnwrap(results(in: plain).first))", isDirectory: true)
        let zippedResult = zipped.appendingPathComponent("Analyses/\(try XCTUnwrap(results(in: zipped).first))", isDirectory: true)
        XCTAssertEqual(
            try Data(contentsOf: zippedResult.appendingPathComponent("counts/genes.counts.tsv")),
            try Data(contentsOf: plainResult.appendingPathComponent("counts/genes.counts.tsv")),
            "the counts are those of the plain file")
        XCTAssertEqual(try Data(contentsOf: zippedResult.appendingPathComponent("source/tables/counts.tsv.gz")), gzipped, "the .gz is kept as given")
        let loaded = try RNASeqResultBundle.load(from: zippedResult)
        XCTAssertEqual(loaded.counts.first?.table.sampleIDs.count, 33)
        XCTAssertEqual(loaded.counts.first?.table.rows.count, 203)
    }

    /// Gzip is told by its first two bytes, and not by the file's name.
    func testAGzipFileWithAPlainNameIsInflatedToo() throws {
        let disguised = root.appendingPathComponent("counts-plain-name.tsv")
        try gzipOfTheC9Table().write(to: disguised)
        let table = try RNASeqCountTableReader.read(disguised)
        XCTAssertEqual(table, try RNASeqCountTableReader.read(RNASeqFixtures.umiCounts))
    }

    /// A cut gzip is refused in words that name the file, and the import publishes nothing.
    func testACutGzipTableIsRefusedInWordsThatNameTheFile() async throws {
        let cut = root.appendingPathComponent("counts.tsv.gz")
        try Data(try gzipOfTheC9Table().dropLast(20)).write(to: cut)
        XCTAssertThrowsError(try RNASeqCountTableReader.read(cut)) { error in
            guard case .invalidFile(let path, let reason)? = error as? RNASeqImportError else { return XCTFail("\(error)") }
            XCTAssertEqual(path, "counts.tsv.gz")
            XCTAssertTrue(reason.hasPrefix("gzip could not inflate it"), reason)
        }
        let project = try project("Cut")
        do {
            try await run([cut.path, "--project", project.path, "--name", "c9", "--unit", "umis"])
            XCTFail("a cut gzip imports nothing")
        } catch {
            XCTAssertEqual((error as? ExitCode)?.rawValue, CLIExitCode.inputError.exitCode.rawValue)
        }
        XCTAssertEqual(results(in: project), [], "no result and no stage")
    }

    /// A bad cell of the person's table exits with the input error status, 3, as every other refusal of the person's
    /// files does, and publishes nothing. At the base a bad cell was an `RNASeqResultError`, which exited 5 (W11-1 review SF1).
    func testABadCellExitsWithTheInputErrorStatusAndPublishesNothing() async throws {
        let bad = root.appendingPathComponent("bad.tsv")
        try Data("gene_id\tB1\nG1\tx\n".utf8).write(to: bad)
        let project = try project("Bad")
        do {
            try await run([bad.path, "--project", project.path, "--name", "bad", "--unit", "reads"])
            XCTFail("a bad cell imports nothing")
        } catch {
            XCTAssertEqual((error as? ExitCode)?.rawValue, CLIExitCode.inputError.exitCode.rawValue)
        }
        XCTAssertEqual(results(in: project), [], "no result and no stage")
    }
}
