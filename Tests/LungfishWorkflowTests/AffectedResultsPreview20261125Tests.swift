// AffectedResultsPreview20261125Tests.swift - Preview 2026.11.25 in the published releases of the Affected Results table
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF12. Preview 2026.11.25 was published on 2026-12-06 from e57eb791b, build 18076
/// (`git rev-list --count v2026.11.25`). Until `AffectedResults.publishedReleases` holds it, a record written by it names a
/// version with no build range, so the matcher reads the record as naming no build, and a record of a candidate packaged
/// under that version (17378 to 18075, never published) cannot show the rows its build lacks the fix of.
final class AffectedResultsPreview20261125Tests: XCTestCase {
    private let variantsRowID = "VARIANT-BAR-NEGATED-FILTER-TYPE"
    private let annotationsRowID = "ANNOTATION-BAR-DROPPED-RULE"

    /// A `bundle export-annotation-table` record of `tab` whose query holds `text`, written by `app`.
    private func export(_ text: String, tab: String, app: String) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish bundle export-annotation-table"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = ["lungfish-cli", "bundle", "export-annotation-table", "/p/b.lungfishref", "--tab", tab]
        envelope.options = ProvenanceOptions(
            explicit: ["tab": .string(tab), "outputFormat": .string("tsv")],
            resolvedDefaults: ["query": .array(["columnFilters=", "sort=database-default:ascending", "text=\(text)", "types=SNP"]
                .map(ParameterValue.string)), "rowCount": .integer(0)]
        )
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheReleaseIsPublishedAtBuild18076AndNamesTheBuildsBeforeIt() {
        XCTAssertTrue(AffectedResults.publishedReleases.contains(.init("2026.11.25", 18076)), "git rev-list --count v2026.11.25")
        // Lane F12 added Previews 2026.11.28 and 2026.12.1, whose trims its row holds, and the L6 fix round added
        // Preview 2026.12.2, whose command Viral Recon runs its two rows hold.
        XCTAssertEqual(AffectedResults.publishedReleases.last?.version, "2026.12.7", "the newest release")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.24"), 15289...17377, "Preview 2026.11.24 is unchanged")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.25"), 17378...18076, "Preview 2026.11.25")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.26"), 18077...18222, "Preview 2026.11.26")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.27"), 18223...18228, "Stable 2026.11.27")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.28"), 18229...18372, "Preview 2026.11.28")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.12.2"), 18408...18532, "Preview 2026.12.2")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.12.3"), 18533...18650)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.12.4"), 18651...18678)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.12.5"), 18679...18689)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.12.6"), 18690...18695)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.12.7"), 18696...18697)
        XCTAssertNil(AffectedResults.builds(ofVersion: "2026.12.8"), "newer than every published release")
    }

    /// The release's own build holds the fix of both rows of the export (Variants and Annotations), which show nothing on a
    /// record of 18076. Only the rows of lanes C-TOPO-AFF and C-CLIP-AFF, the ClinVar and ANIMAL rows of lane AFF1 and the
    /// variant alias row of lane AFF2, the three Variants filter rows of lane AFF3 and the two Fluidigm chimera rows and the
    /// auto mode row of lane AFF4 (bio-s1-2026-12-11), the trim row of lane F12, the command Viral Recon rows of the L6 fix
    /// round, the moved-source row of lane L8, the three Kraken2 selection rows and the two
    /// annotation rows for conflicting type filters and related feature selection have a fault open in that build.
    func testARecordOfPreview20261125ShowsNoRowWhoseFixIsInIt() {
        let variants = export("filter!=PASS", tab: "variants", app: "Lungfish 2026.11.25 (18076)")
        XCTAssertEqual(AffectedResults.builds(of: variants), 18076...18076)
        XCTAssertEqual(shown(variants), [], "82df74f91 is build 18063")
        let annotations = export("chr=NC_045512", tab: "annotations", app: "Lungfish 2026.11.25 (18076)")
        XCTAssertEqual(AffectedResults.builds(of: annotations), 18076...18076)
        XCTAssertEqual(shown(annotations), [], "2f92ac554 is build 18054")
        XCTAssertEqual(
            Set(AffectedResults.rows.filter { $0.mayHold(build: 18076) }.map(\.backlogID)),
            ["EXTRACT-BUNDLE-FEATURE-NAMED-LIKE-SEQUENCE",
             "GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE", "CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX",
             "GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED", "GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE",
             "VARIANT-CLINVAR-CLNDN-MATCH", "RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN", "EXTRACT-VARIANT-ZERO-CALL-ALIAS",
             "VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT", "VARIANT-CALLED-HIGH-IMPACT-RAW-INFO",
             "VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR", "FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE",
             "FLD-CHIMERA-HIGH-ERROR-ONE-READ-CALL", "FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE",
             "GFF3-EXPORT-CDS-PHASE-ACROSS-ORIGIN", "GFF3-EXPORT-NON-CDS-ACROSS-ORIGIN-ONE-LINE",
             "GFF3-MERGE-SPLICED-MRNA-KEEPS-INTRON", "GFF3-MERGE-MULTIBLOCK-ROW-ONE-PART",
             "BAM-PRIMER-TRIM-SEVERAL-SEQUENCES", "PRIMER-BED-NO-STRAND-CLI", "VIRALRECON-PRIMER-BED-CR-CLI",
             "FASTQ-MOVED-ROOT-OTHER-SAMPLE", "KRAKEN2-FILTERED-CHART-EXTRACTION", "KRAKEN2-FILTERED-RESULTS-EXTRACTION",
             "KRAKEN2-CELL-ACTION-EXTRACTION",
             "ANNOTATION-TYPE-INTERSECTION", "ANNOTATION-RELATED-SELECTION"],
            "only the faults fixed after 18076 (9edab6f36, b5c66d33b, ba05ea02b, 451e75617, 48beba0f1, 50596be36, "
                + "7bf49e7fa, 5457ddd4b, 939fa4741, 425da7ea8, 48d149990, 997e6b9f5, 70bb27822, 1ade284e8, d4311e339, "
                + "a92400996, 7b0aee9cd, f7550048c, d1909560f, 3f91ed5cb, 3c9d9927e, 9ef79fe34, 13cf02202, 5c816bad1 and c65fb660a) are open in 18076"
        )
    }

    /// A candidate packaged under 2026.11.25 before the fix is not the release, and lacks the fix.
    func testACandidateBetweenPreview20261124AndTheFixStillShowsTheRow() {
        let variants = export("filter!=PASS", tab: "variants", app: "Lungfish 2026.11.25 (17400)")
        XCTAssertEqual(AffectedResults.builds(of: variants), 17400...17400)
        XCTAssertEqual(shown(variants), [variantsRowID], "17400 lacks 82df74f91")
        let annotations = export("chr=NC_045512", tab: "annotations", app: "Lungfish 2026.11.25 (17400)")
        XCTAssertEqual(shown(annotations), [annotationsRowID], "17400 lacks 2f92ac554")
        let beforeVariantsFix = export("filter!=PASS", tab: "variants", app: "Lungfish 2026.11.25 (18062)")
        XCTAssertEqual(shown(beforeVariantsFix), [variantsRowID], "the build before 82df74f91")
        let fix = export("filter!=PASS", tab: "variants", app: "Lungfish 2026.11.25 (18063)")
        XCTAssertEqual(shown(fix), [], "82df74f91 is build 18063")
    }
}
