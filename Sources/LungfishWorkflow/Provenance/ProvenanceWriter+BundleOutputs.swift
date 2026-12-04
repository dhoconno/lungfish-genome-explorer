// ProvenanceWriter+BundleOutputs.swift - The outputs of a bundle that get a record of their own
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension ProvenanceWriter {
    struct BundleOutputEntry {
        let descriptor: ProvenanceFileDescriptor
        let relativePath: String
    }

    /// The outputs of `envelope` that sit inside the bundle, in the order the envelope lists them and
    /// each once. The bundle's roll-up cites them, and each gets a record of its own.
    ///
    /// A folder, a path outside the bundle and a path under `provenance/` are dropped. So is a file that
    /// the standard record rule keeps out of a bundle's outputs (plan decision V10 and Phase 2.7
    /// decision P6), which is a record file, the signature or key file of a record, or the app state
    /// file that the bundle's kind declares. A layout written now therefore holds no record of a
    /// record. Manifests and typed records stay, because recorded digests cite them. A kind with a
    /// frozen record format drops nothing, because the rule never applies to it. `bundleURL` is the
    /// bundle's final location, and its extension names the kind. The rule is
    /// ``BundleKindRegistry/excludesFromBundleOutputs(relativePath:inBundleAt:)``.
    ///
    /// There are two exceptions. When no output is left, `writeBundleLayout` rolls up the whole record,
    /// so a bundle whose only outputs inside it are dropped files still has a roll-up that cites them,
    /// as a record with no output inside the bundle does. And the pruning of the layout skips hidden
    /// files, so a hidden record that an earlier build wrote under `provenance/` can stay after a
    /// rewrite.
    ///
    /// A step's output that a later removal step of the record names by path is gone, so it gets no
    /// record, while a step after the removal that writes the path again keeps its record (contract
    /// 2.8 P1, `RECORDING-PROVENANCE.md:100`; REFERENCE-ROOT-WRITERS-REPLACE-RECORD). The match is by
    /// path alone, since earlier steps name older digests of a file that was edited before it went.
    func bundleOutputEntries(
        from envelope: ProvenanceEnvelope,
        relativeTo bundleURL: URL
    ) -> [BundleOutputEntry] {
        var removedLater: Set<String> = []
        var stepOutputs: [[ProvenanceFileDescriptor]] = []
        for step in envelope.steps.reversed() {
            stepOutputs.append(step.outputs.filter { output in
                Self.bundleRelativePath(for: output.path, relativeTo: bundleURL).map { !removedLater.contains($0) } ?? true
            })
            if step.resolvedOptions["operation"] == .string(RecordedRemovalStep.operation) {
                removedLater.formUnion(step.inputs.compactMap { Self.bundleRelativePath(for: $0.path, relativeTo: bundleURL) })
            }
        }
        let descriptors = stepOutputs.reversed().flatMap { $0 }
            + (envelope.output.map { [$0] } ?? [])
            + envelope.outputs
        var orderedKeys: [String] = []
        var entriesByKey: [String: BundleOutputEntry] = [:]
        var entries: [BundleOutputEntry] = []
        for descriptor in descriptors {
            guard let relativePath = Self.bundleRelativePath(for: descriptor.path, relativeTo: bundleURL),
                  !BundleKindRegistry.excludesFromBundleOutputs(relativePath: relativePath, inBundleAt: bundleURL),
                  !isDirectoryOutput(descriptor, relativePath: relativePath, bundleURL: bundleURL) else {
                continue
            }
            if entriesByKey[relativePath] == nil {
                orderedKeys.append(relativePath)
            }
            entriesByKey[relativePath] = BundleOutputEntry(descriptor: descriptor, relativePath: relativePath)
        }
        for key in orderedKeys {
            if let entry = entriesByKey[key] {
                entries.append(entry)
            }
        }
        return entries
    }

    func isDirectoryOutput(
        _ descriptor: ProvenanceFileDescriptor,
        relativePath: String,
        bundleURL: URL
    ) -> Bool {
        let outputURL = descriptor.path.hasPrefix("/")
            ? URL(fileURLWithPath: descriptor.path)
            : bundleURL.appendingPathComponent(relativePath)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: outputURL.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    static func bundleRelativePath(for path: String, relativeTo bundleURL: URL) -> String? {
        if path.hasPrefix("/") {
            let bundleComponents = bundleURL.standardizedFileURL.pathComponents
            let outputComponents = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
            guard outputComponents.starts(with: bundleComponents),
                  outputComponents.count > bundleComponents.count else {
                return nil
            }
            let relativeComponents = outputComponents.dropFirst(bundleComponents.count)
            guard relativeComponents.first != Self.bundleProvenanceDirectoryName else {
                return nil
            }
            return relativeComponents.joined(separator: "/")
        }

        let components = path
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." }
        guard !components.isEmpty,
              !components.contains(".."),
              components.first != Self.bundleProvenanceDirectoryName else {
            return nil
        }
        return components.joined(separator: "/")
    }

    static func bundleOutputSidecarURL(
        forRelativeOutputPath relativePath: String,
        inProvenanceDirectory provenanceDirectory: URL
    ) -> URL {
        var components = relativePath
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." }
        let filename = (components.popLast() ?? "output") + ".lungfish-provenance.json"
        var directory = provenanceDirectory
        for component in components {
            directory = directory.appendingPathComponent(component, isDirectory: true)
        }
        return directory.appendingPathComponent(filename)
    }
}
