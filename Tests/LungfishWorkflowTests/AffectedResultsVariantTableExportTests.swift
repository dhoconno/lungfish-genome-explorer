// AffectedResultsVariantTableExportTests.swift - The affected row of a Variants table exported under misread bar text
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF11 row 2 (rulings BIOQ Q1 and BIOQ3 item 7), VARIANT-BAR-NEGATED-FILTER-TYPE and its class. Up to Preview
/// 2026.11.24 (17377) the Variants filter bar read some rules as their opposite or as a filter no variant meets, with no
/// words, and `bundle export-annotation-table` wrote the rows the table showed. The record keeps the bar text in its
/// resolved `query` as `text=`, so the row shows on an export of the Variants tab whose text holds such a rule.
///
/// The oracle is f7cfdf6c0 (Preview 2026.11.24, the row's lastBuild), read in `AnnotationTableDrawerView+Filtering.swift`
/// and `VariantSmartFilter.swift` at that commit. Each misread form names the commit that fixed it. Each read-right form
/// gives the line of f7cfdf6c0's `+Filtering.swift` (or of its `VariantSmartFilter.swift`, VSF) that read it as written.
final class AffectedResultsVariantTableExportTests: XCTestCase {
    private let rowID = "VARIANT-BAR-NEGATED-FILTER-TYPE"
    private let fixCommit = "82df74f91"

    /// A `bundle export-annotation-table` record of `tab` whose query holds `text`, written by `app`.
    private func export(_ text: String?, tab: String = "variants", app: String = "Lungfish 2026.11.24 (17377)") -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish bundle export-annotation-table"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = ["lungfish-cli", "bundle", "export-annotation-table", "/p/b.lungfishref", "--tab", tab]
        let query = ["columnFilters=", "sort=database-default:ascending"] + (text.map { ["text=\($0)"] } ?? []) + ["types=SNP"]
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

