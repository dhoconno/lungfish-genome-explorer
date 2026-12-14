// PrimerSchemeCapabilityTableTests.swift - Which consumers can use each of the 96 built-in primer schemes, and why not
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// L6 SCHEME-CAPS item 1. `Tests/Fixtures/primer-schemes/capabilities.tsv` pins, for each built-in scheme, whether the
/// amplicon downsampler, BAM primer trim and Viral Recon can use it, and why not. This is a scientific pin, so a row
/// moves only with BIO's word. The columns are:
/// - downsample: the scheme reads with the `AmpliconPrimerScheme` reader against its own reference;
/// - bamTrim: the scheme covers one sequence and every primer has a direction (the resolver's refusals);
/// - viralRecon: every contig is MN908947.3 or an equivalent (`ViralReconPrimerSchemePolicy`);
/// - reason: `-` when every consumer can use it, else `sequences=<n>` (several sequences, which iVar cannot tell apart),
///   `consensus=<contig>` (primers drawn on a consensus sequence) or `genome=<contig>` (primers on another genome).
final class PrimerSchemeCapabilityTableTests: XCTestCase {
    private static let schemes = AmpliconPrimerSchemeResolver.builtInSchemes()
    private static let header = "scheme\tdownsample\tbamTrim\tviralRecon\treason"

