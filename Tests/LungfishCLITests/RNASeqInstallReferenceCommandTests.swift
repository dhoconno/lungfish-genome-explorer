// RNASeqInstallReferenceCommandTests.swift - `lungfish-cli rnaseq install-reference` events and refusals (2026-11-26)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import CryptoKit
import LungfishCore
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqInstallReferenceCommandTests: XCTestCase {
    final class Lines: @unchecked Sendable {
        var all: [String] = []
    }

    private var savedRoot: String?

    override func setUp() {
        savedRoot = ProcessInfo.processInfo.environment["LUNGFISH_STORAGE_ROOT"]
    }

    /// `--storage-root` sets `LUNGFISH_STORAGE_ROOT` in the process, as `rnaseq index` does.
    override func tearDown() {
        if let savedRoot { setenv("LUNGFISH_STORAGE_ROOT", savedRoot, 1) } else { unsetenv("LUNGFISH_STORAGE_ROOT") }
    }

    func events(_ lines: Lines) throws -> [[String: Any]] {
        try lines.all.map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]) }
    }

    func testASetOutsideTheCatalogFailsInWordsAndExitsAsAnInputError() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("install-ref-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let command = try RNASeqCommand.InstallReferenceSubcommand.parse(["--default", "rhesus/ensembl-100", "--storage-root", root.path])
        let lines = Lines()
        do {
            try await command.execute(eventsOn: true, quiet: true, emit: { lines.all.append($0) })
            XCTFail("an id outside the catalog was installed")
        } catch let exit as ExitCode {
            XCTAssertEqual(exit, CLIExitCode.inputError.exitCode)
        }
        let seen = try events(lines)
        XCTAssertEqual(seen.map { $0["event"] as? String }, ["failed"])
        XCTAssertEqual(seen.first?["error"] as? String,
                       "rhesus/ensembl-100 is not a reference set Lungfish installs. The sets are human/gencode-50, mouse/gencode-M39, "
                       + "rhesus/ensembl-116, cynomolgus/refseq-GCF_037993035.2.")
    }

    func testBuildIndexIsOffUnlessGiven() throws {
        XCTAssertFalse(try RNASeqCommand.InstallReferenceSubcommand.parse(["--default", "human/gencode-50"]).buildIndex)
        XCTAssertTrue(try RNASeqCommand.InstallReferenceSubcommand.parse(["--default", "human/gencode-50", "--build-index"]).buildIndex)
    }

    func testThreadsIsRefusedInWords() {
        XCTAssertThrowsError(try RNASeqCommand.InstallReferenceSubcommand.parse(["--default", "human/gencode-50", "--threads", "4"]))
    }

    func testARefusedPreflightEndsInOneFailedEventAfterStart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("install-ref-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let command = try RNASeqCommand.InstallReferenceSubcommand.parse(["--default", "mouse/gencode-M39", "--storage-root", root.path])
        let install = ReferenceSetInstall(storageRoot: root, preflight: { _ in throw ReferenceSetInstallError.toolsMissing })
        let lines = Lines()
        do {
            try await command.execute(eventsOn: true, quiet: true, emit: { lines.all.append($0) }, install: install)
            XCTFail("a refused preflight installed a set")
        } catch let exit as ExitCode {
            // A Mac without the RNA-Seq Analysis pack exits 126, as a missing tool does in `rnaseq index` and `rnaseq quant`.
            // It exited 1.
            XCTAssertEqual(exit, CLIExitCode.dependency.exitCode)
        }
        let seen = try events(lines)
        XCTAssertEqual(seen.map { $0["event"] as? String }, ["start", "failed"])
        XCTAssertEqual(seen.last?["error"] as? String, ReferenceSetInstallError.toolsMissing.localizedDescription)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("rnaseq-reference-downloads").path))
    }

    /// A failed download is a failed install, so the command exits 64, the contract's failure exit
    /// (RNASEQ-FAILURE-EXIT-TWO-FAMILIES). It exited 1.
    func testAFailedInstallEndsAsAFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("install-ref-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let command = try RNASeqCommand.InstallReferenceSubcommand.parse(["--default", "mouse/gencode-M39", "--storage-root", root.path])
        let install = ReferenceSetInstall(storageRoot: root, preflight: { _ in
            throw ReferenceSetInstallError.download(file: "genome.fa.gz", reason: "The network is offline.")
        })
        do {
            try await command.execute(eventsOn: true, quiet: true, emit: { _ in }, install: install)
            XCTFail("a failed download installed a set")
        } catch let exit as ExitCode {
            XCTAssertEqual(exit, CLIExitCode.workflowError.exitCode)
        }
    }

    // MARK: - The install of a catalog-shaped set (RNASEQ-INSTALL-REFERENCE-REPLAY)

    /// A stand-in for gffread that writes the one transcript of the fixture GTF at its merged exon length.
    private struct StandInDeriver: ReferenceSetTranscriptDeriving {
        func toolVersion() async throws -> String { "0.12.9" }
        func writeTranscripts(genome: URL, annotation: URL, to output: URL) async throws {
            try Data(">T1\nACGTACGTACGTACGTACGT\n".utf8).write(to: output)
        }
    }

    /// A loader that answers each address of the row from memory and keeps the addresses it was asked for, so no test
    /// touches the network.
    private final class AddressBookLoader: DemoProjectArchiveLoading, @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [String] = []
        let files: [String: Data]

        init(files: [String: Data]) { self.files = files }

        var requested: [String] { lock.withLock { asked } }

        func download(from url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
            lock.withLock { asked.append(url.absoluteString) }
            guard let data = files[url.absoluteString] else { throw URLError(.fileDoesNotExist) }
            try data.write(to: destination)
            progress(Int64(data.count), Int64(data.count))
        }
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// `rnaseq install-reference` runs `ReferenceSetInstall`, so a row shaped as the catalog's (https addresses, a
    /// pinned sha256 each) goes through the same code with a stub loader. The bundle holds the bytes the row pins, and
    /// the manifest names each download's address, the genome's under `assembly` and the GTF's under `annotation`.
    func testAnInstallOfACatalogShapedSetKeepsTheBytesAndRecordsTheAddressOfEachDownload() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("install-ref-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("root", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let genome = Data((">chr1 test chromosome\n" + String(repeating: "ACGTACGTAC", count: 6) + "\n").utf8)
        let gtf = Data("""
            chr1\tt\tgene\t1\t30\t.\t+\t.\tgene_id "G1"; gene_name "Alpha"; gene_biotype "protein_coding";
            chr1\tt\ttranscript\t1\t30\t.\t+\t.\tgene_id "G1"; transcript_id "T1";
            chr1\tt\texon\t1\t10\t.\t+\t.\tgene_id "G1"; transcript_id "T1";
            chr1\tt\texon\t21\t30\t.\t+\t.\tgene_id "G1"; transcript_id "T1";

            """.utf8)
        let genomeURL = "https://example.test/catalog/Testus_examplus.T1.genome.fa"
        let gtfURL = "https://example.test/catalog/Testus_examplus.T1.7.annotation.gtf"
        let row = ReferenceSetDefault.row(
            "test/one", "test", "Testus examplus", "T1", nil, "TestDB", "7",
            genomeURL, sha256Hex(genome), gtfURL, sha256Hex(gtf))
        let loader = AddressBookLoader(files: [genomeURL: genome, gtfURL: gtf])
        let install = ReferenceSetInstall(
            storageRoot: root, loader: loader,
            owner: ReferenceSetOwner(storageRoot: root, deriver: StandInDeriver(), provenanceWriter: ProvenanceWriter(signingProvider: nil)),
            indexer: { setID, _ in root.appendingPathComponent("index-of-\(setID)") },
            preflight: { _ in })

        let outcome = try await install.install(row: row, buildIndex: true)

        XCTAssertEqual(loader.requested, [genomeURL, gtfURL], "each file comes from the address its row names, the genome first")
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: outcome.setURL.appendingPathComponent(ReferenceSetManifest.filename))) as? [String: Any])
        XCTAssertEqual(manifest["id"] as? String, outcome.setID)
        let genomeEntry = try XCTUnwrap(manifest["genome"] as? [String: Any])
        XCTAssertEqual(genomeEntry["path"] as? String, "genome/Testus_examplus.T1.genome.fa")
        XCTAssertEqual(genomeEntry["sha256"] as? String, sha256Hex(genome))
        XCTAssertEqual(
            sha256Hex(try Data(contentsOf: outcome.setURL.appendingPathComponent("genome/Testus_examplus.T1.genome.fa"))),
            sha256Hex(genome), "the bundle holds the genome the manifest names")
        let assembly = try XCTUnwrap(manifest["assembly"] as? [String: Any])
        XCTAssertEqual(assembly["name"] as? String, "T1")
        XCTAssertEqual(assembly["sourceURL"] as? String, genomeURL, "the genome's address is recorded")
        let annotation = try XCTUnwrap(manifest["annotation"] as? [String: Any])
        XCTAssertEqual(annotation["source"] as? String, "TestDB")
        XCTAssertEqual(annotation["release"] as? String, "7")
        XCTAssertEqual(annotation["path"] as? String, "annotation/Testus_examplus.T1.7.annotation.gtf")
        XCTAssertEqual(annotation["sha256"] as? String, sha256Hex(gtf))
        XCTAssertEqual(
            sha256Hex(try Data(contentsOf: outcome.setURL.appendingPathComponent("annotation/Testus_examplus.T1.7.annotation.gtf"))),
            sha256Hex(gtf), "the bundle holds the GTF the manifest names")
        XCTAssertEqual(annotation["sourceURL"] as? String, gtfURL, "the GTF's address is recorded, as the genome's is")
    }
}
