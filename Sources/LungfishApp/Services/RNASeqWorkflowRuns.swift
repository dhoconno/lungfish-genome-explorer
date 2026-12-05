// RNASeqWorkflowRuns.swift - The export and pseudobulk rows of the Workflow Operations dialog, run through lungfish-cli
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishKit
import LungfishRNASeqUI
import LungfishWorkflow

/// The words of the export pane that the golden help of `lungfish-cli rnaseq export` also states, so a test pins them to it.
enum RNASeqExportDefaults {
    /// The CLI's own default, shown in the pane before the person types.
    static let padjCutoff = 0.05
    /// The cutoff and `alpha` are one number (`docs/formats/rnaseq-bundle.md`, Design, cutoff and alpha).
    static let cutoffHelp = "The adjusted p-value cutoff, which is also alpha in DESeq2's results()"
    static let designHelp = "A column of samples.tsv that enters the model. Repeat it for more columns. Each --contrast names the factor it tests. "
        + "Each value of the column is its own level, so a number such as age is not fitted as a slope"
    static let contrastHelp = "FACTOR:NUMERATOR:DENOMINATOR, such as group:TB:HIV. Repeat it for more contrasts"
    static let lfcBarHelp = "A bar on the absolute log2 fold change. None by default"
    static let batchHelp = "The column of samples.tsv that names each sample's batch, for --batch-correction"
}

/// One `lungfish-cli rnaseq <leaf>` row. The dialog never writes a count. It builds this, runs the CLI on `argv` and shows what
/// the CLI wrote and said. `argv` is the one array that runs, shows in the Operations row and parses back through the real
/// subcommand.
struct RNASeqLeafRun {
    let title: String
    let detail: String
    let operationType: OperationType
    /// The results the leaf reads and that must not change mid-run (Rule 3 of `ADDING-AN-OPERATION.md`).
    let lockedBundleURLs: [URL]
    let subcommand: String
    let argv: [String]
    /// The folder the leaf writes. The leaf's `complete` line names it too, and wins.
    let outputURL: URL
    let completionDetail: String

    /// The shell-quoted command the Operations row shows, built from the argv that runs. The subcommand's words lead the argv,
    /// two for `rnaseq export` and three for `rnaseq cell-map import`.
    var cliCommand: String {
        OperationCenter.buildCLICommand(subcommand: subcommand, args: Array(argv.dropFirst(subcommand.split(separator: " ").count)))
    }
}

/// What the export pane asks for, in the words of `lungfish-cli rnaseq export`. The CLI does every check, so a refusal such as two
/// routes, a batch nested in a factor or fewer than 3 animals in a pseudobulk level comes back in the CLI's words on the row.
struct RNASeqExportRunRequest: Sendable, Equatable {
    enum BatchCorrection: String, CaseIterable, Sendable {
        case none
        case combatSeq = "combat-seq"
        case sva
    }

    var resultURLs: [URL]
    var outputURL: URL
    var sampleSheetURL: URL?
    /// `--design`, repeated. Each contrast names the factor it tests.
    var design: [String] = []
    /// `--contrast FACTOR:NUMERATOR:DENOMINATOR`, repeated.
    var contrasts: [String] = []
    var padjCutoff: Double = RNASeqExportDefaults.padjCutoff
    var lfcBar: Double?
    var batch: String?
    var batchCorrection: BatchCorrection = .none

    /// The argv after the binary name. Every setting that is not the CLI's default is named, and the cutoff always is, so the
    /// recorded command keeps its meaning if a default changes.
    var argv: [String] {
        var arguments = ["rnaseq", "export"] + resultURLs.map(\.path) + ["--output", outputURL.path]
        if let sampleSheetURL { arguments += ["--sample-sheet", sampleSheetURL.path] }
        for term in design { arguments += ["--design", term] }
        for words in contrasts { arguments += ["--contrast", words] }
        arguments += ["--padj-cutoff", "\(padjCutoff)"]
        if let lfcBar { arguments += ["--lfc-bar", "\(lfcBar)"] }
        if let batch { arguments += ["--batch", batch] }
        if batchCorrection != .none { arguments += ["--batch-correction", batchCorrection.rawValue] }
        arguments += ["--format", "json"]
        return arguments
    }