    private func row() throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
    }

    /// Texts f7cfdf6c0 read as their opposite, or as a filter no variant meets with no words, each with its fix.
    private let misread: [(text: String, fixedBy: String)] = [
        // W3A-19: a spaced operator after a key the bar reads was a name search of the words.
        ("type = SNP", "c88e3e683"), ("filter = PASS", "c88e3e683"), ("qual >= 30", "c88e3e683"), ("sc > 2", "c88e3e683"),
        ("DP > 5", "c88e3e683"),
        // VARBAR: FILTER and type with anything but =, and QUAL and sample count with !=, ~, ^=, $= or !~.
        ("filter!=PASS", "0dfbf9bc9"), ("type!=SNP", "0dfbf9bc9"), ("filter!=PASS; qual>=30", "0dfbf9bc9"),
        ("type!=SNP; qual>=30", "0dfbf9bc9"), ("qual!=30", "0dfbf9bc9"), ("DP>=10; qual!=30", "0dfbf9bc9"),
        ("sc~2", "0dfbf9bc9"), ("filter~Low", "0dfbf9bc9"),
        // VARBAR blocker 1: a location, gene list or name key with another operator, and !~, ^= or $=, after a `;`.
        ("chr!=7; qual>=30", "5a48443d5"), ("text!=rs1; qual>=30", "5a48443d5"), ("IMPACT!~LOW; qual>=30", "5a48443d5"),
        ("GENE^=BRCA; DP>10", "5a48443d5"), ("genes!=BRCA1; qual>=30", "5a48443d5"),
        // BIOQ3 Q1: variant_type= with no `;`.
        ("variant_type=SNP", "0c1cf0e0d"), ("VARIANT_TYPE=SNP", "0c1cf0e0d"),
        // BIOQ3 Q2: a colon key after a `;`.
        ("filter:PASS; qual>=30", "2343a141c"), ("type:SNP; qual>=30", "2343a141c"), ("chr:7; qual>=30", "2343a141c"),
        // BIOQ3 Q3: a spaced tilde.
        ("filter ~ PASS", "0e6c3ec68"), ("IMPACT ~ HIGH", "0e6c3ec68"),
        // VARBAR-2: one location or name rule with no `;`, and its refusals.
        ("chr=7", "ebcb7037f"), ("pos=100-200", "ebcb7037f"), ("region=chr1:1-100", "ebcb7037f"), ("text=rs1", "ebcb7037f"),
        ("id~rs", "ebcb7037f"), ("chr!=7", "ebcb7037f"), ("IMPACT!~LOW", "ebcb7037f"), ("GENE^=BRCA", "ebcb7037f"),
        ("DP$=5", "ebcb7037f"),
        // The matrix finds: a spaced location, gene list or colon clause.
        ("chr = 7", "7ff05cf82"), ("chr != 7", "7ff05cf82"), ("genes = BRCA1, TP53", "7ff05cf82"),
        ("pos = 100-200", "7ff05cf82"), ("filter : PASS", "7ff05cf82"), ("filter : PASS; qual>=30", "7ff05cf82"),
        // VARBAR-3 blocker 1: a spaced ID/Name rule, or an INFO key of the file's header, which no record names.
        ("text = rs123", "800936879"), ("name ~ rs1", "800936879"), ("MQRankSum > 0", "800936879"),
        // VARBAR4 (ruling BIOQ5): a colon on a key read only with =, a position as one number or a value parseRange cannot
        // read, an INFO value with > or < after its operator, a FILTER or type value that opens with !, and two rules with
        // only a space between them before a `;`.
        ("chromosome:7", "bc94df5b2"), ("region:chr1:1-100", "bc94df5b2"), ("text:rs1", "bc94df5b2"), ("qual:30", "bc94df5b2"),
        ("sc:2", "bc94df5b2"), ("name:rs1", "bc94df5b2"), ("id:rs1", "bc94df5b2"), ("quality:30", "bc94df5b2"),
        ("text : rs1", "bc94df5b2"), ("qual:30; DP>10", "bc94df5b2"), ("region:chr1:1-100; qual>=30", "bc94df5b2"),
        ("pos=100", "aa5b6c8a0"), ("pos=100; qual>=30", "aa5b6c8a0"), ("chr=7; pos=100", "aa5b6c8a0"),
        ("pos=1,000-2,000", "aa5b6c8a0"), ("pos:abc", "aa5b6c8a0"),
        ("HGVS=c.20A>T", "4a7cc9ef1"), ("HGVS=c.20A>T; qual>=30", "4a7cc9ef1"), ("HGVS~c.20A>T", "4a7cc9ef1"),
        ("HGVS=c.20A<T", "4a7cc9ef1"),
        ("filter=!PASS", "12ace1cd4"), ("filter=!PASS; qual>=30", "12ace1cd4"), ("type=!SNP", "12ace1cd4"),
        ("variant_type=!SNP; qual>=30", "12ace1cd4"), ("filter = !PASS", "12ace1cd4"),
        ("chr:7 pos:100-200; qual>=30", "73ba77362"), ("chr=7 pos=100-200; qual>=30", "73ba77362"),
        ("qual>=30; chr=7 pos=100-200", "73ba77362"),
        ("chr=7 qual>=30; DP>1", "43a614156"), ("chr=7 MQRankSum>0; qual>=30", "43a614156"),
        // Fix ANNBAR, the Variants twin of BIOQ6 item 10: an unread region dropped beside a rule f7cfdf6c0 applied.
        ("qual>=30; region=chr1:1,000-2,000", "aa9885bac"), ("type=SNP; region=chr1", "aa9885bac"),
        // Fix INDELPRESET (ruling BIOQ10 item 5): a type list naming Indel in any case, SNV in any case or SNP in another
        // case, which f7cfdf6c0 compared as written and no database stores, so those calls were dropped. The built-in
        // Indels Only preset writes the first two, with its Filter rule and without it, and the refusal words the third.
        ("type=Indel; filter=PASS", "82df74f91"), ("type=Indel", "82df74f91"), ("type=INDEL,MNP", "82df74f91"),
        ("type=indel", "82df74f91"), ("type:Indel", "82df74f91"), ("variant_type:indel", "82df74f91"),
        ("filter=PASS; type=SNP,INDEL", "82df74f91"), ("qual>=30; variant_type=SNP|indel", "82df74f91"),
        ("type=SNV", "82df74f91"), ("type=snp; filter=PASS", "82df74f91"),
    ]

    /// Texts f7cfdf6c0 read as written, each with the line that read it.
    private let readRight: [(text: String, readAt: String)] = [
        ("qual>=30", ":1630"), ("filter=PASS", ":1705"), ("type=SNP", ":1666"), ("chr:7 pos:100-200", ":1612, :1621"),
        ("NC_045512.2:g.100del", ":1729, a name search"), ("rs123", ":1729"), ("DP>=10; qual>=30", ":1529, :1581"),
        ("genes=BRCA1, TP53", ":1678-1692, the comma joins the next word"), ("rs1 <DEL>", ":1729, two name words"),
        ("Sample[A].GT=1/1", ":1715"), ("Sample[A].GT = 1/1", "VSF :174-185, joined after Sample["),
        ("Sample[A].DP > 5", "VSF :175"), ("count(Sample[*].GT=1/1)>=2", ":1715"),
        ("IMPACT=HIGH", ":1715"), ("IMPACT!=HIGH; DP>10", ":1583"), ("type:SNP", ":1666"), ("filter:PASS", ":1705"),
        ("variant_type:SNP", ":1666"), ("chr=7; qual>=30", ":1511"), ("text~rs1; qual>=30", ":1509"),
        ("BRCA1, TP53", ":2111, a gene list"), ("filter=PASS; type=SNP,INS,DEL", ":1561, :1572"), ("AF<0.05", ":1715"),
        ("BRCA1 TP53", ":1729"), ("type=DEL", ":1666"), ("type=MNP; filter=PASS", ":1572, :1561"),
    ]

    /// Texts both builds read alike, which a new export would read as before, so they are not this row's. An HGVS name is a
    /// name search alone and an INFO key `NM_000546.6:c.215C` after a `;` in both (BIOQ5 Q3, backlog S3).
    /// An unread region that is the only clause showed every row (S2, words and no row): `region=chr1;` and its comma form.
    private let readAlike = ["NM_000546.6:c.215C>G", "NM_000546.6:c.215C>G; qual>=30", "chr7:55249071; qual>=30", "Note: rs1",
                             "region=chr1;", "region=chr1:1,000-2,000;"]

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row()
        XCTAssertEqual(row.kinds.map(\.rawValue), ["variantTableExportNegatedRule"])
        XCTAssertNil(row.firstBuild, "the bar read these forms so from before any build a row names")
        XCTAssertEqual(row.lastBuild, 17377, "Preview 2026.11.24")
        XCTAssertEqual(row.fixCommit, fixCommit, "fix INDELPRESET, the last Variants bar fix, 82df74f91e27779777c06366fcc7a6ba01296085")
        XCTAssertEqual(AffectedResults.fixCommitBuilds[fixCommit], 18063, "git rev-list --count 82df74f91")
        XCTAssertEqual(row.sentence, "The version that wrote this table misread some filter rules, such as filter!=PASS or a "
            + "single Chromosome rule, as their opposite or as no rows, so the table may hold the wrong calls or none.")
        XCTAssertEqual(row.whatToDo, "Export the table again with this version.")
    }

    /// Review ANNBAR ruling R1. With no `;`, f7cfdf6c0's Variants bar had no region arm, so `region=chr1` became an INFO
    /// filter on a key `region` that no variant holds: 0 rows, no words (f7cfdf6c0 `+Filtering.swift:1700-1724`,
    /// `VariantDatabase+Query.swift:199-211`). aa9885bac reads it as the whole chromosome. A region clause alone after a
    /// `;` was dropped, so every row showed and the record is not this row's.
    func testABareRegionWithNoSemicolonIsMisreadAndARegionClauseAloneIsNot() {
        XCTAssertEqual(shown(export("region=chr1")), [rowID], "f7cfdf6c0 showed 0 rows for region=chr1 with no ;")
        XCTAssertEqual(shown(export("region=chr1;")), [], "a region clause alone after a ; showed every row")
    }

    /// The oracle table. Every misread text shows the row on an export of 17377, and no read-right text does.
    func testTheOracleTableOfF7cfdf6c0() {
        for (text, fixedBy) in misread {
            XCTAssertEqual(shown(export(text)), [rowID], "f7cfdf6c0 misread \(text), fixed by \(fixedBy)")
        }
        for (text, readAt) in readRight {
            XCTAssertEqual(shown(export(text)), [], "f7cfdf6c0 read \(text) right at \(readAt)")
        }
        for text in readAlike {
            XCTAssertEqual(shown(export(text)), [], "\(text) reads alike in both builds")
        }
    }

    /// The fix build shows none, and a candidate packaged before it does.
    func testTheFixBuildShowsNoneAndACandidateBeforeItShowsTheRow() throws {
        let row = try row()
        XCTAssertTrue(row.mayHold(build: 17377), "Preview 2026.11.24")
        XCTAssertTrue(row.mayHold(build: 18005), "a candidate packaged before 800936879")
        XCTAssertTrue(row.mayHold(build: 18024), "a candidate packaged before 73ba77362")
        XCTAssertTrue(row.mayHold(build: 18033), "a candidate packaged before 43a614156")
        XCTAssertTrue(row.mayHold(build: 18037), "a candidate packaged before aa9885bac")
        XCTAssertTrue(row.mayHold(build: 18038), "aa9885bac, a candidate packaged before 82df74f91")
        XCTAssertTrue(row.mayHold(build: 18062), "a candidate packaged before 82df74f91")
        XCTAssertFalse(row.mayHold(build: 18063), "82df74f91 is build 18063")
        XCTAssertEqual(shown(export("filter!=PASS", app: "Lungfish 2026.11.25 (18063)")), [], "the fix build")
        XCTAssertEqual(shown(export("type=Indel; filter=PASS", app: "Lungfish 2026.11.21 (15190)")), [rowID],
                       "the Indels Only preset in Stable 2026.11.21")
        XCTAssertEqual(shown(export("filter!=PASS", app: "Lungfish 2026.11.21 (15190)")), [rowID], "Stable 2026.11.21")
    }

    /// An empty text, an export with no text entry and an Annotations or Samples export show none.
    func testAnEmptyTextOrAnotherTabShowsNone() {
        XCTAssertEqual(shown(export("")), [], "an empty text")
        XCTAssertEqual(shown(export(nil)), [], "a query with no text entry")
        XCTAssertEqual(shown(export("filter!=PASS", tab: "annotations")), [], "an Annotations export")
        XCTAssertEqual(shown(export("chr=7", tab: "samples")), [], "a Samples export")
    }

    // MARK: - VARIANT-CLINVAR-CLNDN-MATCH (lane AFF1 item 2, review CLINVAR blocker 1)

    /// Up to Stable 2026.11.27 (18228) the ClinVar Pathogenic chip, and a bar rule on `CLNSIG`, `clinvar` or `clinvar_sig`,
    /// read `CLNDN`, the disease name, when the file had no significance key, so a disease name such as
    /// `Enteropathogenic_E._coli_infection` matched `%athogenic%`. 48beba0f1 (build 18249) reads significance keys only. The
    /// record keeps the chips as `tokens=` and the bar text as `text=` in its resolved `query`, and no INFO key of the source,
    /// so the row shows on any Variants export under such a chip or rule and its sentence says "If".
    private let clinvarRowID = "VARIANT-CLINVAR-CLNDN-MATCH"
    private let clinvarFix = "48beba0f1"

    /// A Variants export of `app` whose query holds the chips `tokens` and the bar text `text`.
    private func chipExport(tokens: String, text: String = "", tab: String = "variants", app: String = "Lungfish 2026.11.27 (18228)")
        -> ProvenanceEnvelope {
        var envelope = export(text, tab: tab, app: app)
        guard case .array(var query)? = envelope.options.resolvedDefaults["query"] else { return envelope }
        query.append(.string("tokens=\(tokens)"))
        envelope.options = ProvenanceOptions(explicit: envelope.options.explicit, resolvedDefaults: [
            "query": .array(query), "rowCount": .integer(0),
        ])
        return envelope
    }

    func testTheClinvarRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == clinvarRowID }, clinvarRowID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["variantTableExportClinvarDiseaseName"])
        XCTAssertNil(row.firstBuild, "CLNDN closed every ClinVar key list from the first")
        XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27")
        XCTAssertEqual(row.fixCommit, clinvarFix, "the landed fix 48beba0f146ea6a2eeb162856b67230d88e59a5f")
        XCTAssertEqual(AffectedResults.fixCommitBuilds[clinvarFix], 18249, "git rev-list --count 48beba0f1")
        XCTAssertEqual(row.sentence, "If the file behind this table named ClinVar diseases (CLNDN) but had no ClinVar "
            + "significance (CLNSIG), the version that wrote it took a variant whose disease name holds the letters "
            + "\"pathogenic\" as pathogenic, so the table may hold variants that are not pathogenic and may leave out variants "
            + "that are.")
        XCTAssertEqual(row.whatToDo, "Export the table again with this version, which offers no ClinVar Pathogenic filter for "
            + "such a file.")
    }

    func testAVariantsExportWithTheClinvarChipFromABuildBeforeTheFixShowsTheClinvarRow() {
        // From 17186 to 18228 the chip's whole-value Conflicting rule left out joined values too (lane AFF3).
        XCTAssertEqual(shown(chipExport(tokens: "clinvarPathogenic,passOnly")), [clinvarRowID, joinedRowID], "the Clinical profile")
        XCTAssertEqual(shown(chipExport(tokens: "clinvarPathogenic")), [clinvarRowID, joinedRowID], "the chip alone")
        // Up to 2026.11.23 (15288) the chip also kept a pure Conflicting value (lane AFF4B's chip row).
        XCTAssertEqual(shown(chipExport(tokens: "clinvarPathogenic", app: "Lungfish 2026.11.21 (15190)")),
                       [clinvarRowID, "VARIANT-CLINVAR-CHIP-COUNTS-CONFLICTING"])
    }

    func testAVariantsExportWithoutAClinvarRuleShowsNone() {
        XCTAssertEqual(shown(chipExport(tokens: "passOnly")), [], "the PASS chip")
        XCTAssertEqual(shown(chipExport(tokens: "")), [], "no chip")
        XCTAssertEqual(shown(chipExport(tokens: "clinvarPathogenicity")), [], "a name that only starts like the chip")
        XCTAssertEqual(shown(chipExport(tokens: "clinvarPathogenic", tab: "annotations")), [], "an Annotations export")
    }

    /// The row is read at the build, as the GFF3 rows are (`AffectedResultsAcrossOriginOrderTests`). A candidate packaged
    /// after 18228 is stamped 2026.11.28, a version newer than every published release, so its record names no build until
    /// that release is published (`AffectedResultsPreview20261125Tests`).
    func testTheClinvarRowStopsAtItsFixBuild() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == clinvarRowID }, clinvarRowID)
        XCTAssertTrue(row.mayHold(build: 18228), "Stable 2026.11.27")
        XCTAssertTrue(row.mayHold(build: 18248), "a candidate packaged before 48beba0f1")
        XCTAssertFalse(row.mayHold(build: 18249), "48beba0f1 is build 18249")
    }

    /// A typed `~athogenic` took the chip's match, so the joined-value row of lane AFF3 shows beside it. Any other value
    /// compared the text as typed.
    func testATypedClnsigRuleInTheBarMatches() {
        for text in ["CLNSIG~athogenic", "AF<0.01; CLNSIG~athogenic", "ClinVar_SIG ~ athogenic", "qual>=30 clinvar_sig~athogenic"] {
            XCTAssertEqual(shown(chipExport(tokens: "", text: text)), [clinvarRowID, joinedRowID], text)
        }
        XCTAssertEqual(shown(chipExport(tokens: "", text: "clinvar~Pathogenic")), [clinvarRowID], "a value compared as typed")
    }

    private let joinedRowID = "VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT"

    func testATypedClndnRuleDoesNotMatch() {
        for text in ["CLNDN~athogenic", "CLNSIG=Pathogenic", "AF<0.01", "CLNSIGCONF~athogenic"] {
            XCTAssertEqual(shown(chipExport(tokens: "", text: text)), [], text)
        }
    }

    /// One record names one kind, so the ClinVar kind of an export under misread bar text is a narrower kind beside it.
    func testAnExportUnderAMisreadRuleAndTheClinvarChipShowsBothRows() {
        let both = chipExport(tokens: "clinvarPathogenic", text: "filter!=PASS", app: "Lungfish 2026.11.24 (17377)")
        XCTAssertEqual(shown(both), [rowID, clinvarRowID, joinedRowID], "17377 had the whole-value Conflicting rule too")
    }
}
