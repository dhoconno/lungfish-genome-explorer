// SampleMetadataImportRecordJoin.swift - A sample metadata import joins the record a result holds as a later step
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Moved whole from SampleMetadataBundleImportService (LungfishApp) so the app's import and `lungfish import metadata`
// join the record the same way (backlog zero lane X1-6, IMPORT-METADATA-CLI-OVERWRITES-RUN-RECORD).

import Foundation

/// The import as a step of the record that stands in the bundle, built as the edit builds its own
/// (`SampleMetadataEditPersistenceService.persist`). It depends on the record's last step. The record keeps its name,
/// argv, options, exit status and earlier steps, and its files and outputs gain the import's. The import's own options
/// are the step's resolved options. A record that holds no date of its own was dated by the reader, with the date of
/// its file or with 1970, and that date is not written as a fact, so the joined record takes the date of the import.
package func appending(
    _ run: ProvenanceEnvelope,
    to reading: ProvenanceEnvelopeReader.Reading,
    startedAt: Date,
    endedAt: Date
) -> ProvenanceEnvelope {
    let existing = reading.envelope
    let inputs = run.files.filter { $0.role != .output }
    let step = ProvenanceStep(
        toolName: run.workflowName,
        toolVersion: WorkflowRun.currentAppVersion,
        argv: run.argv,
        durableReplayArgv: run.durableReplayArgv,
        reproducibleCommand: run.reproducibleCommand,
        resolvedOptions: run.options.resolvedDefaults
            .merging(run.options.defaults) { _, option in option }
            .merging(run.options.explicit) { _, option in option },
        runtimeIdentity: run.runtimeIdentity,
        inputs: inputs,
        outputs: run.outputs,
        exitStatus: 0,
        wallTimeSeconds: endedAt.timeIntervalSince(startedAt),
        dependsOn: existing.steps.last.map { [$0.id] } ?? [],
        startedAt: startedAt,
        completedAt: endedAt
    )
    return existing.with { copy in
        if reading.createdAtWasInvented {
            copy.createdAt = startedAt
        }
        copy.files = deduplicatedPreferringLast(existing.files + inputs + run.outputs)
        copy.outputs = deduplicatedPreferringLast(existing.outputs + run.outputs)
        copy.steps = existing.steps + [step]
        copy.wallTimeSeconds = (existing.wallTimeSeconds ?? 0) + (step.wallTimeSeconds ?? 0)
        copy.exitStatus = existing.exitStatus ?? 0
    }
}

package func deduplicatedPreferringLast(
    _ descriptors: [ProvenanceFileDescriptor]
) -> [ProvenanceFileDescriptor] {
    var seen = Set<String>()
    var result: [ProvenanceFileDescriptor] = []
    for descriptor in descriptors.reversed() {
        let key = "\(descriptor.role.rawValue)\u{1F}\(descriptor.path)"
        if seen.insert(key).inserted {
            result.append(descriptor)
        }
    }
    return result.reversed()
}
