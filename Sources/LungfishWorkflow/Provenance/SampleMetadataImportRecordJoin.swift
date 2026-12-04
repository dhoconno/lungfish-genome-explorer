// SampleMetadataImportRecordJoin.swift - A sample metadata import joins the record a result holds as a later step
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Moved whole from SampleMetadataBundleImportService (LungfishApp) so the app's import and `lungfish import metadata`
// join the record the same way (backlog zero lane X1-6, IMPORT-METADATA-CLI-OVERWRITES-RUN-RECORD).

import Foundation
import LungfishCore
import os.log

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
        copy.exitStatus = existing.exitStatus
    }
}

/// The record of an annotation import as steps of the record that stands at the root of the bundle (ANNOT-IMPORT-REPLACES-BUNDLE-RECORD).
/// That record says how the bundle was made, as an extraction, a GenBank download, an assembly or an earlier import. It keeps its root,
/// which is its name, command, options and build, and so what `AffectedResults.kind(of:)` reads, and its earlier steps. It gains the
/// steps of the import in their order, which are the steps of the source file's own record and then the import's, and the import's
/// files and outputs. The import's step depends on the record's last step, as a sample metadata import's does. A bundle with no
/// record gets the import's own. `standing` is read before the import writes anything at the root, since the rehydration of the
/// source file's record writes that record there first (`ProvenanceRehydrator.rehydrate`).
package func joiningTheStandingRecord(
    _ run: ProvenanceEnvelope, standing reading: ProvenanceEnvelopeReader.Reading?
) -> ProvenanceEnvelope {
    guard let reading else { return run }
    let existing = reading.envelope
    var steps = run.steps
    if let own = steps.indices.last {
        if let previous = existing.steps.last { steps[own].dependsOn = [previous.id] }
        if steps[own].runtimeIdentity == nil { steps[own].runtimeIdentity = run.runtimeIdentity }
    }
    return existing.with { copy in
        if reading.createdAtWasInvented { copy.createdAt = run.createdAt }
        copy.files = deduplicatedPreferringLast(existing.files + run.files)
        copy.outputs = deduplicatedPreferringLast(existing.outputs + run.outputs)
        copy.steps = existing.steps + steps
        copy.wallTimeSeconds = (existing.wallTimeSeconds ?? 0) + (run.wallTimeSeconds ?? 0)
        copy.exitStatus = existing.exitStatus
    }
}

/// The steps of `envelope`, each naming the build that ran it. A step that names no build ran in its record's, and a reader
/// gives it the build of the record that holds it, so a step that joins another record takes its own record's build with it
/// (ANNOT-JOIN-SOURCE-STEPS-WRONG-BUILD).
package func stepsNamingTheirBuild(of envelope: ProvenanceEnvelope) -> [ProvenanceStep] {
    envelope.steps.map { step in
        var named = step
        if named.runtimeIdentity == nil { named.runtimeIdentity = envelope.runtimeIdentity }
        return named
    }
}

extension ProvenanceWriter {
    /// The record that stands at the root of `bundleURL`, read before an edit writes anything, for
    /// `joiningTheStandingRecord(_:standing:)`. A bundle with no record reads nil. A record that is there but cannot be read
    /// is neither written over nor refused, since a refusal would stop every later edit of the bundle (RECORD-UNREADABLE-AT-EDIT).
    /// It moves to `.lungfish-provenance.unreadable-<yyyyMMdd'T'HHmmss'Z'>.json` in the bundle, at `kept`, the new record starts
    /// with the edit, and `warning` says so. An edit that then writes no record moves `kept` back.
    package static func readStandingRecord(
        inBundle bundleURL: URL
    ) throws -> (reading: ProvenanceEnvelopeReader.Reading?, kept: URL?, warning: String?) {
        let recordURL = bundleURL.appendingPathComponent(provenanceFilename)
        do {
            return (try ProvenanceEnvelopeReader.read(fromSidecar: recordURL), nil, nil)
        } catch {
            let stamp = DateFormatter()
            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.timeZone = TimeZone(identifier: "UTC")
            stamp.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            let keptName = "\(recordURL.deletingPathExtension().lastPathComponent).unreadable-\(stamp.string(from: Date())).json"
            let keptURL = bundleURL.appendingPathComponent(keptName)
            // Never replaces: a kept file is never written over.
            _ = try PortableRename.exclusive(recordURL, to: keptURL)
            // The reader's own reason goes to the log only, never into the words.
            Logger(subsystem: LogSubsystem.app, category: "ProvenanceWriter").warning(
                "Kept unreadable record as \(keptName, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            return (nil, keptURL, "LGE could not read this bundle's record file, so it kept it as \(keptName) "
                + "beside the new record, which starts with this edit.")
        }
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
