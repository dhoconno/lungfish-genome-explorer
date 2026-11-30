// RNASeqImportSheetRefusalWordsTests.swift - The import sheet names its own fields where the command names a flag
// (BACKLOG RNASEQ-IMPORT-REFUSAL-NAMES-FLAGS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `lungfish-cli import rnaseq` refuses in words that name flags, such as --genome, and the sheet has no flag. It has a field
// of another name (Genomes). The sheet shows each refusal with the field named, and the Operations row and the command keep
// the flag for a person who runs the command. Each refusal below is the command's own text. Where the command's code can be
// called, the text comes from it. `ImportRNASeqSubcommand.refusal` is private, so its four sentences are copied from the
// lines named.

import XCTest
@testable import LungfishApp
@testable import LungfishCLI
import LungfishWorkflow

final class RNASeqImportSheetRefusalWordsTests: XCTestCase {
    /// One refusal that names a flag, and the field of the sheet its words should name in the flag's place.
    private struct Refusal {
        let source: String
        let words: String
        let field: String
    }

    private static let flag = #"--[a-z]"#

    private func singleCellFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rnaseq-refusal-words-\(UUID().uuidString)", isDirectory: true)
        let outs = root.appendingPathComponent("S1/outs", isDirectory: true)
        try FileManager.default.createDirectory(
            at: outs.appendingPathComponent("filtered_feature_bc_matrix", isDirectory: true), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return outs
    }

    private func refusals() throws -> [Refusal] {
        let cell = try singleCellFolder()
        let table = URL(fileURLWithPath: "/data/counts.tsv")
        let command = ImportCommand.RNASeqSubcommand.self
        let genomeOfBulk = try XCTUnwrap(command.singleCellRefusal(inputs: [table], hasTx2Gene: false, unit: nil, genomes: ["hg19"]))
        let table2gene = try XCTUnwrap(command.singleCellRefusal(inputs: [cell], hasTx2Gene: true, unit: nil, genomes: []))
        let unitOfCells = try XCTUnwrap(command.singleCellRefusal(inputs: [cell], hasTx2Gene: false, unit: "reads", genomes: []))
        let setOfBulk = try XCTUnwrap(command.notHostRefusal(isSingleCell: false, hasSet: true, bams: ["S1=/b.bam"]))
        let bamWithoutSet = try XCTUnwrap(command.notHostRefusal(isSingleCell: true, hasSet: false, bams: ["S1=/b.bam"]))
        let badBAM = try XCTUnwrap(command.notHostRefusal(isSingleCell: true, hasSet: true, bams: ["S1"]))
        return [
            Refusal(source: "ImportRNASeqSubcommand.swift:167", words: "--name cannot be empty", field: "name"),
            Refusal(
                source: "ImportRNASeqSubcommand.swift:175",
                words: "A count table states no unit. Pass --unit reads, pairs, umis or estimated.", field: "unit"),
            Refusal(
                source: "ImportRNASeqSubcommand.swift:176",
                words: "--tx2gene sums the transcripts of salmon folders and takes no count table.", field: "transcript-to-gene table"),
            Refusal(
                source: "ImportRNASeqSubcommand.swift:179",
                words: "salmon states its own unit, so --unit takes only a count table.", field: "unit"),
            Refusal(source: "+SingleCell.swift:22", words: genomeOfBulk, field: "Genomes"),
            Refusal(source: "+SingleCell.swift:25", words: table2gene, field: "transcript-to-gene table"),
            Refusal(source: "+SingleCell.swift:26", words: unitOfCells, field: "unit"),
            Refusal(source: "+SingleCell.swift:36", words: setOfBulk, field: "reference set"),
            Refusal(source: "+SingleCell.swift:38", words: bamWithoutSet, field: "reference set"),
            Refusal(source: "+SingleCell.swift:40", words: badBAM, field: "BAM"),
            Refusal(
                source: "RNASeqCountTableReader.swift sampleIDsDiffer",
                words: RNASeqImportError.sampleIDsDiffer(onlyInFiles: ["S1"], onlyInSheet: ["P1"]).errorDescription ?? "",
                field: "Sample sheet"),
            Refusal(
                source: "RNASeqCountTableReader.swift fractionalCount",
                words: RNASeqImportError.fractionalCount(file: "counts.tsv", line: 2, value: 12.5, sample: "S1", unit: .reads)
                    .errorDescription ?? "",
                field: "unit"),
            Refusal(
                source: "SingleCellFolderReader.swift:87",
                words: SingleCellImportError.featureOfNoGenome(feature: "mm10_Gapdh", sample: "S1", genomes: ["hg19"])
                    .errorDescription ?? "",
                field: "Genomes"),
            Refusal(
                source: "SingleCellNotHost+Errors.swift:41",
                words: SingleCellNotHostError.noBAMForSample("S1").errorDescription ?? "", field: "BAM of S1"),
            Refusal(
                source: "SingleCellNotHost+Errors.swift:43",
                words: SingleCellNotHostError.bamOfNoSample("S9", samples: ["S1", "S2"]).errorDescription ?? "", field: "BAM"),
            Refusal(
                source: "SingleCellNotHost+Errors.swift:45",
                words: SingleCellNotHostError.malformedBAMOption("S1").errorDescription ?? "", field: "BAM"),
        ]
    }