    var run: RNASeqLeafRun {
        let count = resultURLs.count
        let noun = count == 1 ? "result" : "results"
        return RNASeqLeafRun(
            title: "Export RNA-seq counts",
            detail: "Writing counts and scripts for \(count) \(noun) to \(outputURL.lastPathComponent)",
            operationType: .rnaSeqExport,
            lockedBundleURLs: resultURLs,
            subcommand: "rnaseq export",
            argv: argv,
            outputURL: outputURL,
            completionDetail: "Exported \(count) \(noun) to \(outputURL.lastPathComponent)")
    }
}

/// What the pseudobulk pane asks for, in the words of `lungfish-cli rnaseq pseudobulk`. A group under 10 cells is left out and the
/// CLI says so in a warning line, which the row shows as the CLI prints it.
struct RNASeqPseudobulkRunRequest: Sendable, Equatable {
    var resultURL: URL
    var labelsURL: URL
    /// The new `.lungfishrnaseq` folder. The CLI refuses a name that does not end in that extension.
    var outputURL: URL
    /// The selection of a cell map that Pseudobulk Selected Cells… filled the pane with, nil for a labels table the person chose.
    /// With it, `labelsURL` is the table `cell-map select` writes before the row's `begin`.
    var selection: RNASeqPseudobulkSelection?

    /// `--cell-map` sits between `--labels` and `--output`, as the CLI's own canonical command puts it.
    var argv: [String] {
        ["rnaseq", "pseudobulk", resultURL.path, "--labels", labelsURL.path]
            + (selection.map { ["--cell-map", $0.cellMapURL.path] } ?? [])
            + ["--output", outputURL.path, "--format", "json"]
    }

    var run: RNASeqLeafRun {
        RNASeqLeafRun(
            title: "Pseudobulk RNA-seq cells",
            detail: "Summing the cells of \(resultURL.lastPathComponent) by sample and label",
            operationType: .rnaSeqPseudobulk,
            lockedBundleURLs: [resultURL],
            subcommand: "rnaseq pseudobulk",
            argv: argv,
            outputURL: outputURL,
            completionDetail: "Wrote the pseudobulk result \(outputURL.lastPathComponent)")
    }
}

/// What the Import Embedding pane asks for, in the words of `lungfish-cli rnaseq cell-map import`. The CLI does every check, so a
/// refusal comes back in its words and the alert says which control of the pane turns on the flag that unlocks it. The pane has
/// no `--method` control, so the CLI names each embedding by its own default.
struct RNASeqCellMapImportRunRequest: Sendable, Equatable {
    /// `--barcode-suffix`. Nil is the CLI's default, which matches each barcode as given.
    enum BarcodeSuffix: String, CaseIterable, Sendable {
        case drop
        case add
    }

    var resultURL: URL
    /// LGE's table or 10x's projection.csv files, one `--coordinates` each.
    var coordinateURLs: [URL]
    /// 10x's clusters.csv files, one `--clusters` each.
    var clusterURLs: [URL] = []
    /// The columns of LGE's table that hold labels, one `--label-column` each.
    var labelColumns: [String] = []
    var barcodeSuffix: BarcodeSuffix?
    var skipBarcodesNotHeld = false
    var otherCounts = false
    var tool: String?
    var toolVersion: String?
    /// The new `.lungfishrnaseq` folder. The CLI refuses a name that does not end in that extension.
    var outputURL: URL

    /// The argv after the binary name, in the order of the CLI's own canonical command, so the record and the row agree.
    var argv: [String] {
        var arguments = ["rnaseq", "cell-map", "import", resultURL.path]
        for url in coordinateURLs { arguments += ["--coordinates", url.path] }
        for url in clusterURLs { arguments += ["--clusters", url.path] }
        for column in labelColumns { arguments += ["--label-column", column] }
        if let barcodeSuffix { arguments += ["--barcode-suffix", barcodeSuffix.rawValue] }
        if skipBarcodesNotHeld { arguments.append("--skip-barcodes-not-held") }
        if otherCounts { arguments.append("--other-counts") }
        if let tool { arguments += ["--tool", tool] }
        if let toolVersion { arguments += ["--tool-version", toolVersion] }
        arguments += ["--output", outputURL.path, "--format", "json"]
        return arguments
    }

    var stageLines: [String] {
        RNASeqCellMapImportWords.stageLines(coordinates: coordinateURLs, clusters: clusterURLs, result: resultURL, output: outputURL)
    }

