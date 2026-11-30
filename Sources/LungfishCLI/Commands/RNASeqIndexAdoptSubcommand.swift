// RNASeqIndexAdoptSubcommand.swift - `lungfish-cli rnaseq index-adopt` (Phase 5.3 lane EX-INDEX)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishPortable
import LungfishWorkflow

/// Records the STAR index that a run on a Linux machine built, from the run record that came home. The record holds the
/// set id, the key, the tool and each staged file's path, bytes and SHA-256, so a later plan pins the index by them.
struct RNASeqIndexAdoptSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "index-adopt",
        abstract: "Record the STAR index that a run on a Linux machine built",
        discussion: """
            Reads run-record.json in the result folder, which must read succeeded and name each index file as a staged output, \
            and writes the index record under the storage root: the set id, the key, the tool, and each file's staging path, \
            bytes and SHA-256, all from the run record and none from the plan. A later plan finds the record by set id and key. \
            The index files stay in the staging folder on the Linux machine, and nothing here copies one.
            """
    )

    @Argument(help: "The sample's folder of the plan, which holds plan.json, with the files the job returned copied beside it")
    var resultPath: String

    @Option(name: .customLong("set"), help: "The id of the reference set the index was built from, or the path of its folder")
    var setReference: String

    @Option(name: .customLong("staging-folder"), help: "The absolute path of the staging folder on the Linux machine, as the plan was written with")
    var stagingFolder: String

    @Option(name: .customLong("batch"), help: "The name of the plan folder, which names the batch in the staging folder")
    var batch: String

    @Option(name: .customLong("sample"), help: "The sample name of the job")
    var sample: String = STARIndexPlan.sampleName

    @Option(name: .customLong("tenx-filter"), help: "The 10x biotype list that index-plan named for a STARsolo index. LGE makes the GTF again from the set and checks its SHA-256")
    var tenxFilter: String?

    @Option(name: .customLong("storage-root"), help: "Managed storage root to write the record under (default: the configured location)")
    var storageRoot: String?

    @OptionGroup var globalOptions: GlobalOptions

    func run() async throws {
        do {
            let summary = try adopt()
            if globalOptions.outputFormat == .json {
                print(summary.json)
            } else if !globalOptions.quiet {
                summary.lines.forEach { print($0) }
            }
        } catch {
            FileHandle.standardError.write(Data("Error: \(CLIFailureWords.describe(error))\n".utf8))
            throw (error is CocoaError ? CLIExitCode.workflowError : CLIExitCode.inputError).exitCode
        }
    }

    /// Reads the run record, refuses what it does not show, and writes the index record through the one owner.
    func adopt() throws -> (lines: [String], json: String) {
        let list = try RNASeqIndexPlanSubcommand.tenxList(tenxFilter)
        guard stagingFolder.hasPrefix("/") else { throw STARIndexError("--staging-folder must be an absolute path.") }
        let result = URL(fileURLWithPath: resultPath, isDirectory: true).standardizedFileURL
        // The checks every adopt takes come first: the plan and the record decoded, the outcome, the plan's SHA-256, the
        // manifest pin, the site facts and the staging image (INDEX-ADOPT-RUNS-NO-SHARED-CHECKS).
        let data = try ExecutorRunAdoption.checkIndexRun(result)
        let setFolder = try RNASeqIndexPlanSubcommand.setFolder(for: setReference, storageRoot: storageRoot)
        let record = try STARIndexAdopt.adopt(
            runRecord: data, setFolder: setFolder, staging: ExecutorPlanStagingLayout(folder: stagingFolder, batch: batch),
            sample: sample, tenxFilter: list)
        let root = RNASeqIndexPlanSubcommand.storageRootURL(storageRoot)
        let store = STARIndexRecordStore(storageRoot: root)
        let written = try store.write(record, runRecord: data)
        let bytes = record.files.reduce(UInt64(0)) { $0 + $1.bytes }
        var lines = ["Adopted the STAR index \(record.key.folderName) of the set \(record.setID): \(record.files.count) files, "
                         + "\(bytes) bytes in the staging folder.", written.path]
        var facts: [String: Any] = [
            "setID": record.setID, "key": record.key.folderName, "record": written.path, "files": record.files.count, "bytes": bytes,
        ]
        if let filter = record.key.gtfFilter {
            lines.insert("Its GTF is the one the 10x filter rule \(filter.list) makes from derived/genes.gtf, SHA-256 \(filter.sha256), "
                + "with \(filter.genesLeftOut) gene\(filter.genesLeftOut == 1 ? "" : "s") left out.", at: 1)
            facts["tenxFilter"] = filter.list
            facts["genesLeftOut"] = filter.genesLeftOut
        }
        if let run = record.run {
            let copy = try store.runRecordURL(setID: record.setID, key: record.key.folderName)
            let build = STARIndexRecordStore.build(run)
            lines.append("The run record, SHA-256 \(run.runRecordSHA256), built by the executor \(build), is kept at \(copy.path).")
            facts["runRecordSHA256"] = run.runRecordSHA256
            facts["executorBuild"] = build
            facts["runRecordCopy"] = copy.path
        }
        let json = try JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys, .withoutEscapingSlashes])
        return (lines, String(decoding: json, as: UTF8.self))
    }
}
