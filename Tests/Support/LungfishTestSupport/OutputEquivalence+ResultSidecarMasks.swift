// OutputEquivalence+ResultSidecarMasks.swift - The run clocks of three result sidecars
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// OutputEquivalence+Masks.swift is over the size baseline and may not grow, so a mask added after it lives here, in
// an extension of the same enum. The mask is one reviewed entry of the Masks row of docs/contracts/CLI-EQUIVALENCE.md
// (ruling 1 of the review of lane 12.06 M1). It replaces the clock masks that the parity classes of the classifier
// result imports and of the CZ-ID import each kept for themselves.

import Foundation
import LungfishIO

extension OutputEquivalence.Masks {
    /// The run clocks of three result sidecars, each set to a placeholder where the document is one of them.
    ///
    /// - A classification result (`classification-result.json`): the top-level `runtime`, the seconds the pipeline
    ///   or conversion ran, becomes `<DURATION>`, and `savedAt`, the time the sidecar was saved, becomes
    ///   `<TIMESTAMP>`. The object holds the keys `config`, `reportPath`, `outputPath`, `runtime`, `toolVersion` and
    ///   `savedAt` and no key beyond those and the optional `brackenPath`, `profileOutcome`, `provenanceId`,
    ///   `fragmentComposition` and `readPairingContract`.
    /// - An EsViritu result (`esviritu-result.json`): the top-level `savedAt` alone becomes `<TIMESTAMP>`, and its
    ///   `runtime` is compared as written. The object holds `config`, `detectionPath`, `virusCount`, `runtime`,
    ///   `toolVersion` and `savedAt` and no key beyond those and the optional `assemblyPath`, `taxProfilePath`,
    ///   `coveragePath` and `provenanceId`.
    /// - An analysis folder's `analysis-metadata.json`: the top-level `created` alone becomes `<TIMESTAMP>`. The
    ///   object holds exactly `tool`, `isBatch` and `created`.
    ///
    /// The same keys in any other document, a key one level down, a document with another key or without a named
    /// one, and every other value of the three sidecars are compared as written.
    public static let resultSidecarClocks = OutputEquivalence.Mask(name: "resultSidecarClocks") { text, _ in
        rewritingJSON(text) { value, changed in maskResultSidecarClocks(in: value, changed: &changed) }
    }

    private static let classificationResultRequiredKeys: Set<String> = [
        "config", "reportPath", "outputPath", "runtime", "toolVersion", "savedAt",
    ]
    private static let classificationResultOptionalKeys: Set<String> = [
        "brackenPath", "profileOutcome", "provenanceId", "fragmentComposition", "readPairingContract",
    ]
    private static let esVirituResultRequiredKeys: Set<String> = [
        "config", "detectionPath", "virusCount", "runtime", "toolVersion", "savedAt",
    ]
    private static let esVirituResultOptionalKeys: Set<String> = [
        "assemblyPath", "taxProfilePath", "coveragePath", "provenanceId",
    ]
    private static let analysisMetadataKeys: Set<String> = ["tool", "isBatch", "created"]

    static func maskResultSidecarClocks(in value: Any, changed: inout Bool) -> Any {
        guard var object = value as? [String: Any] else { return value }
        let keys = Set(object.keys)
        if classificationResultRequiredKeys.isSubset(of: keys),
           keys.isSubset(of: classificationResultRequiredKeys.union(classificationResultOptionalKeys)) {
            object["runtime"] = "<DURATION>"
            object["savedAt"] = "<TIMESTAMP>"
        } else if esVirituResultRequiredKeys.isSubset(of: keys),
                  keys.isSubset(of: esVirituResultRequiredKeys.union(esVirituResultOptionalKeys)) {
            object["savedAt"] = "<TIMESTAMP>"
        } else if keys == analysisMetadataKeys {
            object["created"] = "<TIMESTAMP>"
        } else {
            return value
        }
        changed = true
        return object
    }
}

// MARK: - The RNA-seq result family (Mask M-7)