    var run: RNASeqLeafRun {
        RNASeqLeafRun(
            title: RNASeqCellMapImportWords.title,
            detail: stageLines.first ?? "Reading \(resultURL.lastPathComponent)",
            operationType: .ingestion,
            lockedBundleURLs: [resultURL],
            subcommand: "rnaseq cell-map import",
            argv: argv,
            outputURL: outputURL,
            completionDetail: "Imported the embedding as \(outputURL.lastPathComponent)")
    }
}

/// What a launched row hands back, so a caller can wait for it.
struct RNASeqLeafLaunch {
    let operationID: UUID
    let task: Task<CLIViewerExportRunner.Outcome, Never>
}

/// Registers the row with `begin` and runs the leaf on `CLIViewerExportRunner`, the one runner every leaf that writes its output
/// and record in one transaction runs on (`ADDING-AN-OPERATION.md`, Recipe of a new CLI route). The runner shows the leaf's events
/// on the row through `OperationCenterCLIBridge`, so a `warning` log line such as the note of a group under 10 cells reads
/// as the CLI prints it and the row ends Completed with Warnings. A failure shows the leaf's `failed` message and nothing added.
/// A cancel sends the leaf SIGTERM, which rolls its stage back, so a cancelled run leaves no folder and no stage.
@MainActor
enum RNASeqLeafRoute {
    /// The cancel of a row that has nothing to stop. It is a named value and not an inline `{}` default, so the signature of
    /// `begin` holds no brace, and `scripts/ratchets/cli-parity-gaps.sh`, which reads a function body from the first brace after
    /// its name, finds the `begin` call in `begin` and takes it as a forwarder.
    static let ignoreCancel: @Sendable () -> Void = {}

    /// Registers the row. `launch` runs only when the row started, as Rule 1 of `ADDING-AN-OPERATION.md` requires.
    @discardableResult
    static func begin(
        _ run: RNASeqLeafRun,
        routeContext: OperationRouteContext? = nil,
        operations: any OperationReporting = OperationCenter.shared,
        onCancel: @escaping @Sendable () -> Void = RNASeqLeafRoute.ignoreCancel,
        launch: (UUID) -> Void
    ) -> OperationStartResult {
        let result = operations.begin(
            title: run.title,
            detail: run.detail,
            operationType: run.operationType,
            targetBundleURL: nil,
            additionalLockedBundleURLs: run.lockedBundleURLs,
            cliCommand: run.cliCommand,
            routeContext: routeContext,
            onCancel: onCancel
        )
        if case .started(let id) = result { launch(id) }
        return result
    }

    /// Begins the row and starts the leaf. It returns `nil` when `begin` refused the run, and then nothing launched.
    /// `environmentAdditions` is for a test, which names the leaf's hold variable there. No production caller passes any.
    @discardableResult
    static func launch(
        _ run: RNASeqLeafRun,
        routeContext: OperationRouteContext? = nil,
        operations: any OperationReporting = OperationCenter.shared,
        runner: CLIViewerExportRunner = CLIViewerExportRunner(),
        environmentAdditions: [String: String] = [:]
    ) -> RNASeqLeafLaunch? {
        var launched: RNASeqLeafLaunch?
        begin(run, routeContext: routeContext, operations: operations, onCancel: { runner.cancel() }) { id in
            let task = Task { @MainActor in
                await runner.run(
                    arguments: run.argv, outputURL: run.outputURL, operationID: id,
                    completionDetail: run.completionDetail, environmentAdditions: environmentAdditions)
            }
            launched = RNASeqLeafLaunch(operationID: id, task: task)
        }
        return launched
    }
}

// MARK: - Import Embedding

extension RNASeqLeafRoute {
    /// Begins the Import Embedding row, runs the leaf on `CLIViewerExportRunner` and opens the new result
    /// (`RNASeqCellMapImportRun.finish`). It returns `nil` when `begin` refused the run, and then nothing launched. The leaf
    /// shows its three stages as progress events. When it exits 0 the runner reads the new result off the main actor with `load`
    /// before it settles the row (`verify`), so the row reads Completed only for a result that loads and Failed with the load's
    /// words for one that does not. A refusal settles the row with the CLI's words.
    /// `load`, `open` and `report` are for a test, and no production caller passes any.
    @discardableResult
    static func launchImport(
        _ request: RNASeqCellMapImportRunRequest,
        routeContext: OperationRouteContext? = nil,
        operations: any OperationReporting = OperationCenter.shared,
        runner: CLIViewerExportRunner = CLIViewerExportRunner(),
        environmentAdditions: [String: String] = [:],
        load: @escaping @Sendable (URL) throws -> Void = RNASeqCellMapImportRun.loadResult,
        open: @escaping @MainActor (UUID) async -> Bool = RNASeqCellMapImportRun.openResult,
        report: @escaping @MainActor (String, String) -> Void = RNASeqCellMapImportRun.showAlert
    ) -> RNASeqCellMapImportLaunch? {
        let run = request.run
        var launched: RNASeqCellMapImportLaunch?
        begin(run, routeContext: routeContext, operations: operations, onCancel: { runner.cancel() }) { id in
            let task = Task { @MainActor in
                let outcome = await runner.run(
                    arguments: run.argv, outputURL: run.outputURL, operationID: id,
                    completionDetail: run.completionDetail, environmentAdditions: environmentAdditions,
                    verify: RNASeqCellMapImportRun.verification(load: load))
                return await RNASeqCellMapImportRun.finish(outcome, operationID: id, output: run.outputURL, open: open, report: report)
            }
            launched = RNASeqCellMapImportLaunch(operationID: id, task: task)
        }
        return launched
    }
}

