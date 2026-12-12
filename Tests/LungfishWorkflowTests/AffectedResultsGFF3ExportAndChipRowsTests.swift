// AffectedResultsGFF3ExportAndChipRowsTests.swift - The GFF3 export and merge rows and the ClinVar chip row before 17186 (AFF4B)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF4B item 2 of session bio-s1-2026-12-11 (reviews GFF3EXPORT ruling 3, GFF3EXPORT-2 ruling 4, GFF3EXPORT-3 ruling 4,
/// GFF3EXPORT-4 ruling 4). The database exporter wrote a CDS across the origin, or a plus CDS written as a descending join,
/// with its phases in coordinate order from 3af455220f (build 4974), and iVar's `-g` file and the Viral Recon staged `.gff`
/// came from it. A reference bundle merge built its annotation from the leaf's export from 27a70a7c5d (build 3757), and kept
/// a several-part row that is not a CDS as one part. Nothing rewrites those results on open. The new kinds are named by raw
/// value so the file builds at the base.
final class AffectedResultsGFF3ExportRowsTests: XCTestCase {
    private typealias Name = AffectedResults.RecordName
    private let cdsID = "GFF3-EXPORT-CDS-PHASE-ACROSS-ORIGIN"
    private let originID = "GFF3-EXPORT-NON-CDS-ACROSS-ORIGIN-ONE-LINE"
    private let splicedID = "GFF3-MERGE-SPLICED-MRNA-KEEPS-INTRON"
    private let blocksID = "GFF3-MERGE-MULTIBLOCK-ROW-ONE-PART"
    private let stable = "Lungfish 2026.11.27 (18228)"

