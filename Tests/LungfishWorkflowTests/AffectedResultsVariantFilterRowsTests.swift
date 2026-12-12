// AffectedResultsVariantFilterRowsTests.swift - The affected rows of Variants tables exported under filters lane VARS fixed
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF3 of session bio-s1-2026-12-11: the Affected results rows of lane VARS's landed fixes, 5457ddd4b (build 18289,
/// `git rev-list --count 5457ddd4b`) and 939fa4741 (build 18291). Neither fix repairs a saved table on open (review VARS item
/// 5). A Variants export's record keeps the chips as `tokens=` and the bar text as `text=` in its resolved `query`
/// (`AnnotationTableDrawerView+ExportCapture.swift:356-367`) and the bundle as the word after `export-annotation-table`.
///
/// - VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT. From e240a0eb5 (build 17186) the ClinVar chip's match was
///   `LIKE '%athogenic%' AND NOT LIKE '%conflicting%'` on the whole value, so `Pathogenic|Conflicting_...` was left out.
/// - VARIANT-CALLED-HIGH-IMPACT-RAW-INFO. From 546c4ead9 (build 313) the High impact table of a database with no
///   `variant_info` (variant calling's default import, and the automatic profile on large files) matched `;IMPACT=HIGH;`
///   and nine terms anywhere in the INFO text.
/// - VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR and VARS2 F2. From 546c4ead9 (build 313), on variant tracks of 25 GB or
///   more (`AnnotationTableDrawerView.materializedOnlyThreshold`, the sum of the database files' sizes), the drawer turned
///   off a chip, typed rule or INFO value filter it could not run with no words, and the Clinical profile kept PASS only.
final class AffectedResultsVariantFilterRowsTests: XCTestCase {
    private let joinedID = "VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT"
    private let rawID = "VARIANT-CALLED-HIGH-IMPACT-RAW-INFO"
    private let largeID = "VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR"
    private let clndnID = "VARIANT-CLINVAR-CLNDN-MATCH"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aff3-vars-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// A `bundle export-annotation-table` record of `tab` on `bundle` whose query holds the chips `tokens` and the bar text
    /// `text`, written by `app`.
    private func export(
        tokens: String = "", text: String = "", bundle: String = "/p/b.lungfishref", tab: String = "variants",
        app: String = "Lungfish 2026.11.27 (18228)"
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish bundle export-annotation-table"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = ["lungfish-cli", "bundle", "export-annotation-table", bundle, "--tab", tab]
        let query = ["columnFilters=", "sort=database-default:ascending", "text=\(text)", "types=SNP", "tokens=\(tokens)"]
        envelope.options = ProvenanceOptions(
            explicit: ["tab": .string(tab), "outputFormat": .string("tsv")],
            resolvedDefaults: ["query": .array(query.map(ParameterValue.string)), "rowCount": .integer(0)]
        )
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    private func row(_ id: String) throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, id)
    }

    /// A bundle whose variant tracks' database files have the sizes `bytes`. Each file is sparse, so the test writes no data.
    private func bundle(databaseBytes bytes: [UInt64]) throws -> URL {
        let bundle = root.appendingPathComponent("Large.lungfishref", isDirectory: true)
        let variants = bundle.appendingPathComponent("variants", isDirectory: true)
        try FileManager.default.createDirectory(at: variants, withIntermediateDirectories: true)
        var tracks: [VariantTrackInfo] = []
        for (index, size) in bytes.enumerated() {
            let path = "variants/calls\(index).db"
            let file = bundle.appendingPathComponent(path)
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: size)
            try handle.close()
            tracks.append(VariantTrackInfo(
                id: "calls\(index)", name: "calls\(index)", path: path, indexPath: path, databasePath: path,
                variantType: .snp, variantCount: 4
            ))
        }
        try BundleManifest(
            formatVersion: "1.0", name: "Large", identifier: "org.lungfish.tests.Large",
            source: SourceInfo(organism: "Homo sapiens", assembly: "GRCh38"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 60,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 60, offset: 6, lineBases: 60, lineWidth: 61)]
            ),
            variants: tracks
        ).save(to: bundle)
        return bundle
    }

    // MARK: - VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT

    func testTheJoinedValueRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row(joinedID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["variantTableExportClinvarJoinedValue"])
        XCTAssertEqual(row.firstBuild, 17186, "e240a0eb5 added NOT LIKE '%conflicting%' on the whole value")
        XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27")
        XCTAssertEqual(row.fixCommit, "5457ddd4b", "the landed fix 5457ddd4b18bb517cdfe80015042490d13ad73d1")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["5457ddd4b"], 18289, "git rev-list --count 5457ddd4b")
        XCTAssertEqual(row.sentence, "The version that wrote this table left out variants whose ClinVar significance joins "
            + "a pathogenic term to a Conflicting one with &, | or a comma, such as "
            + "Pathogenic|Conflicting_classifications_of_pathogenicity, so the table may leave out pathogenic variants.")
        XCTAssertEqual(row.whatToDo, "Export the table again with this version, and if the variant tracks of this bundle "
            + "total 25 GB or more, first import the variant file again to rebuild the ClinVar table in its database.",
                       "one sentence, as AffectedResultsTests.testTheTableIsWellFormed holds")
    }

    /// The chip, the Clinical profile (which writes the chip) and a typed `~athogenic` on a ClinVar significance key took the
    /// chip's match (`VariantDatabase+Cache.swift`, `likeCondition`). The CLNDN row of lane AFF1 shows beside it.
    func testTheChipOrATypedAthogenicRuleShowsTheRow() {
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic")), [clndnID, joinedID], "the chip alone")
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic,passOnly")), [clndnID, joinedID], "the Clinical profile")
        for text in ["CLNSIG~athogenic", "AF<0.01; CLNSIG~athogenic", "ClinVar_SIG ~ athogenic", "qual>=30 clinvar_sig~athogenic",
                     "clinvar~ATHOGENIC"] {
            XCTAssertEqual(shown(export(text: text)), [clndnID, joinedID], text)
        }
    }

    /// Any other `~` value compares the text as typed, so it is not this row's.
    func testATypedRuleWithAnotherValueOrNoClinvarRuleShowsNone() {
        XCTAssertEqual(shown(export(text: "CLNSIG~Pathogenic")), [clndnID], "a typed value compared as typed")
        XCTAssertEqual(shown(export(text: "CLNDN~athogenic")), [], "the disease name")
        XCTAssertEqual(shown(export(tokens: "passOnly")), [], "the PASS chip")
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic", tab: "annotations")), [], "an Annotations export")
    }

    func testTheJoinedValueRowHoldsFromTheConflictingRuleToItsFix() throws {
        let row = try row(joinedID)
        XCTAssertFalse(row.mayHold(build: 17185), "the build before e240a0eb5 kept a joined value")
        XCTAssertTrue(row.mayHold(build: 17186), "e240a0eb5")
        XCTAssertTrue(row.mayHold(build: 18288), "a candidate packaged before 5457ddd4b")
        XCTAssertFalse(row.mayHold(build: 18289), "5457ddd4b")
        // 17185, a candidate before e240a0eb5, kept a pure Conflicting value under the chip (lane AFF4B's chip row).
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic", app: "Lungfish 2026.11.24 (17185)")),
                       [clndnID, "VARIANT-CLINVAR-CHIP-COUNTS-CONFLICTING"])
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic", app: "Lungfish 2026.11.24 (17377)")), [clndnID, joinedID])
    }

    // MARK: - VARIANT-CALLED-HIGH-IMPACT-RAW-INFO

    func testTheRawHighImpactRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row(rawID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["variantTableExportRawInfoHighImpact"])
        XCTAssertEqual(row.firstBuild, 313, "546c4ead9 added biologicalHighImpactRawInfoSQL")
        XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27")
        XCTAssertEqual(row.fixCommit, "5457ddd4b")
        XCTAssertEqual(row.sentence, "If the variants behind this table came from variant calling or from a file imported "
            + "with Ultra Low Memory, as files of 5 GB or more are (2 GB on a Mac with 16 GB of memory or less), the version "
            + "that wrote it chose High impact variants by a text pattern, so the table may leave out variants such as "
            + "IMPACT=HIGH,LOW and may hold variants that name a severe change only in another field.")
        XCTAssertEqual(row.whatToDo, "Import the variant file or call the variants again with this version, which rebuilds "
            + "the High impact table in its database, then export the table again.")
    }

    /// The record keeps no import profile, so the row shows on every Variants export under the High impact chip and its
    /// sentence says "If". The strict High impact chip (`highImpact`) read the `_tok_hi` table, which is not this row's.
    func testTheHighImpactChipShowsTheRowUpToItsFix() throws {
        XCTAssertEqual(shown(export(tokens: "highImpactBiological")), [rawID])
        XCTAssertEqual(shown(export(tokens: "highImpactBiological,passOnly", app: "Lungfish 2026.11.21 (15190)")), [rawID])
        XCTAssertEqual(shown(export(tokens: "highImpact")), [], "the strict High impact chip")
        XCTAssertEqual(shown(export(tokens: "highImpactBiological", tab: "annotations")), [], "an Annotations export")
        let row = try row(rawID)
        XCTAssertTrue(row.mayHold(build: 18288), "a candidate packaged before 5457ddd4b")
        XCTAssertFalse(row.mayHold(build: 18289), "5457ddd4b")
    }

    // MARK: - VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR and VARS2 F2

    func testTheLargeSetRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row(largeID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["variantTableExportLargeSetFilterDropped"])
        XCTAssertEqual(row.firstBuild, 313, "546c4ead9 added materializedOnlyThreshold")
        XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27")
        XCTAssertEqual(row.fixCommit, "939fa4741", "939fa47413, which names each filter 25 GB turns off")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["939fa4741"], 18291, "git rev-list --count 939fa4741")
        XCTAssertEqual(row.sentence, "The variant tracks of this bundle total 25 GB or more, and the version that wrote this "
            + "table may have turned off a filter with no warning, such as the ClinVar filter of the Clinical profile, a typed "
            + "rule or an INFO value filter, so the table may hold variants that filter leaves out.")
        XCTAssertEqual(row.whatToDo, "Export the table again with this version, which names each filter it cannot run on "
            + "tracks this large and does not apply a profile it cannot run in full.")
    }

    /// The record lists the filters left after the drop, so the row reads the bundle: its variant databases total 25 GB or
    /// more, as the drawer sums them (`AnnotationTableDrawerView+Columns.swift`, `totalVariantDatabaseSizeBytes`).
    func testAnExportOfABundleOf25GBOrMoreShowsTheRow() throws {
        let large = try bundle(databaseBytes: [12_500_000_000, 12_500_000_000]).path
        XCTAssertEqual(shown(export(tokens: "passOnly", bundle: large)), [largeID], "the Clinical profile after the drop")
        XCTAssertEqual(shown(export(bundle: large)), [largeID], "a typed rule turned off, so no filter is left")
        XCTAssertEqual(shown(export(tokens: "clinvarPathogenic,passOnly", bundle: large)), [clndnID, joinedID, largeID])
        XCTAssertEqual(shown(export(tokens: "passOnly", bundle: large, app: "Lungfish 2026.11.24 (17377)")), [largeID])
        XCTAssertEqual(shown(export(tokens: "passOnly", bundle: large, tab: "annotations")), [], "an Annotations export")
        let row = try row(largeID)
        XCTAssertTrue(row.mayHold(build: 18290), "5457ddd4b refused the profile, and filters still went off with no words")
        XCTAssertFalse(row.mayHold(build: 18291), "939fa4741")
    }

    func testABundleUnder25GBOrOneThatIsGoneShowsNone() throws {
        let small = try bundle(databaseBytes: [24_999_999_999]).path
        XCTAssertEqual(shown(export(tokens: "passOnly", bundle: small)), [], "one byte under 25 GB")
        XCTAssertEqual(shown(export(tokens: "passOnly", bundle: root.appendingPathComponent("Gone.lungfishref").path)), [])
        XCTAssertEqual(shown(export(tokens: "passOnly")), [], "a bundle path that is not there")
    }
}