    private static var tableURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/primer-schemes/capabilities.tsv")
    }

    /// The 21 built-in schemes Viral Recon lists (claude/CHAIR.md Q2, codex/CHAIR.md Q2).
    static let viralReconSchemes: Set<String> = [
        "ARTIC-SARS-CoV-2-V4", "ARTIC-SARS-CoV-2-V4.1", "ARTIC-SARS-CoV-2-V5.3.2", "ARTIC-nCoV-2019-V3",
        "Midnight-1200-V1", "NEB-VarSkip-Long-vsl1", "NEB-VarSkip-vss1", "QIASeqDIRECT-SARS2",
        "artic-sars-cov-2-1200-v5.2.0", "artic-sars-cov-2-400-v1.0.0", "artic-sars-cov-2-400-v2.0.0",
        "artic-sars-cov-2-400-v5.0.0", "artic-sars-cov-2-400-v5.2.0", "artic-sars-cov-2-400-v5.4.2",
        "bccdc-midnight-sars-cov-2-1200-v1.0.0", "bccdc-midnight-sars-cov-2-1200-v2.0.0",
        "bccdc-midnight-sars-cov-2-1200-v3.0.0", "bccdc-midnight-sars-cov-2-1200-v4.0.0", "eden-2500-v1.0.0",
        "midnight-sars-cov-2-1200-v2.0.0", "ont-midnight-sars-cov-2-1200-v3.0.0",
    ]

    /// The 10 built-in schemes that cover several sequences (codex/CHAIR.md:70).
    static let severalSequenceSchemes: Set<String> = [
        "artic-flu-a-800-v1.0.0", "bccdc-andv-2026-400-v1.0.0", "ethz-eawag-h1n1-h3n2-400-v1.0.0",
        "gates-vibrio-cholerae-400-v1.0.0", "nomads-mvp-p-falciparum-1000-v1.0.0", "rsva-rsvb-1000-v1.0.0",
        "ukhsa-andes-1000-v1.0.0", "ukhsa-andes-1000-v1.1.0", "yale-jcv-a-800-v1.0.0", "yale-jcv-b-800-v1.0.0",
    ]

    private struct Row: Equatable {
        let scheme: String
        let downsample: Bool
        let bamTrim: Bool
        let viralRecon: Bool
        let reason: String

        var line: String {
            [scheme, downsample ? "yes" : "no", bamTrim ? "yes" : "no", viralRecon ? "yes" : "no", reason]
                .joined(separator: "\t")
        }
    }

    /// One row as the code at the base decides it.
    private static func row(_ bundle: PrimerSchemeBundle) -> Row {
        let downsample: Bool
        if let reference = AmpliconPrimerSchemeResolver.bundledReference(of: bundle) {
            downsample = (try? AmpliconPrimerScheme.load(bed: bundle.bedURL, reference: reference)) != nil
        } else {
            downsample = false
        }
        let contigs = bundle.manifest.referenceFasta?.contigs.map(\.name) ?? []
        var several: [String] = []
        var direction: String?
        do {
            let resolved = try PrimerSchemeResolver.resolve(
                bundle: bundle, targetReferenceName: contigs.first ?? bundle.manifest.canonicalAccession)
            if resolved.isRewritten { try? FileManager.default.removeItem(at: resolved.bedURL) }
        } catch PrimerSchemeResolver.ResolveError.severalSequences(_, let sequences) {
            several = sequences
        } catch PrimerSchemeResolver.ResolveError.primerWithoutDirection(_, let primer, _) {
            direction = primer
        } catch {
            XCTFail("\(bundle.manifest.name): \(error)")
        }
        let viralRecon = ViralReconPrimerSchemePolicy.isUsable(bundle.manifest)
        var reasons: [String] = []
        if !downsample { reasons.append("unreadable") }
        if !several.isEmpty {
            reasons.append("sequences=\(several.count)")
        } else if let direction {
            reasons.append("direction=\(direction)")
        } else if !viralRecon {
            let names = contigs.isEmpty ? [bundle.manifest.canonicalAccession] : contigs
            let genome = ["MN908947.3", "NC_045512.2", "NC_045512"]
            let other = names.first { name in !genome.contains { PrimerSchemeResolver.accessionsMatch($0, name) } } ?? ""
            reasons.append(other.lowercased().contains("consensus") ? "consensus=\(other)" : "genome=\(other)")
        }
        return Row(scheme: bundle.manifest.name, downsample: downsample, bamTrim: several.isEmpty && direction == nil,
                   viralRecon: viralRecon, reason: reasons.isEmpty ? "-" : reasons.joined(separator: "; "))
    }

    private static let rows = schemes.map(row)

    func testTheTableMatchesWhatTheCodeDecidesForEveryBuiltInScheme() throws {
        XCTAssertEqual(Self.schemes.count, 96)
        let pinned = try String(contentsOf: Self.tableURL, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        XCTAssertEqual(pinned.first, Self.header)
        let built = [Self.header] + Self.rows.map(\.line)
        let moved = Set(built).symmetricDifference(pinned).sorted()
        XCTAssertTrue(moved.isEmpty, "rows that differ from capabilities.tsv:\n" + moved.joined(separator: "\n"))
        XCTAssertEqual(built, pinned, "row order")
    }

    func testViralReconCanUseExactlyTheTwentyOneSARSCoV2SchemesOnMN908947() {
        XCTAssertEqual(Set(Self.rows.filter(\.viralRecon).map(\.scheme)), Self.viralReconSchemes)
    }

    func testBAMTrimRefusesExactlyTheTenSchemesThatCoverSeveralSequences() {
        XCTAssertEqual(Set(Self.rows.filter { !$0.bamTrim }.map(\.scheme)), Self.severalSequenceSchemes)
        for row in Self.rows where Self.severalSequenceSchemes.contains(row.scheme) {
            XCTAssertTrue(row.reason.hasPrefix("sequences="), row.line)
            XCTAssertFalse(row.viralRecon, row.line)
        }
    }

    /// varVAMP's SARS-CoV-2 scheme is drawn on its own consensus (`ambiguous_consensus`, 29,831 bp), not on MN908947.3
    /// (29,903 bp), so its coordinates are not Viral Recon's.
    func testVarVAMPSARSCoV2IsNotUsableByViralRecon() throws {
        let row = try XCTUnwrap(Self.rows.first { $0.scheme == "varvamp-sars-cov-2-700-v1.0.0" })
        XCTAssertFalse(row.viralRecon)
        XCTAssertEqual(row.reason, "consensus=ambiguous_consensus")
        XCTAssertTrue(row.downsample)
        XCTAssertTrue(row.bamTrim)
    }
}