    private func kind(_ raw: String) throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: raw), "the kind \(raw)")
    }

    private func row(_ id: String) throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, "the row of \(id)")
    }

    private func record(_ workflow: String, app: String, explicit: [String: ParameterValue] = [:],
                        steps: [ProvenanceStep] = []) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: explicit, resolvedDefaults: [:])
        envelope.steps = steps
        return envelope
    }

    private func ivarCalls(app: String, annotation: Bool = true) -> ProvenanceEnvelope {
        let argv = ["ivar", "variants", "-p", "calls", "-r", "/x/ref.fa"] + (annotation ? ["-g", "/x/ivar-annotations.gff3"] : [])
        return record(Name.variantsCall, app: app, steps: [ProvenanceStep(toolName: "ivar", argv: argv, exitStatus: 0)])
    }

    /// The `stagedAnnotation` value of a Viral Recon run (`ViralReconAnnotationStaging.swift:82-99`).
    private func viralRecon(app: String, exported: Bool) -> ProvenanceEnvelope {
        let source = exported ? "/p/ref.lungfishref/annotations/genes.db" : "/p/ref.lungfishref/genome/genes.gff3"
        let reason = exported
            ? "The reference bundle holds no GFF3 file, so its annotation database was exported as GFF3 under a .gff name, "
                + "as the iVar route exports it, for iVar's codon merge and SnpEff"
            : "nf-core/viralrecon accepts --gff only as .gff or .gff.gz, so the GFF3 was copied under that name with its "
                + "bytes unchanged"
        let staged: ParameterValue = .dictionary([
            "parameter": .string("gff"), "source": .file(URL(fileURLWithPath: source)),
            "staged": .file(URL(fileURLWithPath: "/r/run.lungfishrun/inputs/reference/genes.gff")),
            "sha256": .string(String(repeating: "a", count: 64)), "reason": .string(reason),
        ])
        return record("nf-core/viralrecon", app: app, explicit: ["stagedAnnotation": staged])
    }

    private func merge(_ root: String = "lungfish bundle merge", app: String, mode: String = "sequence-and-annotations") -> ProvenanceEnvelope {
        record(root, app: app, explicit: ["mergeMode": .string(mode)])
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testEachRowNamesItsKindsBuildsFixAndWords() throws {
        let staged = try kind("viralReconAnnotationFromDatabase")
        let merged = try kind("referenceBundleMergeWithAnnotations")
        let cds = try row(cdsID)
        XCTAssertEqual(cds.kinds, [.variantCallsWithCodonMerging, staged])
        XCTAssertEqual(cds.firstBuild, 4974, "3af455220f wrote the exporter's phases per line")
        XCTAssertEqual(cds.fixCommit, "70bb27822", "landed 0d6b71404, CDS phase in reading order")
        XCTAssertTrue(cds.whatToDo.contains("X"), "GFF3EXPORT-2 ruling 4 row 3: a codon iVar cannot join reads X")
        let fixes = [(originID, "1ade284e8", 18321), (splicedID, "d4311e339", 18323), (blocksID, "a92400996", 18328)]
        for (id, fix, build) in fixes {
            let row = try row(id)
            XCTAssertEqual(row.kinds, [merged], id)
            XCTAssertEqual(row.firstBuild, 3757, "27a70a7c5d (GB1) first merged the annotations")
            XCTAssertEqual(row.fixCommit, fix, id)
            XCTAssertEqual(AffectedResults.fixCommitBuilds[fix], build, "git rev-list --count \(fix)")
            XCTAssertTrue(row.sentence.hasPrefix("If a bundle merged here held "), id)
        }
        XCTAssertEqual(AffectedResults.fixCommitBuilds["70bb27822"], 18319)
        for id in [cdsID, originID, splicedID, blocksID] {
            XCTAssertEqual(try row(id).lastBuild, 18228, "Stable 2026.11.27 is the newest published build without the fix")
            XCTAssertTrue(try row(id).sentence.hasPrefix("If "), "a record shows no feature, so each sentence says If")
        }
        // The brief: a second merge repairs a row only if the leaf still holds its location text.
        for id in [originID, splicedID] {
            XCTAssertTrue(try row(id).whatToDo.contains("still holds the GenBank location text"), id)
        }
        XCTAssertTrue(try row(blocksID).whatToDo.contains("merging this merged bundle again repairs nothing"))
        XCTAssertTrue(AffectedResults.referenceBundleKinds.contains(merged), "the Inspector names it on the merged bundle")
    }

    /// iVar calls with an annotation file show the CDS row from 4974 to 18228, and a candidate before the fix.
    func testIVarCallsWithAnAnnotationFileShowTheCDSRowInItsBuilds() throws {
        XCTAssertTrue(shown(ivarCalls(app: stable)).contains(cdsID))
        XCTAssertTrue(shown(ivarCalls(app: "Lungfish 2026.9.40 (5263)")).contains(cdsID))
        XCTAssertFalse(shown(ivarCalls(app: stable, annotation: false)).contains(cdsID), "no -g, no codon from the export")
        let cds = try row(cdsID)
        XCTAssertFalse(cds.holds(build: 4973))
        // No published version names a build after 18228 yet, so the fix build is read by its build.
        XCTAssertTrue(cds.mayHold(build: 18318), "a candidate packaged before the fix")
        XCTAssertFalse(cds.mayHold(build: 18319), "the fix build")
    }

    /// A Viral Recon run shows the CDS row only when its staged annotation was exported from the bundle's database.
    func testAViralReconRunShowsTheCDSRowOnlyWhenItsAnnotationCameFromTheDatabase() {
        let exported = AffectedResults.rows(for: viralRecon(app: stable, exported: true), kind: .viralRecon).map(\.backlogID)
        XCTAssertTrue(exported.contains(cdsID))
        let copied = AffectedResults.rows(for: viralRecon(app: stable, exported: false), kind: .viralRecon).map(\.backlogID)
        XCTAssertFalse(copied.contains(cdsID), "a GFF3 copied with its bytes unchanged")
        let older = AffectedResults.rows(for: viralRecon(app: "Lungfish 2026.11.28 (18319)", exported: true), kind: .viralRecon)
        XCTAssertFalse(older.map(\.backlogID).contains(cdsID), "the fix build")
    }

    /// A reference bundle merge that merged annotations shows the three merge rows in 3757 to 18228, under both record names.
    func testAMergeWithAnnotationsShowsTheThreeMergeRows() throws {
        let merged = try kind("referenceBundleMergeWithAnnotations")
        let three: Set<String> = [originID, splicedID, blocksID]
        XCTAssertEqual(AffectedResults.kind(of: merge(app: stable)), merged)
        XCTAssertEqual(Set(shown(merge(app: stable))), three)
        // The builds of 2026.9.40 hold 5263 (`AffectedResults.builds(ofVersion:)`), which lies in 3757 to 18228. A beta
        // version such as 0.5.0-beta23 names no build there.
        XCTAssertEqual(Set(shown(merge("lungfish reference merge", app: "Lungfish 2026.9.40 (5263)"))), three, "the name before 6a530fcd9")
        XCTAssertNil(AffectedResults.kind(of: merge(app: stable, mode: "sequence-only")), "no annotation was merged")
        XCTAssertNil(AffectedResults.kind(of: merge("FASTQ bundle merge", app: stable)), "a FASTQ bundle merge")
        // No published version names a build after Stable 2026.11.27 (18228) yet, so a record of a later candidate names no
        // build and shows nothing. The candidate rule of each row is read by its build instead.
        let merges = try [originID, splicedID, blocksID].map { try row($0) }
        XCTAssertEqual(merges.filter { $0.mayHold(build: 18322) }.map(\.backlogID), [splicedID, blocksID], "a candidate after 1ade284e8")
        XCTAssertEqual(merges.filter { $0.mayHold(build: 18328) }.map(\.backlogID), [], "the last fix build")
    }
}

