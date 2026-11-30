// VariantMergedDepthWordsTests.swift - The words the variant popover gives a merged iVar record's depths
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishOperations

/// IVAR-MERGED-DP-WORDS: the iVar codon merger writes each merged row's ALT_DP into MERGED_DP
/// (`IVarTSVToVCFConverter.swift`, `sampleFields`), so the popover calls them alt depths, not depths.
@MainActor
final class VariantMergedDepthWordsTests: XCTestCase {
    /// SRR36291587 at 28311, CC>TT: MERGED_DP is 2556,2549, iVar's ALT_DP of the two rows, while their TOTAL_DP are
    /// 2563 and 2552 (`Tests/Fixtures/sarscov2-srr36291587/ivar.expected.vcf`).
    func testMergedDPIsWordedAsTheAltDepthsTheMergerWrites() {
        let row = AnnotationSearchIndex.SearchResult(
            name: ".", chromosome: "MN908947.3", start: 28310, end: 28312, trackId: "ivar", trackName: nil,
            type: "SNP", strand: ".", ref: "CC", alt: "TT", quality: nil, filter: "PASS", sampleCount: 1,
            variantRowId: nil, infoDict: nil
        )
        let genotype = GenotypeRecord(
            variantRowId: 1, sampleName: "SRR36291587", genotype: "1", allele1: 1, allele2: 1, isPhased: false,
            depth: 2563, genotypeQuality: nil, alleleDepths: nil, rawFields: nil
        )

        let details = SequenceViewerView.formatVariantDetails(
            row: row,
            trackName: "iVar calls",
            info: [:],
            genotypes: [genotype],
            sampleFields: ["SRR36291587": [
                "DP": "2563", "REF_DP": "7", "REF_RV": "4", "REF_QUAL": "38",
                "ALT_DP": "2556", "ALT_RV": "1272", "ALT_QUAL": "38", "ALT_FREQ": "0.997269",
                "MERGED_AF": "0.997269,0.998824", "MERGED_DP": "2556,2549",
            ]]
        )

        XCTAssertTrue(details.contains("\n  Merged alt depths (FORMAT/MERGED_DP): 2556,2549"), details)
        XCTAssertFalse(details.contains("Merged depths"), "the values are alt depths, not total depths")
        XCTAssertTrue(details.contains("\n  Alternate depth (FORMAT/ALT_DP): 2556"), details)
    }
}