    /// Each listed refusal, shown by the sheet, names no `--` flag, and names the field of the sheet that the flag stood for.
    @MainActor
    func testEveryListedRefusalReachesTheSheetWithoutAFlagAndWithTheNameOfItsField() throws {
        for refusal in try refusals() {
            XCTAssertNotNil(
                refusal.words.range(of: Self.flag, options: .regularExpression),
                "\(refusal.source) is meant to be a refusal that names a flag, and reads: \(refusal.words)")
            let model = RNASeqImportSheetModel(kind: .bulk, inputs: [], projectURL: URL(fileURLWithPath: "/p"))
            model.finish(.refused(refusal.words))
            let shown = try XCTUnwrap(model.failure, refusal.source)
            XCTAssertNil(
                shown.range(of: Self.flag, options: .regularExpression),
                "\(refusal.source) shows a flag that the sheet lacks: \(shown)")
            XCTAssertTrue(
                shown.localizedCaseInsensitiveContains(refusal.field),
                "\(refusal.source) should name the field \(refusal.field): \(shown)")
            XCTAssertEqual(model.hint, RNASeqImportWords.afterARefusal, refusal.source)
        }
    }

    /// The rewrite changes the flag and keeps what the command said of the person's own samples and files.
    @MainActor
    func testTheRewriteKeepsTheSamplesAndFilesTheCommandNamed() {
        let model = RNASeqImportSheetModel(kind: .singleCell, inputs: [], projectURL: URL(fileURLWithPath: "/p"))
        model.finish(.refused(SingleCellNotHostError.noBAMForSample("S1").errorDescription ?? ""))
        XCTAssertTrue(model.failure?.contains("BAM of S1") == true, model.failure ?? "no words")
        XCTAssertFalse(model.failure?.contains("<path") == true, "the sheet's rows take no <sample>=<path>: \(model.failure ?? "")")
        model.finish(.refused(SingleCellNotHostError.bamOfNoSample("S9", samples: ["S1", "S2"]).errorDescription ?? ""))
        XCTAssertTrue(model.failure?.contains("S9") == true && model.failure?.contains("S1, S2") == true, model.failure ?? "no words")
        model.finish(.refused(RNASeqImportError.sampleIDsDiffer(onlyInFiles: ["S1"], onlyInSheet: ["P1"]).errorDescription ?? ""))
        XCTAssertTrue(
            model.failure?.contains("Only in the files: S1. Only in the sheet: P1.") == true, model.failure ?? "no words")
    }
}