/// Lane AFF4B item 3 (AFFECTED-CLINVAR-CHIP-CONFLICTING-BEFORE-17186-NO-ROW, review AFF3 B2). The ClinVar chip came in with
/// 99f5bb60f (build 179) and matched `value LIKE '%athogenic%'` until e240a0eb5 (build 17186), which kept
/// `Conflicting_classifications_of_pathogenicity` and `Conflicting_interpretations_of_pathogenicity`, so every published build
/// up to 2026.11.23 (15288) exported such variants under the chip. The export kind of the chip match reads both tabs.
final class AffectedResultsClinvarChipConflictingRowTests: XCTestCase {
    private let rowID = "VARIANT-CLINVAR-CHIP-COUNTS-CONFLICTING"

    /// Lane AFF4 review B2: a Variants or Genotypes export under bar text that builds up to 17377 misread shows its row.
    func testAGenotypesExportUnderAMisreadBarRuleShowsTheNegatedRuleRow() {
        for tab in ["variants", "genotypes"] {
            XCTAssertTrue(shown(export(tokens: "", text: "filter!=PASS", tab: tab, app: "Lungfish 2026.11.24 (17377)"))
                .contains("VARIANT-BAR-NEGATED-FILTER-TYPE"), tab)
            XCTAssertFalse(shown(export(tokens: "", text: "filter!=PASS", tab: tab, app: "Lungfish 2026.11.27 (18228)"))
                .contains("VARIANT-BAR-NEGATED-FILTER-TYPE"), tab)
        }
    }

    private func export(tokens: String, text: String = "", tab: String = "variants", app: String) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish bundle export-annotation-table"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = ["lungfish-cli", "bundle", "export-annotation-table", "/p/b.lungfishref", "--tab", tab]
        let query = ["columnFilters=", "genotypeColumnFilters=", "sort=database-default:ascending", "text=\(text)",
                     "types=SNP", "tokens=\(tokens)", "resolvedRegion=genome"]
        envelope.options = ProvenanceOptions(
            explicit: ["tab": .string(tab), "outputFormat": .string("tsv"), "scope": .string("allMatching")],
            resolvedDefaults: ["query": .array(query.map(ParameterValue.string)), "rowCount": .integer(0)]
        )
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheRowNamesTheChipKindItsBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, "the row of \(rowID)")
        XCTAssertEqual(row.kinds, [.variantTableExportClinvarJoinedValue], "the chip match, which reads both tabs")
        XCTAssertNil(row.firstBuild, "the chip kept the Conflicting terms from 99f5bb60f, before any export record")
        XCTAssertEqual(row.lastBuild, 15288, "2026.11.23 is the newest published build before e240a0eb5")
        XCTAssertEqual(row.fixCommit, "e240a0eb5")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["e240a0eb5"], 17186, "git rev-list --count e240a0eb5")
        XCTAssertEqual(
            row.sentence,
            "The version that wrote this table took variants whose ClinVar significance is "
                + "Conflicting_classifications_of_pathogenicity or Conflicting_interpretations_of_pathogenicity as pathogenic, "
                + "so the table may hold variants that ClinVar does not call pathogenic."
        )
        XCTAssertEqual(row.whatToDo, "Export the table again with this version.")
    }

    /// A Variants or Genotypes export under the chip from 15288 or earlier shows the row, one from 17377 does not.
    func testAnExportUnderTheChipShowsTheRowUpTo15288() {
        for tab in ["variants", "genotypes"] {
            XCTAssertTrue(shown(export(tokens: "clinvarPathogenic", tab: tab, app: "Lungfish 2026.11.23 (15288)")).contains(rowID), tab)
            XCTAssertTrue(shown(export(tokens: "clinvarPathogenic,passOnly", tab: tab, app: "Lungfish 2026.9.40 (5263)")).contains(rowID), tab)
            XCTAssertFalse(shown(export(tokens: "clinvarPathogenic", tab: tab, app: "Lungfish 2026.11.24 (17377)")).contains(rowID), tab)
            XCTAssertFalse(shown(export(tokens: "passOnly", tab: tab, app: "Lungfish 2026.11.23 (15288)")).contains(rowID), "no chip")
        }
        XCTAssertTrue(AffectedResults.rows.first { $0.backlogID == rowID }?.mayHold(build: 17185) ?? false, "a candidate before the fix")
    }
}
