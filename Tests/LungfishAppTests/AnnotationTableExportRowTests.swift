// AnnotationTableExportRowTests.swift - The Operations row of the annotation table export
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Phase 2.12 lane 12.39, ARCH ruling 1.5 rule 3 and the ARCH ruling on 12.39 R1. `AnnotationTableDrawerView`'s
// `beginAnnotationTableExportOperation` begins an export row with no lock and a cancel callback, records the
// `bundle export-annotation-table` command the runner runs, and launches nothing when the row is refused. The
// collected rows reach the leaf in a selection file written before the row begins, and a row no database stores is
// refused before anything is written (R1 item 7).

import XCTest
@testable import LungfishApp
@testable import LungfishCLI
import LungfishCore
import LungfishIO
@testable import LungfishKit
import LungfishKitTestSupport
import LungfishOperations
import LungfishWorkflow

@MainActor
final class AnnotationTableExportRowTests: XCTestCase {
    private let leafInvocation = AnnotationTableExport.invocation(
        bundleURL: URL(fileURLWithPath: "/tmp/lane 12.39/Reference, one.lungfishref", isDirectory: true),
        tab: .variants,
        format: .tsv,
        selectionURL: URL(fileURLWithPath: "/tmp/lane 12.39/.lungfish-export-inputs/one/selection.json"),
        outputURL: URL(fileURLWithPath: "/tmp/lane 12.39/variants, all.tsv"),
        force: true
    )

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnnotationTableExportRow-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testTheRowRecordsTheLeafCommandItRuns() async throws {
        let reporter = RecordingOperationReporter()
        let begun = try XCTUnwrap(AnnotationTableDrawerView.beginAnnotationTableExportOperation(
            invocation: leafInvocation,
            rowCount: 2,
            runner: CLIViewerExportRunner(cliURLOverride: URL(fileURLWithPath: "/usr/bin/true")),
            reporter: reporter
        ) { _ in })
        _ = await begun.task.value

        let item = try XCTUnwrap(reporter.items.first)
        XCTAssertEqual(item.id, begun.operationID)
        XCTAssertEqual(item.operationType, .export)
        XCTAssertNil(item.targetBundleURL, "an export takes no bundle lock")
        XCTAssertEqual(item.additionalLockedBundleURLs, [])
        XCTAssertTrue(item.hasCancelCallback, "the row's cancel stops the leaf")
        XCTAssertEqual(item.title, "Export Variants Table")
        XCTAssertEqual(item.initialDetail, "Writing 2 rows to variants, all.tsv")

        let command = try RecordedCLICommand.parse(item.cliCommand, as: BundleExportAnnotationTableSubcommand.self)
        XCTAssertEqual(command.invocation(), leafInvocation, "the row records the arguments the runner runs")
        XCTAssertEqual(command.bundlePath, "/tmp/lane 12.39/Reference, one.lungfishref")
        XCTAssertEqual(command.tab.tab, .variants)
        XCTAssertEqual(command.format.format, .tsv)
        XCTAssertTrue(command.output.force)
        XCTAssertEqual(command.globalOptions.outputFormat, .json, "the runner reads the leaf's events")
    }

    func testARefusedRowLaunchesNothing() throws {
        let reporter = RecordingOperationReporter(lockHeldBy: "Another export")
        let begun = AnnotationTableDrawerView.beginAnnotationTableExportOperation(
            invocation: leafInvocation,
            rowCount: 1,
            runner: CLIViewerExportRunner(cliURLOverride: URL(fileURLWithPath: "/usr/bin/false")),
            reporter: reporter
        ) { _ in XCTFail("a refused row runs nothing, so nothing fails") }

        XCTAssertNil(begun)
        XCTAssertEqual(reporter.items.map(\.state), [.refused])
        let command = try RecordedCLICommand.parse(reporter.items.first?.cliCommand, as: BundleExportAnnotationTableSubcommand.self)
        XCTAssertEqual(command.invocation(), leafInvocation)
    }

