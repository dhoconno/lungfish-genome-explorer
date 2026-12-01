// MixedStrandVariantConsequenceTests.swift - a variant in the minus part of a mixed-strand CDS read from a bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

/// X1-3B review SF3, with BUNDLE-RELOAD-MIXED-STRAND-PARTS-ONE-STRAND. The CDS `join(complement(2..4),7..9)` over
/// `ACGGAATTT` reads RC(2..4) CCG (P), then TTT (F). The variant G>A at base 4 (0-based 3) sits in the minus part, so
/// its codon reads T in place of C, TCG (S), and every route reports P1S. Turning the alternate base by the feature's
/// strand, which a mixed CDS does not have, gives ACG (T), a false P1T.
@MainActor
final class MixedStrandVariantConsequenceTests: XCTestCase {
    private static let sequence = "ACGGAATTT"

    /// The CDS as a bundle's annotation database reloads it, from the row the GenBank import writes.
    private static func reloadedCDS() -> SequenceAnnotation {
        AnnotationDatabaseRecord(
            name: "mixed", type: "CDS", chromosome: "test", start: 1, end: 9, strand: ".",
            attributes: "_lf_raw_genbank_location=join(complement(2..4),7..9);codon_start=1;gene=MIX",
            blockCount: 2, blockSizes: "3,3,", blockStarts: "0,5,"
        ).toAnnotation()
    }

    private func makeViewer() -> SequenceViewerView {
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "Synthetic", identifier: "synthetic",
            source: SourceInfo(organism: "Synthetic", assembly: "test"),
            genome: GenomeInfo(path: "sequence.fa", indexPath: "sequence.fa.fai", totalLength: 9,
                chromosomes: [ChromosomeInfo(name: "test", length: 9, offset: 0, lineBases: 9, lineWidth: 10)])
        )
        let viewer = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 800, height: 240))
        viewer.setReferenceBundle(ReferenceBundle(
            url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), manifest: manifest
        ))
        viewer.cachedBundleSequence = Self.sequence
        viewer.cachedSequenceRegion = GenomicRegion(chromosome: "test", start: 0, end: 9)
        viewer.cachedBundleAnnotations = [Self.reloadedCDS()]
        return viewer
    }

    /// The variant table and its export (`VariantTableExportResolverSnapshot`).
    func testTheVariantTableTurnsTheAlternateBaseByItsPartsStrand() {
        let features = VariantTableCodingFeatures.features(
            annotations: [Self.reloadedCDS()], fallbackChromosome: "test", chromosomeName: { $0 },
            context: { cds in
                TranslationEngine.codingLayout(annotation: cds, segmentProvider: { start, end in
                    guard start >= 0, start < end, end <= Self.sequence.count else { return nil }
                    return TranslationEngine.SegmentRead(start: start, sequence: String(Array(Self.sequence)[start..<end]))
                }).map {
                    (codingBases: Array($0.codingSequence.uppercased()), codingGenomePositions: $0.genomicPositions,
                     phaseOffset: $0.phaseOffset, codonTable: .standard, codonsBeforeFirstRead: $0.codonsBeforeFirstRead)
                }
            }
        )
        let snapshot = VariantTableExportResolverSnapshot(features: features, variantChromosomeAliasMap: [:])
        let row = AnnotationSearchResult(
            name: "v", chromosome: "test", start: 3, end: 4, trackId: "variants", type: "SNP", ref: "G", alt: "A"
        )
        XCTAssertEqual(snapshot.resolve(row).aaChange, "P1S")
    }

    /// The viewer's table fallback (`fallbackConsequenceForTableVariant`).
    func testTheViewersTableFallbackTurnsTheAlternateBaseByItsPartsStrand() {
        let result = makeViewer().fallbackConsequenceForTableVariant(chromosome: "test", position: 3, ref: "G", alt: "A")
        XCTAssertEqual(result.aaChange, "P1S")
    }

    /// The viewer's genotype tooltip (`predictedCDSConsequences`).
    func testTheTooltipTurnsTheAlternateBaseByItsPartsStrand() {
        let viewer = makeViewer()
        let controller = ViewerViewController()
        controller.referenceFrame = ReferenceFrame(chromosome: "test", start: 0, end: 9, pixelWidth: 800, sequenceLength: 9)
        viewer.viewController = controller
        let site = VariantSite(position: 3, ref: "G", alt: "A", variantType: "SNP", genotypes: ["sample": .homAlt])
        let result = viewer.predictedCDSConsequences(
            for: site, sampleName: "sample",
            genotypeData: GenotypeDisplayData(
                sampleNames: ["sample"], sites: [site], region: GenomicRegion(chromosome: "test", start: 0, end: 9)
            )
        )
        XCTAssertEqual(result.count, 1)
        XCTAssertTrue(result.joined().hasSuffix("missense_variant P1S"), "\(result)")
    }
}
