// PrimerSchemeCatalogueConsumersTests.swift - BAM primer trim and Viral Recon with the grown built-in list
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// F10 brief item 3: the other readers of built-in schemes keep working when the list grows from 8 SARS-CoV-2 schemes to
/// the PrimalScheme catalogue. BAM primer trim takes a built-in scheme that tiles one sequence on a BAM mapped to it,
/// refuses a BAM on another genome with words that name the scheme's contigs, and refuses a scheme that tiles several
/// sequences, with words, because iVar ignores sequence names (REV-F10 B2). Viral Recon, which maps to MN908947.3, lists
/// only the schemes on that genome and stages each one as a six-column BED (REV-F10 B1).
final class PrimerSchemeCatalogueConsumersTests: XCTestCase {
    private static let schemes = AmpliconPrimerSchemeResolver.builtInSchemes()

    private func scheme(_ name: String) throws -> PrimerSchemeBundle {
        try XCTUnwrap(Self.schemes.first { $0.manifest.name == name }, "built-in \(name)")
    }

    func testPrimerTrimTakesEveryBuiltInSchemeOnItsOwnContig() throws {
        XCTAssertGreaterThan(Self.schemes.count, 8)
        for bundle in Self.schemes {
            let contigs = bundle.manifest.referenceFasta?.contigs.map(\.name) ?? []
            if contigs.count > 1 { continue }
            let contig = try XCTUnwrap(contigs.first, bundle.manifest.name)
            let resolved = try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: contig)
            if resolved.isRewritten { try? FileManager.default.removeItem(at: resolved.bedURL) }
        }
    }

    func testPrimerTrimRefusesEverySchemeThatTilesSeveralSequences() throws {
        let several = Self.schemes.filter { ($0.manifest.referenceFasta?.contigs.count ?? 0) > 1 }
        XCTAssertEqual(several.count, 10)
        for bundle in several {
            let contigs = bundle.manifest.referenceFasta?.contigs.map(\.name) ?? []
            for contig in contigs {
                XCTAssertThrowsError(try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: contig)) { error in
                    let words = error.localizedDescription
                    XCTAssertTrue(words.contains(bundle.manifest.displayName), words)
                    XCTAssertTrue(words.contains("\(contigs.count) sequences"), words)
                    XCTAssertTrue(words.contains("ignores sequence names"), words)
                }
            }
        }
    }

    func testPrimerTrimRefusesABAMOnAnotherGenomeNamingTheSchemesContigs() throws {
        let mpox = try scheme("artic-inrb-mpox-2500-v1.0.1")
        XCTAssertThrowsError(try PrimerSchemeResolver.resolve(bundle: mpox, targetReferenceName: "MN908947.3")) { error in
            let words = error.localizedDescription
            XCTAssertTrue(words.contains("artic-inrb-mpox-2500-v1.0.1"), words)
            XCTAssertTrue(words.contains(mpox.manifest.canonicalAccession), words)
        }
    }

    func testViralReconListsOnlySchemesOnMN908947() throws {
        let usable = Self.schemes.filter { ViralReconPrimerSchemePolicy.isUsable($0.manifest) }.map(\.manifest.name)
        XCTAssertTrue(Set(usable).isSuperset(of: [
            "ARTIC-SARS-CoV-2-V5.3.2", "ARTIC-SARS-CoV-2-V4.1", "ARTIC-SARS-CoV-2-V4", "ARTIC-nCoV-2019-V3",
            "Midnight-1200-V1", "NEB-VarSkip-vss1", "NEB-VarSkip-Long-vsl1", "QIASeqDIRECT-SARS2",
            "artic-sars-cov-2-400-v5.4.2", "midnight-sars-cov-2-1200-v2.0.0",
        ]), "\(usable)")
        XCTAssertFalse(ViralReconPrimerSchemePolicy.isUsable(try scheme("artic-inrb-mpox-2500-v1.0.1").manifest))
        XCTAssertFalse(ViralReconPrimerSchemePolicy.isUsable(try scheme("artic-flu-a-800-v1.0.0").manifest))
        XCTAssertFalse(ViralReconPrimerSchemePolicy.isUsable(try scheme("ARTIC-ZaireEbola-V3").manifest))
        XCTAssertEqual(ViralReconPrimerSchemePolicy.listedSchemesNote,
                       "Only SARS-CoV-2 schemes on MN908947.3 are listed, because Viral Recon maps reads to that genome.")
    }

    /// Each scheme the wizard lists stages its primers against MN908947.3 as the wizard does.
    func testEverySchemeViralReconListsStagesItsPrimers() throws {
        let reference = try XCTUnwrap(try scheme("ARTIC-SARS-CoV-2-V5.3.2").referenceURL)
        for bundle in Self.schemes where ViralReconPrimerSchemePolicy.isUsable(bundle.manifest) {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("viralrecon-stage-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let staged = try ViralReconPrimerStager.stage(primerBundleURL: bundle.url, referenceFASTAURL: reference,
                                                          referenceName: "MN908947.3", destinationDirectory: directory)
            XCTAssertNotNil(staged.fastaURL, bundle.manifest.name)
            let stagedColumns = try String(contentsOf: staged.bedURL, encoding: .utf8)
                .split(whereSeparator: \.isNewline)
                .map { $0.split(separator: "\t", omittingEmptySubsequences: false).count }
            XCTAssertEqual(Set(stagedColumns), [6], "\(bundle.manifest.name): collapse_primer_bed.py unpacks six columns")
        }
    }
}
