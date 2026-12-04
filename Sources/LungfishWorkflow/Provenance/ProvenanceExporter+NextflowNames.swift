// ProvenanceExporter+NextflowNames.swift - The refusal of a Nextflow export whose files share a name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Decision P6-1 (NEXTFLOW-EXPORT-SAME-NAME-OUTPUTS-COLLAPSE). A Nextflow export stages, publishes and wires every
// file by its name alone (`WorkflowExportGraph`). When one name stands for files in several folders, such as each
// sample's `samples/<sample>/clusters.fasta` in a full-length MHC genotyping run, the pipeline would use one of those
// files in place of the others. The export refuses such a run in words before it writes anything: the CLI asks
// `nextflowSharedNameRefusal` after the pin gate, and `exportNextflow` writes a pipeline that stops with the same
// words for a caller that skips the CLI. The words follow UX's template (P6-UX.md:48-56).

import Foundation

extension ProvenanceExporter {
    /// The words that refuse a Nextflow export of `envelope`, or none when the export may go ahead.
    ///
    /// It reads the plan and the graph `exportBundle` renders for the same arguments, so the check and the export
    /// read one graph. `--allow-unpinned` never waives it. A record with no replayable step gives no words, as its
    /// export writes the replay-unavailable script, and so does a retained-selection byte replay, which copies
    /// recorded bytes and stages nothing.
    public func nextflowSharedNameRefusal(
        for envelope: ProvenanceEnvelope,
        sourceSidecarURL: URL?,
        sourceRootURL: URL? = nil
    ) -> [String] {
        let source = scriptSource(envelope, sourceSidecarURL: sourceSidecarURL, sourceRootURL: sourceRootURL)
        var exporter = self
        exporter.replay = ProvenanceReplayArguments(envelope: source.expansion.envelope, recordURL: sourceSidecarURL)
        let plan = exporter.exportPlan(source.run)
        let replayable = plan.replayableSteps.flatMap(\.sourceSteps)
        if !replayable.isEmpty, replayable.allSatisfy(isRetainedSelectionReplay) {
            return []
        }
        return Self.nextflowSharedNameLines(WorkflowExportGraph(plan: plan))
    }

    /// The refusal for the names `graph` shares, or none. Each of the first three names gets a line with its count
    /// and a line with its steps. Two closing lines say why and what to export instead.
    static func nextflowSharedNameLines(_ graph: WorkflowExportGraph) -> [String] {
        let shared = graph.sharedNames
        guard !shared.isEmpty else { return [] }
        var lines: [String] = []
        for (offset, name) in shared.prefix(3).enumerated() {
            let files = "\(name.pathCount) files named \(name.filename), each in its own folder."
            lines.append(offset == 0
                ? "LGE did not write the Nextflow pipeline, because this run has \(files)"
                : "It also has \(files)")
            lines.append(sharedNameStepLine(name.steps))
        }
        let more = shared.count - 3
        if more == 1 {
            lines.append("1 more file name is shared the same way.")
        } else if more > 1 {
            lines.append("\(more) more file names are shared the same way.")
        }
        return lines + [
            "LGE's Nextflow export tells files apart by name alone, so it would mix these files up.",
            "Export the run as a shell script, Python script or Snakemake workflow instead, with --format shell, --format python or --format snakemake.",
        ]
    }

    /// `Step 1 (savont), step 2 (savont) and step 3 (minimap2) write or read them.`, naming at most four steps by
    /// their recorded numbers, the ones in the process names.
    private static func sharedNameStepLine(_ steps: [WorkflowExportGraph.Node]) -> String {
        var items = steps.prefix(4).map { "step \($0.index) (\($0.step.toolName))" }
        let more = steps.count - 4
        if more > 0 {
            items.append("\(more) more \(more == 1 ? "step" : "steps")")
        }
        let list = items.count > 1
            ? items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
            : items.joined()
        let verb = steps.count == 1 ? "writes or reads" : "write or read"
        return list.prefix(1).uppercased() + list.dropFirst() + " \(verb) them."
    }
}
