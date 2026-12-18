// SPDX-License-Identifier: MIT
import Foundation
import LungfishCore
import LungfishIO

extension PangenomeReadMapping {
    func writeReceipt(clock: ProvenanceRunClock, started: Date, finished: Date, staging: URL, destination: URL,
                      command: [String], snapshots: [ProvenanceFileDescriptor], graphFile: URL,
                      index: PanGiraffeIndex, record: PanReadMappingRecord, indexed: Bool) throws {
        let argv = [CLICommandIdentity.executableName] + arguments
        let inputs = [ProvenanceFileDescriptor(path: graphFile.path, checksumSHA256: record.graphSHA256,
            fileSize: try ProvenanceFileHasher.fileSize(of: graphFile), role: .input)] + snapshots
        let names = ["alignments.gaf", "giraffe.log", "evidence.tsv", "mapping.json"] + (indexed ? ["pileup.bin"] : [])
        let outputs = try names.map { name in
            let file = staging.appendingPathComponent(name)
            return ProvenanceFileDescriptor(path: destination.appendingPathComponent(name).path,
                checksumSHA256: try Self.hash(file), fileSize: try ProvenanceFileHasher.fileSize(of: file), role: .output)
        }
        let explicit: [String: ParameterValue] = [
            "graph": .file(graph), "project": .file(project), "reads": .array(reads.map(ParameterValue.file)),
            "sample": .string(sample), "preset": .string(preset), "paired": .boolean(paired), "threads": .integer(threads)
        ]
        var resolved = explicit
        resolved["pairing"] = .string(record.pairing?.rawValue ?? "unknown")
        resolved["vgSHA256"] = .string(index.tool)
        resolved["indexReused"] = .boolean(index.reused)
        resolved["pileupIndexed"] = .boolean(indexed)
        resolved["indexManifestSHA256"] = .string(try Self.hash(index.manifest))
        resolved["graphSHA256"] = .string(record.graphSHA256)
        let runtime = ProvenanceRuntimeIdentity()
        let version = WorkflowRun.currentAppVersion
        var builder = ProvenanceRunBuilder(workflowName: "Map Reads to Pangenome", workflowVersion: "1",
                                           toolName: "lungfish-cli", toolVersion: version)
            .argv(argv).durableReplayArgv(argv)
            .options(explicit: explicit, defaults: [:], resolved: resolved).runtime(runtime)
        for input in inputs { builder = try builder.consumedInputSnapshot(input) }
        for output in outputs { builder = try builder.recordedOutputSnapshot(output) }
        let align = ProvenanceStep(
            toolName: "vg", toolVersion: record.vgVersion, argv: command, durableReplayArgv: argv,
            resolvedOptions: resolved, runtimeIdentity: runtime, inputs: inputs, outputs: Array(outputs.prefix(2)),
            exitStatus: 0, wallTimeSeconds: finished.timeIntervalSince(started), startedAt: started, completedAt: finished)
        let end = clock.now
        let evidence = ProvenanceStep(
            toolName: "lungfish-cli", toolVersion: version, argv: argv, durableReplayArgv: argv,
            resolvedOptions: resolved, runtimeIdentity: runtime, inputs: [inputs[0], outputs[0]], outputs: Array(outputs.dropFirst(2)),
            exitStatus: 0, wallTimeSeconds: end.timeIntervalSince(finished), startedAt: finished, completedAt: end)
        let envelope = try builder.step(align).step(evidence).complete(exitStatus: 0, startedAt: clock.startedAt, endedAt: end)
        try ProvenanceWriter().write(envelope, to: staging, bundleLayoutRoot: destination)
    }
}