// MARK: - Selections of a cell map (CM-SELECT-APP)

/// What `lungfish-cli rnaseq cell-map select` is asked for. The view hands over Float32 vertices or the names of labels, and the
/// polygon prints in Float32 shortest round-trip form, so the recorded command parses back to the vertices that ran.
struct RNASeqCellMapSelectRunRequest: Sendable, Equatable {
    var cellMapURL: URL
    var embedding: String
    var form: RNASeqCellMapSelect.Form
    /// The new table, outside every `.lungfishrnaseq` folder. The leaf refuses one that exists.
    var outputURL: URL
    /// The table is the first step of Pseudobulk Selected Cells…, so the row is named for that action.
    var servesPseudobulk = false

    var argv: [String] {
        var arguments = ["rnaseq", "cell-map", "select", cellMapURL.path, "--embedding", embedding]
        switch form {
        case .polygon(let vertices): arguments += ["--polygon", RNASeqCellMapSelect.polygonText(vertices)]
        case .labels(let set, let labels): arguments += ["--label-set", set] + labels.flatMap { ["--label", $0] }
        }
        return arguments + ["--output", outputURL.path, "--format", "json"]
    }

    var run: RNASeqLeafRun {
        RNASeqLeafRun(
            title: servesPseudobulk ? RNASeqCellMapSelectWords.pseudobulkTitle : RNASeqCellMapSelectWords.title,
            detail: "Selecting cells of \(cellMapURL.lastPathComponent) in \(embedding)" + (servesPseudobulk ? " to pseudobulk" : ""),
            operationType: .export,
            lockedBundleURLs: [cellMapURL],
            subcommand: "rnaseq cell-map select",
            argv: argv,
            outputURL: outputURL,
            completionDetail: servesPseudobulk ? "Selected the cells to pseudobulk" : "Wrote the selection table \(outputURL.lastPathComponent)")
    }
}

/// The selection Pseudobulk Selected Cells… fills the pseudobulk pane with. The pane shows it by name and count and never by a path.
struct RNASeqPseudobulkSelection: Sendable, Equatable {
    var cellMapURL: URL
    var cellMapName: String
    var embedding: String
    var form: RNASeqCellMapSelect.Form
    var count: Int
    var underTenWords: [String]

    var line: String { RNASeqEmbeddingSelectionWords.fromCellMap(count, cellMap: cellMapName) }

    init(_ request: RNASeqEmbeddingSelectionRequest) {
        cellMapURL = request.cellMapURL
        cellMapName = request.cellMapName
        embedding = request.embedding
        form = request.form
        count = request.count
        underTenWords = request.underTenWords
    }

