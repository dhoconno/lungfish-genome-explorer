// BundleBuildHelpers+EndPastSequence.swift - A feature past its sequence's end on the download and attach routes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

/// GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED on the routes lane C-CLIP left (C-CLIP review Backlog 2 and 3). A GenBank
/// download, a genome download and the attach route (`sequence attach-track`, the Import Center) follow the rule of the
/// import route: a feature whose end runs past a record the one topology reader reads as circular goes on across the
/// origin as two parts, and on any other record it keeps the cut and the bundle names it in one warning.
extension BundleBuildHelpers {

    /// The bundle's warnings for the features whose end ran past the end of their sequence and were cut there: the first
    /// five by name, with their sequence and type, then one that counts the rest (R-BIO item 3, UX 1). These are the
    /// warnings `NativeBundleBuilder` writes on the import route, so the Inspector shows one row per feature on each route.
    package static func endPastSequenceWarnings(_ features: [AnnotationDatabase.EndPastSequence]) -> [BundleWarning] {
        let code = "feature_end_past_sequence"
        var warnings = features.prefix(AnnotationDatabase.endPastSequenceNamedLimit).map { feature in
            BundleWarning(
                category: "annotation.import", code: code, message: AnnotationDatabase.endPastSequenceWords(feature),
                recordIdentifier: feature.sequence, featureType: feature.type
            )
        }
        if features.count > AnnotationDatabase.endPastSequenceNamedLimit {
            warnings.append(BundleWarning(
                category: "annotation.import", code: code,
                message: AnnotationDatabase.endPastSequenceMoreWords(features.count - AnnotationDatabase.endPastSequenceNamedLimit)
            ))
        }
        return warnings
    }

    /// A BED line whose end runs past its record's `chromSize`, moved across the origin as a BED12 block list when the
    /// record is `circular` and its parts have one reading there (``AnnotationDatabase/partsAcrossOrigin(_:length:)``),
    /// or nil, so the caller cuts it.
    static func bedLineAcrossOrigin(_ fields: [String], start: Int64, end: Int64, chromSize: Int64, circular: Bool) -> String? {
        let parts = fields.map { Substring($0) }
        guard circular, let across = AnnotationDatabase.partsAcrossOrigin(
            NativeBundleBuilder.bedIntervals(parts, start: Int(start), end: Int(end)), length: Int(chromSize)
        ) else { return nil }
        return NativeBundleBuilder.bedFields(parts, across: across).joined(separator: "\t")
    }

    /// A BED line cut at its record's end, named as `createFromBED` names its row, for the warning.
    static func bedEndPastSequence(_ fields: [String], start: Int64, end: Int64, chromSize: Int64) -> AnnotationDatabase.EndPastSequence {
        let type = fields.count > 12 ? fields[12] : "gene"
        let name = fields.count > 3 && !fields[3].isEmpty ? fields[3] : "\(type):\(fields[0]):\(start)-\(end)"
        return (name: name, type: type, sequence: fields[0], end: Int(end), length: Int(chromSize),
                basesLeftOut: Int(max(1, end - max(start, chromSize))))
    }

    /// The BED file the attach route imports. When no line ends past its record it is `bedURL` itself, so a file whose
    /// features all end inside imports as it always has. Otherwise it is a copy at `workingURL` with each such line
    /// moved across the origin of a record `isCircular` names or cut at the end of any other, and the lines cut. A name
    /// the bundle repeats is left out of the sizes, so its lines import as they stand, as before.
    static func attachableBED(
        _ bedURL: URL, workingURL: URL, chromosomeSizes: [(String, Int64)], isCircular: (String) -> Bool
    ) throws -> (url: URL, endsPast: [AnnotationDatabase.EndPastSequence]) {
        var counts: [String: Int] = [:]
        for (name, _) in chromosomeSizes { counts[name, default: 0] += 1 }
        let sizes = chromosomeSizes.filter { counts[$0.0] == 1 }
        let sizeMap = Dictionary(uniqueKeysWithValues: sizes)
        let text = try String(contentsOf: bedURL, encoding: .utf8)
        let runsPast = text.components(separatedBy: .newlines).contains { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard !line.hasPrefix("#"), fields.count >= 3, let size = sizeMap[String(fields[0])],
                  let end = Int64(fields[2]) else { return false }
            return end > size
        }
        guard runsPast else { return (bedURL, []) }
        try text.write(to: workingURL, atomically: true, encoding: .utf8)
        let endsPast = try clipBEDCoordinates(bedURL: workingURL, chromosomeSizes: sizes, isCircular: isCircular)
        return (workingURL, endsPast)
    }
}

extension BundleManifest {

    /// The manifest with `added` after its warnings and every other field as it is. The initializer takes every field
    /// the manifest keeps, as its `copy` does.
    func addingWarnings(_ added: [BundleWarning]) -> BundleManifest {
        BundleManifest(
            formatVersion: formatVersion, name: name, identifier: identifier, description: description,
            originBundlePath: originBundlePath, createdDate: createdDate, modifiedDate: modifiedDate, source: source,
            genome: genome, annotations: annotations, variants: variants, tracks: tracks, alignments: alignments,
            metadata: metadata, browserSummary: browserSummary, warnings: warnings + added, recordStore: recordStore
        )
    }
}