/// The four masks of Mask M-7 in `docs/contracts/CLI-EQUIVALENCE.md`, which `MaskPolicy.standard` applies to payload text. A
/// parity case of `rnaseq quant` or `import rnaseq` runs its sides at different seconds and in a stage folder each, so the
/// clock of the result record, the digest it states for a file compared on its own, salmon's clock and the stage folder's
/// UUID differ in every run. Each mask names its document, and every other value of it is compared as written.
extension OutputEquivalence.Masks {
    /// The second the command wrote its record, set to `<TIMESTAMP>` in the top-level `createdAt` of a `rnaseq-result.json`
    /// whose `kind` is `rnaseq-result`, and only when the value is an ISO 8601 date-time, with or without a fraction of a second.
    public static let rnaSeqResultCreatedAt = OutputEquivalence.Mask(name: "rnaSeqResultCreatedAt") { text, context in
        guard context.recordName == RNASeqResultManifest.filename else { return text }
        return rewritingJSON(text) { value, changed in
            guard var record = value as? [String: Any], record["kind"] as? String == RNASeqResultManifest.kindName,
                  let stamp = record["createdAt"] as? String, isDateTime(stamp)
            else { return value }
            record["createdAt"] = "<TIMESTAMP>"
            changed = true
            return record
        }
    }

    /// In a `rnaseq-result.json` of kind `rnaseq-result`, the `sha256` and `size` of each `sourceFiles` entry whose path names a
    /// file that both trees hold and that the comparison reads by content (`context.contentComparedPaths`, a `.json` file among
    /// them), set to `<CONTENT-SHA256>` and `<SIZE>`. The file itself is still compared on its own, so only the record's copy of
    /// its digest is hidden. A file compared by its bytes, such as `quant.sf`, keeps both values.
    public static let quantResultSourceDigests = OutputEquivalence.Mask(name: "quantResultSourceDigests") { text, context in
        guard context.recordName == RNASeqResultManifest.filename else { return text }
        let folder = context.recordFolder.isEmpty ? "" : context.recordFolder + "/"
        return rewritingJSON(text) { value, changed in
            guard var record = value as? [String: Any], record["kind"] as? String == RNASeqResultManifest.kindName,
                  var files = record["sourceFiles"] as? [[String: Any]]
            else { return value }
            for index in files.indices {
                guard let path = files[index]["path"] as? String, context.contentComparedPaths.contains(folder + path) else { continue }
                for (key, token) in [("sha256", "<CONTENT-SHA256>"), ("size", "<SIZE>")] where files[index][key] != nil {
                    files[index][key] = token
                    changed = true
                }
            }
            guard changed else { return value }
            record["sourceFiles"] = files
            return record
        }
    }

    /// The three clock keys of salmon's `aux_info/meta_info.json`, `start_time`, `end_time` and `total_time_seconds`, set to
    /// `<TIME>` where each is present. Every other key, such as the counts of fragments, and every other file are compared as written.
    public static let salmonRunClock = OutputEquivalence.Mask(name: "salmonRunClock") { text, context in
        guard context.recordName == "meta_info.json", context.recordFolder.hasSuffix("/aux_info") else { return text }
        return rewritingJSON(text) { value, changed in
            guard var meta = value as? [String: Any] else { return value }
            for key in ["start_time", "end_time", "total_time_seconds"] where meta[key] != nil {
                meta[key] = "<TIME>"
                changed = true
            }
            return meta
        }
    }

    /// The UUID of the run's stage folder, `.tmp/rnaseq-quant-<UUID>`, set to `<UUID>` in salmon's `cmd_info.json` and
    /// `lib_format_counts.json` under `source/`, which record the command line and the read files salmon ran on. A UUID that does
    /// not follow `rnaseq-quant-` and every other file stay as written.
    public static let quantStageFolder = OutputEquivalence.Mask(name: "quantStageFolder") { text, context in
        guard ["cmd_info.json", "lib_format_counts.json"].contains(context.recordName), context.recordFolder.contains("/source/")
        else { return text }
        let stage = try! NSRegularExpression(
            pattern: "(rnaseq-quant-)[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
        )
        return stage.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "$1<UUID>")
    }

    private static func isDateTime(_ text: String) -> Bool {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: text) != nil || fractional.date(from: text) != nil
    }
}