    /// The table of one run, `<folder of the output>/.lungfish-cell-map-inputs/<UUID>/selection.tsv`, a new folder for each run
    /// (`docs/formats/rnaseq-cell-map.md`, Where the table lives).
    static func tableURL(besideOutput output: URL, id: UUID = UUID()) -> URL {
        output.deletingLastPathComponent()
            .appendingPathComponent(".lungfish-cell-map-inputs", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent("selection.tsv")
    }
}

/// How Pseudobulk Selected Cells… ended: the select row, then the pseudobulk row when the table was written.
struct RNASeqPseudobulkSelectionEnd: Equatable, Sendable {
    var select: CLIViewerExportRunner.Outcome
    var pseudobulkID: UUID?
    var pseudobulk: CLIViewerExportRunner.Outcome?
}

struct RNASeqPseudobulkSelectionLaunch {
    let selectID: UUID
    let task: Task<RNASeqPseudobulkSelectionEnd, Never>
}

extension RNASeqLeafRoute {
    /// Runs `cell-map select` on its own row. The runner checks the table off the main actor before it settles the row, so the row
    /// reads Completed only for a table that is there (`RNASeqCellMapSelectRun.tableCheck`). The app writes no byte of it.
    @discardableResult
    static func launchSelect(
        _ request: RNASeqCellMapSelectRunRequest,
        routeContext: OperationRouteContext? = nil,
        operations: any OperationReporting = OperationCenter.shared,
        runner: CLIViewerExportRunner = CLIViewerExportRunner(),
        environmentAdditions: [String: String] = [:]
    ) -> RNASeqLeafLaunch? {
        let run = request.run
        var launched: RNASeqLeafLaunch?
        begin(run, routeContext: routeContext, operations: operations, onCancel: { runner.cancel() }) { id in
            let task = Task { @MainActor in
                await runner.run(
                    arguments: run.argv, outputURL: run.outputURL, operationID: id, completionDetail: run.completionDetail,
                    environmentAdditions: environmentAdditions, verify: RNASeqCellMapSelectRun.tableCheck)
            }
            launched = RNASeqLeafLaunch(operationID: id, task: task)
        }
        return launched
    }

    /// Pseudobulk Selected Cells…. The select row writes the table in a new folder beside the output before the pseudobulk row's
    /// `begin`, and the pseudobulk row then runs `rnaseq pseudobulk <parent> --labels <table> --cell-map <cell map>`, the one
    /// command it records. A run that does not complete, a cancel among them, removes that folder, so it leaves no table and no
    /// folder. It throws when the folder cannot be made, so the window's alert gives the system's own words. When `begin` refuses
    /// the pseudobulk row after the select row ran, because the single-cell result is busy, the folder goes and `report` says so,
    /// since the select row has already read Completed. `makeRunner`, `selectEnvironment`, `pseudobulkEnvironment` and `report`
    /// are for a test, and no production caller passes any. `pseudobulkEnvironment` names the hold variable of the pseudobulk leaf.
    @discardableResult
    static func launchPseudobulkOfSelection(
        _ request: RNASeqPseudobulkRunRequest,
        routeContext: OperationRouteContext? = nil,
        operations: any OperationReporting = OperationCenter.shared,
        makeRunner: @escaping @MainActor () -> CLIViewerExportRunner = { CLIViewerExportRunner() },
        selectEnvironment: [String: String] = [:],
        pseudobulkEnvironment: [String: String] = [:],
        report: @escaping @MainActor (String, String) -> Void = RNASeqCellMapImportRun.showAlert
    ) throws -> RNASeqPseudobulkSelectionLaunch? {
        guard let selection = request.selection else { return nil }
        let folder = request.labelsURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let select = RNASeqCellMapSelectRunRequest(
            cellMapURL: selection.cellMapURL, embedding: selection.embedding, form: selection.form, outputURL: request.labelsURL,
            servesPseudobulk: true)
        guard let selecting = launchSelect(
            select, routeContext: routeContext, operations: operations, runner: makeRunner(), environmentAdditions: selectEnvironment)
        else {
            RNASeqCellMapSelectRun.removeInputs(folder)
            return nil
        }
        let task = Task { @MainActor () -> RNASeqPseudobulkSelectionEnd in
            let selected = await selecting.task.value
            guard case .completed = selected else {
                RNASeqCellMapSelectRun.removeInputs(folder)
                return RNASeqPseudobulkSelectionEnd(select: selected)
            }
            guard let summing = launch(
                request.run, routeContext: routeContext, operations: operations, runner: makeRunner(),
                environmentAdditions: pseudobulkEnvironment)
            else {
                RNASeqCellMapSelectRun.removeInputs(folder)
                report(RNASeqCellMapSelectWords.pseudobulkTitle, RNASeqCellMapSelectWords.pseudobulkBusy)
                return RNASeqPseudobulkSelectionEnd(select: selected)
            }
            let summed = await summing.task.value
            if case .completed = summed {} else { RNASeqCellMapSelectRun.removeInputs(folder) }
            return RNASeqPseudobulkSelectionEnd(select: selected, pseudobulkID: summing.operationID, pseudobulk: summed)
        }
        return RNASeqPseudobulkSelectionLaunch(selectID: selecting.operationID, task: task)
    }
}
