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

    /// The reason column's word for a refusal.
    private static func token(_ refusal: PrimerSchemeRefusal?) -> String? {
        switch refusal {
        case nil: return nil
        case .unreadable: return "unreadable"
        case .severalSequences(let names): return "sequences=\(names.count)"
        case .primerWithoutDirection(let primer, _): return "direction=\(primer)"
        case .consensusSequence(let name): return "consensus=\(name)"
        case .otherGenome(let name): return "genome=\(name)"
        }
    }

    /// One row as ``PrimerSchemeCapabilities`` decides it (item 2). At the base (b983c0351e) the row came from the
    /// reader, the resolver and the policy themselves, and every row is unchanged.
    private static func row(_ bundle: PrimerSchemeBundle) -> Row {
        let answers = PrimerSchemeConsumer.allCases.map { PrimerSchemeCapabilities.capability(of: bundle, for: $0) }
        var reasons: [String] = []
        for word in answers.compactMap({ token($0.refusal) }) where !reasons.contains(word) { reasons.append(word) }
        XCTAssertEqual(answers[2].isUsable, ViralReconPrimerSchemePolicy.isUsable(bundle.manifest), bundle.manifest.name)
        return Row(scheme: bundle.manifest.name, downsample: answers[0].isUsable, bamTrim: answers[1].isUsable,
                   viralRecon: answers[2].isUsable, reason: reasons.isEmpty ? "-" : reasons.joined(separator: "; "))
    }

    /// The words "Why isn't my scheme listed?" shows, one of each kind (L6 item 3).
    func testTheReasonsReadInWords() throws {
        func reason(_ name: String) throws -> String? {
            let bundle = try XCTUnwrap(Self.schemes.first { $0.manifest.name == name }, name)
            return PrimerSchemeCapabilities.capability(of: bundle, for: .viralRecon).reason
        }
        XCTAssertEqual(try reason("artic-inrb-mpox-2500-v1.0.1"), "Its primers sit on KJ642613.1_masked, not MN908947.3.")
        XCTAssertEqual(try reason("artic-flu-a-800-v1.0.0"), "It covers 8 sequences.")
        XCTAssertEqual(try reason("varvamp-sars-cov-2-700-v1.0.0"), "It is drawn on a consensus sequence, not MN908947.3.")
        XCTAssertNil(try reason("ARTIC-SARS-CoV-2-V5.3.2"))
    }

    /// A BED given alone, as the CLI gets it, is taken by Viral Recon only on MN908947.3 itself, since no step renames it.
    func testABEDAloneIsTakenByViralReconOnlyOnMN908947() throws {
        let bed = try temporaryFolder().appendingPathComponent("primers.bed")
        for (name, usable) in [("MN908947.3", true), ("NC_045512.2", false), ("MN908947", false)] {
            try "\(name)\t47\t78\tSARS-CoV-2_400_1_LEFT_1\t1\t+\n".write(to: bed, atomically: true, encoding: .utf8)
            XCTAssertEqual(PrimerSchemeCapabilities.capability(ofBEDAt: bed, for: .viralRecon).isUsable, usable, name)
            XCTAssertTrue(PrimerSchemeCapabilities.capability(ofBEDAt: bed, for: .bamTrim).isUsable, name)
        }
    }

    /// L6 review BIO SF2. A primer line with no strand whose name ends in no direction is refused by BAM trim and Viral
    /// Recon, in the picker's words and the command's. One whose name gives the direction is taken, since staging fills
    /// the strand in. The downsampler's rules on 5-column lines are not pinned here.
    func testAPrimerWithNoStrandAndNoDirectionInItsNameIsRefused() throws {
        let bed = try temporaryFolder().appendingPathComponent("primers.bed")
        try "MN908947.3\t47\t78\tSARS-CoV-2_400_1_LEFT_1\t1\nMN908947.3\t419\t447\tamplicon7\t1\n"
            .write(to: bed, atomically: true, encoding: .utf8)
        for consumer in [PrimerSchemeConsumer.bamTrim, .viralRecon] {
            let refusal = PrimerSchemeCapabilities.capability(ofBEDAt: bed, for: consumer).refusal
            XCTAssertEqual(refusal, .primerWithoutDirection(primer: "amplicon7", line: 2), "\(consumer)")
            XCTAssertEqual(refusal?.words,
                           "Its primer amplicon7 on line 2 has no strand, and its name ends in no direction such as _LEFT.")
        }
        XCTAssertEqual(ViralReconPrimerSchemePolicy.runRefusal(primerBEDAt: bed),
                       "Viral Recon did not run. Primer amplicon7 on line 2 of the primer BED has no strand, and its name "
                           + "ends in no direction such as _LEFT. Add + or - as column 6 and run again.")

        try "MN908947.3\t47\t78\tSARS-CoV-2_400_1_LEFT_1\t1\nMN908947.3\t419\t447\tSARS-CoV-2_400_1_RIGHT_1\t1\n"
            .write(to: bed, atomically: true, encoding: .utf8)
        XCTAssertNil(ViralReconPrimerSchemePolicy.runRefusal(primerBEDAt: bed))
        for consumer in [PrimerSchemeConsumer.bamTrim, .viralRecon] {
            XCTAssertTrue(PrimerSchemeCapabilities.capability(ofBEDAt: bed, for: consumer).isUsable, "\(consumer)")
        }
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

    // MARK: - An imported scheme on NC_045512.2 alone

    private static var fixtureScheme: URL {
        tableURL.deletingLastPathComponent().appendingPathComponent("nc045512-only.lungfishprimers", isDirectory: true)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("scheme-capability-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func records(_ fasta: URL) throws -> [String: String] {
        var records: [String: String] = [:]
        var name: String?
        for line in try String(contentsOf: fasta, encoding: .utf8).split(whereSeparator: \.isNewline) {
            if line.hasPrefix(">") {
                name = String(line.dropFirst())
            } else if let name {
                records[name, default: ""] += line
            }
        }
        return records
    }

    /// claude/CHAIR.md Q2, the second gap. NC_045512.2 is the RefSeq name of MN908947.3, the same 29,903 bases, so the
    /// wizard lists a scheme whose only sequence is NC_045512.2. Staging then threw `unknownAccession`, because the
    /// resolver matched names only up to a version. It now stages with column 1 renamed to MN908947.3, as an equivalent
    /// declared by the scheme is, and the primers cut from MN908947.3 are those of ARTIC V5.3.2 at the same places.
    func testAnImportedSchemeOnNC045512AloneStagesWithColumnOneReadingMN908947() throws {
        let bundle = try PrimerSchemeBundle.load(from: Self.fixtureScheme)
        XCTAssertEqual(bundle.manifest.knownReferenceNames, ["NC_045512.2"])
        XCTAssertTrue(ViralReconPrimerSchemePolicy.isUsable(bundle.manifest))
        let artic = try XCTUnwrap(Self.schemes.first { $0.manifest.name == "ARTIC-SARS-CoV-2-V5.3.2" })
        let reference = try XCTUnwrap(artic.referenceURL)

        let staged = try ViralReconPrimerStager.stage(
            primerBundleURL: Self.fixtureScheme, referenceFASTAURL: reference, referenceName: "MN908947.3",
            destinationDirectory: try temporaryFolder())
        let lines = try String(contentsOf: staged.bedURL, encoding: .utf8).split(whereSeparator: \.isNewline)
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(Set(lines.map { String($0.prefix { $0 != "\t" }) }), ["MN908947.3"])
        XCTAssertEqual(lines.first.map(String.init), "MN908947.3\t47\t78\tSARS-CoV-2_400_1_LEFT_1\t1\t+")

        let articStaged = try ViralReconPrimerStager.stage(
            primerBundleURL: artic.url, referenceFASTAURL: reference, referenceName: "MN908947.3",
            destinationDirectory: try temporaryFolder())
        let primers = try records(XCTUnwrap(staged.fastaURL))
        let articPrimers = try records(XCTUnwrap(articStaged.fastaURL))
        XCTAssertEqual(primers.count, 4)
        for (name, sequence) in primers {
            XCTAssertEqual(sequence, articPrimers[name], name)
        }

        // The wizard stages the BED alone when the project holds no MN908947.3 yet.
        let bedOnly = try ViralReconPrimerStager.stageBEDOnly(
            primerBundleURL: Self.fixtureScheme, referenceName: "MN908947.3", destinationDirectory: try temporaryFolder())
        let bedOnlyLines = try String(contentsOf: bedOnly.bedURL, encoding: .utf8).split(whereSeparator: \.isNewline)
        XCTAssertEqual(Set(bedOnlyLines.map { String($0.prefix { $0 != "\t" }) }), ["MN908947.3"])
        // The scheme's own BED is left as it is.
        let own = try String(contentsOf: bundle.bedURL, encoding: .utf8)
        XCTAssertTrue(own.hasPrefix("NC_045512.2\t47\t78\t"), own)
    }
}
