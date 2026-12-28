// ProvenanceInspectorVariantTableExportAffectedTests.swift - An exported Variants table reads the kind its record names
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// VARIANT-BAR-NEGATED-FILTER-TYPE (lane AFF11 row 2). `bundle export-annotation-table` writes a loose table with its record
// beside it, and the sidebar gives a `.tsv` file the type `.document` (`FileTypeUtility.swift:60-61`,
// `SidebarItem.swift:274-275`), which shows a Quick Look preview and points the Inspector's provenance at the file
// (`MainSplitViewController+ContentDisplay.swift:91-95`). Each case drives `load(item:)` with the table and its sidecar on
// disk. Only the kind of a Variants export is read on a document, so no other record shows a row there it did not show.

import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishWorkflow

@MainActor
final class ProvenanceInspectorVariantTableExportAffectedTests: XCTestCase {
    private let rowID = "VARIANT-BAR-NEGATED-FILTER-TYPE"

    func testAVariantsTableExportedUnderAMisreadRuleShowsTheSentence() async throws {
        let table = try exportedTable(text: "filter!=PASS; qual>=30")
        let warnings = try await affectedWarnings(table)
        let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID).words
        XCTAssertEqual(warnings, [words], "the record names a Variants export of 17377 under filter!=PASS")
    }

    func testATableExportedUnderARuleReadRightOrAnotherRecordShowsNoRow() async throws {
        let rightTable = try exportedTable(text: "filter=PASS; qual>=30")
        let right = try await affectedWarnings(rightTable)
        XCTAssertEqual(right, [], "filter=PASS was read right")
        let annotationsTable = try exportedTable(text: "filter!=PASS", tab: "annotations")
        let annotations = try await affectedWarnings(annotationsTable)
        XCTAssertEqual(annotations, [], "an Annotations export")
        let item = ProvenanceInspectableItem(url: rightTable, sidebarType: .document, contentMode: .preview, displayName: "t.tsv")
        var demux = ProvenanceEnvelope.fixture(workflowName: "lungfish fastq demultiplex", argv: ["lungfish-cli", "fastq"])
        demux.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.24 (17377)")
        XCTAssertNil(ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: demux),
                     "a document reads the kind of a Variants export alone")
    }

    func testADocumentTakesTheKindOfAVariantsExport() throws {
        let table = try exportedTable(text: "chr=7")
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: table)))
        let item = ProvenanceInspectableItem(url: table, sidebarType: .document, contentMode: .preview, displayName: "t.tsv")
        XCTAssertEqual(ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope)?.rawValue,
                       "variantTableExportNegatedRule", "one Chromosome rule with no semicolon")
    }

    /// Fix ANNBAR (ANNOTATION-BAR-DROPPED-RULE). A loose Annotations table exported under a rule its bar misread takes the
    /// kind of its record, as a Variants table does.
    func testAnAnnotationsExportTakesTheKindOfADroppedRule() throws {
        let table = try exportedTable(text: "chr=NC_045512", tab: "annotations")
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: table)))
        let item = ProvenanceInspectableItem(url: table, sidebarType: .document, contentMode: .preview, displayName: "t.tsv")
        XCTAssertEqual(ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope)?.rawValue,
                       "annotationTableExportDroppedRule", "one Chromosome rule with no semicolon on the Annotations tab")
    }

    /// Review AFF11 SF1. The table writer writes XLSX too (`AnnotationTableExportSnapshot.swift:283-294`), so an `.xlsx`
    /// Variants export, with the sidebar type the sidebar gives the `xlsx` extension, takes the kind of its record.
    func testAnXLSXVariantsExportTakesTheKind() throws {
        let table = try exportedTable(text: "chr=7")
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: table)))
        let url = URL(fileURLWithPath: "/p/t.xlsx")
        let (sidebarType, _) = SidebarProjectScanner.detectFileType(url: url)
        let item = ProvenanceInspectableItem(url: url, sidebarType: sidebarType, contentMode: .preview, displayName: "t.xlsx")
        XCTAssertEqual(ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope),
                       .variantTableExportNegatedRule, "an xlsx export reads its record as a tsv export does")
    }

    /// Lane AFF1 item 2 (VARIANT-CLINVAR-CLNDN-MATCH, review CLINVAR blocker 1). A loose Variants table that Stable 2026.11.27
    /// exported with the ClinVar Pathogenic chip on takes the ClinVar kind of its record and shows its sentence. From 17186
    /// to 18228 the chip's whole-value Conflicting rule also left out a joined value such as Pathogenic|Conflicting_*, so
    /// the row of lane AFF3 (VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT) shows after it, in table order.
    func testAVariantsExportWithTheClinvarChipShowsTheClinvarSentence() async throws {
        let table = try exportedTable(text: "", tokens: "clinvarPathogenic,passOnly", app: "Lungfish 2026.11.27 (18228)")
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: table)))
        let item = ProvenanceInspectableItem(url: table, sidebarType: .document, contentMode: .preview, displayName: "t.tsv")
        XCTAssertEqual(ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope)?.rawValue,
                       "variantTableExportClinvarDiseaseName", "the Clinical profile's chips")
        let warnings = try await affectedWarnings(table)
        let words = try ["VARIANT-CLINVAR-CLNDN-MATCH", "VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT"].map { id in
            try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, id).words
        }
        XCTAssertEqual(warnings, words, "18228 is in both rows' spans")
    }

    /// A loose `variants.tsv` with, beside it, the record of a `bundle export-annotation-table` run of `tab` under the bar
    /// text `text` and the chips `tokens`, written by `app`, by default Preview 2026.11.24, which VARIANT-BAR-NEGATED-FILTER-TYPE
    /// holds.
    private func exportedTable(
        text: String, tab: String = "variants", tokens: String = "", app: String = "Lungfish 2026.11.24 (17377)"
    ) throws -> URL {
        let folder = try TestTempDirectory.make(prefix: "affected-variant-table")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let table = folder.appendingPathComponent("variants.tsv")
        try Data("Chromosome\tPosition\n7\t100\n".utf8).write(to: table)
        var envelope = ProvenanceEnvelope.fixture(
            workflowName: "lungfish bundle export-annotation-table",
            argv: ["lungfish-cli", "bundle", "export-annotation-table", "/p/b.lungfishref", "--tab", tab]
        )
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        let query = [ParameterValue.string("text=\(text)"), .string("types=SNP"), .string("tokens=\(tokens)")]
        envelope.options = ProvenanceOptions(
            explicit: ["tab": .string(tab), "outputFormat": .string("tsv")],
            resolvedDefaults: ["query": .array(query), "rowCount": .integer(1)]
        )
        // This test selects an actual file. Replace the fixture's placeholder digest at every output site.
        let output = try ProvenanceFileDescriptor.file(url: table, format: .text, role: .output)
        envelope.files = envelope.files.filter { $0.role != .output } + [output]
        envelope.output = output
        envelope.outputs = [output]
        envelope.steps[0].outputs = [output]
        try ProvenanceJSON.encoder.encode(envelope).write(to: ProvenanceRecorder.fileSidecarURL(for: table))
        return table
    }

    /// The Warnings under the title of an affected result that a lookup of the table as a document shows.
    private func affectedWarnings(_ table: URL) async throws -> [String] {
        let model = ProvenanceInspectorViewModel()
        model.load(item: ProvenanceInspectableItem(
            url: table, sidebarType: .document, contentMode: .preview, displayName: table.lastPathComponent
        ))
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(finished, "the lookup ends")
        XCTAssertNotNil(model.resolvedEnvelope, "the lookup found the sidecar beside the table")
        return model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message)
    }
}