    /// R1 items 1 to 3. The collected rows' identities in order, the sample tab's visible flags and display names,
    /// and the snapshot's scope and query go to a selection file in a new inputs folder beside the output.
    func testTheCollectedRowsGoToASelectionFileBeforeTheRow() throws {
        let rows = [
            AnnotationTableSampleRow(rowKey: "S2|b.vcf", name: "S2", sourceFile: "b.vcf", isVisible: false, metadata: [:]),
            AnnotationTableSampleRow(
                rowKey: "S1|a.vcf", name: "S1", sourceFile: "a.vcf", isVisible: true, metadata: [:], displayName: "First"
            ),
        ]
        let columns = [ScientificTableColumn(id: "SampleNameColumn", title: "Sample")]
        let snapshot = AnnotationTableExportSnapshot.captureSamples(
            rows, columns: columns, scope: .allMatching, sourceURLs: [], queryDescription: ["sort": "name:ascending"]
        )
        let bundle = folder.appendingPathComponent("Reference.lungfishref", isDirectory: true)
        let output = folder.appendingPathComponent("samples.csv")
        let invocation = try AnnotationTableDrawerView.annotationTableExportInvocation(
            snapshot: snapshot, bundleURL: bundle,
            tableSelection: AnnotationTableExportSelection(scope: "", columns: columns),
            editedValues: AnnotationTableDrawerView.sampleEditedValues(rows),
            format: .csv, outputURL: output
        )

        XCTAssertEqual(invocation.input, bundle.standardizedFileURL.path)
        XCTAssertEqual(invocation.tab, "samples")
        XCTAssertEqual(invocation.outputFormat, "csv")
        XCTAssertTrue(invocation.force, "the save panel confirmed a replace")
        let path = try XCTUnwrap(invocation.selection)
        XCTAssertTrue(path.hasPrefix(folder.standardizedFileURL.path + "/.lungfish-export-inputs/"), path)
        let selection = try ViewerExportSelection.read(from: URL(fileURLWithPath: path))
        XCTAssertEqual(selection.schemaVersion, 2)
        XCTAssertEqual(selection.identities, ["S2|b.vcf", "S1|a.vcf"])
        XCTAssertEqual(selection.editedValues, [
            "S2|b.vcf": ["visible": "false"],
            "S1|a.vcf": ["visible": "true", "displayName": "First"],
        ])
        XCTAssertEqual(selection.annotationTable?.scope, "allMatching")
        XCTAssertEqual(selection.annotationTable?.query, ["sort": "name:ascending"])
        XCTAssertEqual(selection.annotationTable?.columns, columns)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "the helper writes no output")
    }

    /// R1 item 7. A row with no database row id is refused under "Export Failed" with the ruling's words, before
    /// any file is written.
    func testARowNoDatabaseStoresIsRefusedBeforeAnythingIsWritten() throws {
        let row = AnnotationSearchResult(
            name: "unsaved", chromosome: "chr1", start: 1, end: 9, trackId: "genes", trackName: "Genes",
            type: "gene", strand: "+", attributes: nil, annotationRowId: nil
        )
        let columns = [ScientificTableColumn(id: "NameColumn", title: "Name")]
        let snapshot = AnnotationTableExportSnapshot.captureAnnotations(
            [row], columns: columns, scope: .selected, sourceURLs: [], queryDescription: [:]
        )
        XCTAssertThrowsError(try AnnotationTableDrawerView.annotationTableExportInvocation(
            snapshot: snapshot, bundleURL: folder.appendingPathComponent("Reference.lungfishref"),
            tableSelection: AnnotationTableExportSelection(scope: "", columns: columns), editedValues: [:],
            format: .tsv, outputURL: folder.appendingPathComponent("genes.tsv")
        )) { error in
            XCTAssertEqual(error as? AnnotationTableExportRowNotStored, AnnotationTableExportRowNotStored())
            XCTAssertEqual(
                error.localizedDescription,
                "This row is not stored in an annotation database, so it cannot be exported."
            )
        }
        let inputs = folder.appendingPathComponent(ViewerExportSelection.inputsFolderName)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inputs.path), "nothing is written before the refusal")
    }

    // MARK: - The words of a completed row (DRAWER-EXPORT-ROW-LEFTOUT-UNPINNED)

    /// The call site hands the row the tracks its index left out for the annotations tab, and none for another tab.
    func testOnlyTheAnnotationsTabNamesTheTracksTheIndexLeftOut() {
        let track = AnnotationDatabase.LeftOutTrack(id: "genes", name: "Genes")
        let annotations = AnnotationTableExport.Tab.annotations.rawValue
        XCTAssertEqual(
            AnnotationTableDrawerView.tableExportLeftOut(tab: annotations, indexLeftOut: [track]), [track],
            "the annotations tab reads the index, so it names the track the index left out"
        )
        XCTAssertEqual(AnnotationTableDrawerView.tableExportLeftOut(tab: annotations, indexLeftOut: nil), [])
        for other in [AnnotationTableExport.Tab.variants.rawValue, "samples"] {
            XCTAssertEqual(
                AnnotationTableDrawerView.tableExportLeftOut(tab: other, indexLeftOut: [track]), [],
                "the \(other) tab does not read the index, so it names no track"
            )
        }
        XCTAssertEqual(AnnotationTableDrawerView.tableExportLeftOut(tab: nil, indexLeftOut: [track]), [])
    }

    /// The row a completed export settles names each track the index left out, in the drawer's words. The leaf is a
    /// stand-in that writes the file and ends with the complete event, so the row settles as it does for the real leaf.
    /// With `leftOutTracks` dropped on the way to the row, its words are the bare "Exported 2 rows to genes.tsv".
    func testTheCompletedRowNamesEachLeftOutTrack() async throws {
        let track = AnnotationDatabase.LeftOutTrack(id: "genes", name: "Genes")
        let output = folder.appendingPathComponent("genes.tsv")
        let invocation = AnnotationTableExport.invocation(
            bundleURL: folder.appendingPathComponent("Reference.lungfishref", isDirectory: true),
            tab: .annotations,
            format: .tsv,
            selectionURL: folder.appendingPathComponent(".lungfish-export-inputs/one/selection.json"),
            outputURL: output,
            force: true
        )
        let begun = try XCTUnwrap(AnnotationTableDrawerView.beginAnnotationTableExportOperation(
            invocation: invocation,
            rowCount: 2,
            leftOutTracks: [track],
            runner: CLIViewerExportRunner(cliURLOverride: try standInLeaf(writing: output))
        ) { failure in XCTFail("the stand-in leaf completes, found \(failure.message)") })
        defer { OperationCenter.shared.clearItem(id: begun.operationID) }

        let outcome = await begun.task.value

        XCTAssertEqual(outcome, .completed(output))
        let row = try XCTUnwrap(OperationCenter.shared.items.first { $0.id == begun.operationID })
        XCTAssertEqual(row.state, .completed)
        let bare = "Exported 2 rows to genes.tsv"
        XCTAssertNotEqual(row.detail, bare, "the row names the track the index left out")
        XCTAssertEqual(row.detail, AnnotationDatabase.LeftOutWords.message(bare, leftOut: [track], notIn: "table"))
        XCTAssertTrue(row.detail.contains("Genes"), "the track is named, found \(row.detail)")
    }

    /// A stand-in leaf that writes `output` and ends with the complete event naming it.
    private func standInLeaf(writing output: URL) throws -> URL {
        let script = folder.appendingPathComponent("stand-in-leaf.sh")
        try Data("""
        #!/bin/sh
        printf 'a\\tb\\n' > "\(output.path)"
        printf '%s\\n' '{"event":"complete","outputs":["\(output.path)"],"progress":1,"schemaVersion":2}'
        exit 0
        """.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }
}
