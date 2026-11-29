// ImportFastaRepeatedNameTests.swift - import fasta refuses two sequences that share a name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

/// Lane N3. The builder names each sequence by the first word of its FASTA header, and the annotation
/// attach keys a dictionary by that name (`AnnotationDatabase+Building.swift`,
/// `Dictionary(uniqueKeysWithValues:)`), so two headers with one first word and one annotation trapped
/// the process. The tests run the words the app's FASTA import hands `lungfish-cli` (`importFASTAArguments`).
final class ImportFastaRepeatedNameTests: XCTestCase {
    private var root: URL!
    private var project: URL!

    override func setUp() async throws {
        if let missing = await NativeBundleBuilder().checkRequiredTools() {
            try ToolAvailability.skipOrFail("Native reference bundle tools are unavailable: \(missing.description)")
        }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImportFastaRepeatedNameTests-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testTwoHeadersWithOneFirstWordAndAnAnnotationAreRefusedAndNoBundleIsLeft() async throws {
        let fasta = try write(">seq1 a\nACGTACGTAC\n>seq1 b\nTTGGCCAATT\n", to: "repeated.fa")
        let gff = try write(Self.oneGeneGFF3, to: "genes.gff3")

        let words = try await refusalWords(importing: fasta, annotations: gff)

        XCTAssertTrue(words.contains("\"seq1\""), words)
        XCTAssertTrue(words.contains("first word of its header"), words)
        XCTAssertTrue(words.contains("Make each sequence name unique"), words)
        XCTAssertEqual(try bundleFolderEntries(), [], "the refusal leaves no bundle and no staging folder")
    }

    /// With no annotation the import used to finish with the name listed twice while samtools indexed one.
    func testTwoHeadersWithOneFirstWordAndNoAnnotationAreRefused() async throws {
        let fasta = try write(">seq1 a\nACGTACGTAC\n>seq2 b\nGGGGCCCCAA\n>seq1 c\nTTGGCCAATT\n", to: "repeated.fa")

        let words = try await refusalWords(importing: fasta, annotations: nil)

        XCTAssertTrue(words.contains("\"seq1\""), words)
        XCTAssertEqual(try bundleFolderEntries(), [], "the refusal leaves no bundle and no staging folder")
    }

    func testUniqueFirstWordsWithAnAnnotationImportAsBefore() async throws {
        let fasta = try write(">seq1 a\nACGTACGTAC\n>seq2 a\nTTGGCCAATT\n", to: "unique.fa")
        let gff = try write(Self.oneGeneGFF3, to: "genes.gff3")

        try await runImport(fasta, annotations: gff)

        let manifest = try BundleManifest.load(from: bundleFolder().appendingPathComponent("unique.lungfishref"))
        XCTAssertEqual(manifest.genome?.chromosomes.map(\.name), ["seq1", "seq2"])
        XCTAssertEqual(manifest.genome?.chromosomes.map(\.fastaDescription), ["a", "a"])
        XCTAssertEqual(manifest.annotations.count, 1)
        XCTAssertEqual(manifest.annotations.first?.featureCount, 1)
    }

    /// SAD Refusals. A real file users feed the importer, the 92 ERCC spike-in sequences, still imports.
    func testTheRealERCCSpikeInFASTAImportsWithEveryRecord() async throws {
        let ercc = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/rnaseq/salmon-probe-c1/ERCC92.fa")

        try await runImport(ercc, annotations: nil)

        let manifest = try BundleManifest.load(from: bundleFolder().appendingPathComponent("ERCC92.lungfishref"))
        let names = try XCTUnwrap(manifest.genome?.chromosomes.map(\.name))
        XCTAssertEqual(names.count, 92)
        XCTAssertEqual(Set(names).count, 92)
    }

    // MARK: - Helpers

    private static let oneGeneGFF3 = "##gff-version 3\nseq1\ttest\tgene\t1\t5\t.\t+\t.\tID=gene1;Name=gene1\n"

    private func write(_ text: String, to name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The words the app's Import Center and sidebar import pass to `lungfish-cli`, after `import fasta`.
    private func arguments(_ source: URL, annotations: URL?) -> [String] {
        let words = ReferenceBundleImportService.importFASTAArguments(
            sourceURL: source, projectURL: project, preferredBundleName: nil, annotationsURL: annotations
        )
        XCTAssertEqual(Array(words.prefix(2)), ["import", "fasta"])
        return Array(words.dropFirst(2)) + ["--quiet"]
    }

    private func runImport(_ source: URL, annotations: URL?) async throws {
        try await ImportCommand.FASTASubcommand.parse(arguments(source, annotations: annotations)).run()
    }

    private func refusalWords(importing source: URL, annotations: URL?) async throws -> String {
        do {
            try await runImport(source, annotations: annotations)
        } catch {
            return CLIFailureWords.describe(error)
        }
        XCTFail("The import of \(source.lastPathComponent) finished, and a refusal was expected")
        return ""
    }

    private func bundleFolder() -> URL {
        project.appendingPathComponent(ReferenceSequenceFolder.folderName, isDirectory: true)
    }

    private func bundleFolderEntries() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: bundleFolder().path).sorted()
    }
}
