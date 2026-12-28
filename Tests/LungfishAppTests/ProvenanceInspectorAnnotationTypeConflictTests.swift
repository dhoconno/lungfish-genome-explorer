// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishWorkflow

@MainActor
final class ProvenanceInspectorAnnotationTypeConflictTests: XCTestCase {
    func testAffectedDocumentAndUnknownJSONReachTheInspector() async throws {
        for format in ["tsv", "csv", "json"] {
            let messages = try await warnings(format)
            let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "ANNOTATION-TYPE-INTERSECTION" }).words
            XCTAssertEqual(messages, [words], format)
        }
    }

    func testJSONAlsoShowsTheConflictBesideTheOlderEqualsKind() async throws {
        let messages = try await warnings("json", text: "Turn type=exon")
        let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "ANNOTATION-TYPE-INTERSECTION" }).words
        XCTAssertEqual(messages, [words])
    }

    func testSelectedWorkbookShowsTheConflictFromItsRecordedOutput() async throws {
        let messages = try await warnings("xlsx")
        let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "ANNOTATION-TYPE-INTERSECTION" }).words
        XCTAssertEqual(messages, [words])
    }

    func testVersionOneAppExportKeepsItsWarningWhenReencoded() async throws {
        let messages = try await warnings("tsv", workflow: "lungfish app annotation table export", text: "Turn type:exon")
        let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "ANNOTATION-TYPE-INTERSECTION" }).words
        XCTAssertEqual(messages, [words])
    }

    func testUnrelatedJSONWrongFormatAndOverlappingTypesShowNoWarning() async throws {
        let unrelated = try await warnings("json", workflow: "lungfish unrelated export")
        let mismatch = try await warnings("json", recordedFormat: "tsv")
        let overlap = try await warnings("json", buttons: "exon,gene")
        XCTAssertEqual(unrelated, [])
        XCTAssertEqual(mismatch, [])
        XCTAssertEqual(overlap, [])
    }

    func testRelatedSelectionNoticeOnDocumentsAndRecordedJSON() async throws {
        for ext in ["tsv", "csv", "json", "xlsx"] {
            let messages = try await warnings(ext, buttons: "exon,gene", multi: true)
            let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "ANNOTATION-RELATED-SELECTION" }).words
            XCTAssertEqual(messages, [words], ext)
        }
        let mismatch = try await warnings("json", recordedFormat: "tsv", multi: true)
        XCTAssertEqual(mismatch, [])
    }

    private func warnings(
        _ ext: String, workflow: String = "lungfish bundle export-annotation-table",
        recordedFormat: String? = nil, buttons: String = "gene", text: String = "type:exon", multi: Bool = false
    ) async throws -> [String] {
        let folder = try TestTempDirectory.make(prefix: "annotation-type-conflict")
        defer { TestTempDirectory.cleanup(folder) }
        let table = folder.appendingPathComponent("features.\(ext)")
        // A selected row from a drawer with multiple available types. The current
        // writer retains the row identity and query in the record, not the scope.
        let format = try XCTUnwrap(ScientificTableFormat(rawValue: ext))
        let bundle = folder.appendingPathComponent("source.lungfishref")
        let selection = folder.appendingPathComponent("selection.json")
        var rows = [AnnotationSearchResult(name: "Turn", chromosome: "chr1", start: 1, end: 4, trackId: "features",
                                           type: buttons == "gene" ? "gene" : "exon", annotationRowId: 7)]
        if multi {
            rows.append(.init(name: "Turn", chromosome: "chr1", start: 32, end: 38, trackId: "features",
                              type: "exon", annotationRowId: 8))
        }
        let snapshot = AnnotationTableExportSnapshot.captureAnnotations(
            rows,
            columns: [.init(id: "TypeColumn", title: "Type")], scope: .selected,
            sourceURLs: [bundle], queryDescription: [
                "text": text, "types": buttons, "allowedChromosomes": "all",
                "columnFilters": "", "sort": "database-default:ascending"
            ]
        )
        let report = try ScientificTableWriter.writeWithReport(snapshot.table, format: format, to: table)
        let invocation = AnnotationTableExport.invocation(
            bundleURL: bundle, tab: .annotations, format: format, selectionURL: selection, outputURL: table, force: false
        )
        var record = ProvenanceEnvelope.fixture(workflowName: workflow, argv: invocation.canonicalArgv())
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "2026.12.7")
        record.options = ProvenanceOptions(
            explicit: [
                "tab": .string("annotations"), "outputFormat": .string(recordedFormat ?? ext), "outputPath": .file(table)
            ],
            defaults: AnnotationTableExportSnapshot.recordDefaults, resolvedDefaults: snapshot.recordResolved(writerReport: report)
        )
        let output = try ProvenanceFileDescriptor.file(
            url: table, format: AnnotationTableExportSnapshot.provenanceFormat(format), role: .output
        )
        record.files = record.files.filter { $0.role != .output } + [output]
        record.output = output
        record.outputs = [output]
        record.steps[0].outputs = [output]
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: table)
        let legacy = workflow == "lungfish app annotation table export"
        var bytes = try ProvenanceJSON.encoder.encode(record)
        if legacy {
            // Synthetic envelope with the v1 aliases and the app writer's selected scope.
            // The current encoder always writes v2. Exercise the reader's exit-status fallback.
            let version = "Lungfish 2026.9.36 (4963)"
            let argv = ["Lungfish.app", "export-annotation-table", "--tab", "annotations",
                        "--scope", "selected", "--format", ext, "--output", table.path, "--source", bundle.path]
            var explicit = record.options.explicit
            explicit["scope"] = .string("selected")
            explicit["sourcePaths"] = .array([.file(bundle)])
            let old = ProvenanceEnvelope(
                workflowName: workflow, workflowVersion: version, toolName: "Lungfish.app", toolVersion: version,
                tool: .init(name: "Lungfish.app", version: version, kind: "gui"), argv: argv,
                options: .init(explicit: explicit, defaults: record.options.defaults, resolvedDefaults: record.options.resolvedDefaults),
                runtimeIdentity: .init(appVersion: version), files: [output], output: output, outputs: [output], exitStatus: 0
            )
            let json = try JSONSerialization.jsonObject(with: ProvenanceJSON.encoder.encode(old))
            var object = try XCTUnwrap(json as? [String: Any])
            object["schemaVersion"] = 1
            object["name"] = workflow
            object["appVersion"] = version
            object.removeValue(forKey: "status")
            bytes = try JSONSerialization.data(withJSONObject: object)
        }
        try bytes.write(to: sidecar)

        let (type, _) = SidebarProjectScanner.detectFileType(url: table)
        XCTAssertEqual(type, ext == "json" ? .unknown : .document)
        let model = ProvenanceInspectorViewModel()
        model.load(item: ProvenanceInspectableItem(
            url: table, sidebarType: type, contentMode: .preview, displayName: table.lastPathComponent
        ))
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(finished)
        let loaded = try XCTUnwrap(model.resolvedEnvelope)
        if format == .xlsx {
            let archive = try Data(contentsOf: table)
            XCTAssertEqual(snapshot.table.rows, multi ? [[.text("exon")], [.text("exon")]] : [[.text("gene")]])
            XCTAssertTrue(archive.starts(with: [0x50, 0x4b, 0x03, 0x04]))
            XCTAssertNotNil(archive.range(of: Data("xl/worksheets/sheet1.xml".utf8)))
            XCTAssertEqual(loaded.output?.format, .unknown)
            XCTAssertEqual(loaded.output?.checksumSHA256, output.checksumSHA256)
            XCTAssertEqual(loaded.options.resolvedDefaults["xlsxArchiveTool"], .string("/usr/bin/zip"))
            XCTAssertEqual(loaded.options.resolvedDefaults["rowIdentities"],
                           .array(multi ? [.string("features:7"), .string("features:8")] : [.string("features:7")]))
        }
        if legacy {
            let original = try ProvenanceEnvelopeReader.read(bytes)
            XCTAssertEqual(original.shape, .envelope)
            XCTAssertFalse(original.statusWasRecorded)
            XCTAssertEqual(loaded.schemaVersion, 1)
            XCTAssertEqual(loaded.status, .completed)
            XCTAssertEqual(loaded.options.explicit["scope"], .string("selected"))
            let current = try ProvenanceEnvelopeReader.decodeCanonical(ProvenanceJSON.encoder.encode(loaded))
            XCTAssertEqual(current.schemaVersion, ProvenanceEnvelope.currentSchemaVersion)
            let kind = try XCTUnwrap(AffectedResults.kind(of: current))
            XCTAssertEqual(AffectedResults.rows(for: current, kind: kind).map(\.backlogID), ["ANNOTATION-TYPE-INTERSECTION"])
            XCTAssertEqual(try Data(contentsOf: sidecar), bytes)
        }
        return model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message)
    }
}
