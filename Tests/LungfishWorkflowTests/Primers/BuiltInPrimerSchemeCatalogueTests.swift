// BuiltInPrimerSchemeCatalogueTests.swift - Every built-in primer scheme is complete and reads with the downsampler
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// F10 brief items 1 to 3. The built-in schemes are the PrimalScheme catalogue at a pinned commit (79 of its 81
/// entries, the four ARTIC versions LGE already shipped kept under their old names), Midnight and the other PHA4GE-only
/// versions, Zaire Ebola V3, Zika Asian V1, VarSkip and QIAseq. Each holds its `reference.fasta`, so a preset needs no
/// reference from the person and nothing is fetched, and each reads with the downsampler's BED reader.
final class BuiltInPrimerSchemeCatalogueTests: XCTestCase {
    private static let schemes = AmpliconPrimerSchemeResolver.builtInSchemes()

    func testEveryBuiltInSchemeHoldsItsReferenceAndReadsWithTheDownsampler() throws {
        XCTAssertFalse(Self.schemes.isEmpty, "the built-in schemes are found")
        for scheme in Self.schemes {
            let reference = try XCTUnwrap(AmpliconPrimerSchemeResolver.bundledReference(of: scheme),
                                          "\(scheme.manifest.name) holds reference.fasta")
            let read = try AmpliconPrimerScheme.load(bed: scheme.bedURL, reference: reference,
                                                     bedName: "\(scheme.url.lastPathComponent)/primers.bed")
            XCTAssertEqual(Set(read.amplicons.map(\.name)).count, read.amplicons.count,
                           "\(scheme.manifest.name): amplicon names are distinct")
            XCTAssertEqual(read.primerCount, scheme.manifest.primerCount, "\(scheme.manifest.name): primer_count")
        }
    }

    func testTheCatalogueShipsWithoutTheTrainingAndPowassanSchemes() {
        let names = Set(Self.schemes.map(\.manifest.name))
        XCTAssertTrue(names.isSuperset(of: [
            "ARTIC-SARS-CoV-2-V5.3.2", "ARTIC-SARS-CoV-2-V4.1", "ARTIC-SARS-CoV-2-V4", "ARTIC-nCoV-2019-V3",
            "Midnight-1200-V1", "NEB-VarSkip-vss1", "NEB-VarSkip-Long-vsl1", "QIASeqDIRECT-SARS2",
            "artic-sars-cov-2-400-v5.4.2", "artic-inrb-mpox-2500-v1.0.1", "artic-flu-a-1200-v1.0.0",
            "midnight-sars-cov-2-1200-v2.0.0", "ont-midnight-sars-cov-2-1200-v3.0.0", "ARTIC-ZaireEbola-V3",
            "ZiBRA-ZikaAsian-V1",
        ]), "missing: \(Set(["artic-sars-cov-2-400-v5.4.2", "ARTIC-ZaireEbola-V3"]).subtracting(names))")
        XCTAssertFalse(names.contains("artic-training-lhf-600-v1.0.0"), "a synthetic workshop target")
        XCTAssertFalse(names.contains("yale-powassan-virus-400-v1.0.0"), "its RIGHT primers start after they end")
        XCTAssertFalse(names.contains("artic-sars-cov-2-400-v5.3.2"), "V5.3.2 ships once, under its old name")
        XCTAssertFalse(names.contains("midnight-sars-cov-2-1200-v1.0.0"), "Midnight V1 ships once, under its old name")
        XCTAssertEqual(Self.schemes.count, 96)
    }
}
