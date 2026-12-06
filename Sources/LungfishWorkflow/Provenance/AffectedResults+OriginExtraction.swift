// AffectedResults+OriginExtraction.swift - The affected row of an extraction of a feature across the origin (C-TOPO-AFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension AffectedResults {
    /// Lane C-TOPO-AFF, ruling R-BIO Q-B4 and binds 6 and 7. Up to 18076 every extraction route read a feature of ascending
    /// parts, one at the first base and one at the last base of a circular record, as the box from its lowest to its highest
    /// base, or with Concatenate Exons as its parts in the stored order. A GFF3 or BED import stores the parts ascending with
    /// no location text, and the origin test needed a part that goes back. C-TOPO's 0d594e5cc reads two such parts across the
    /// origin and refuses three or more with words. No older route read the topology, so the first build is nil
    /// (``tookAFeatureAcrossTheOrigin(_:)``).
    static let originExtractionRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX", kinds: [.sequenceExtractionFeatureAcrossOrigin], firstBuild: nil,
            lastBuild: 18076,
            sentence: "If this result holds a feature that crosses the origin of a circular sequence, with its parts stored in "
                + "order from the first base to the last as a GFF3 or BED file keeps them, the version that made it took the "
                + "bases from the feature's lowest to its highest coordinate, or its parts in the wrong order, instead of "
                + "across the origin.",
            whatToDo: "Extract the feature again with this version, which reads it across the origin, or stops with words when "
                + "the file does not say which of three or more parts comes first.",
            fixCommit: "0d594e5cc"
        ),
    ]

    /// Whether an extraction record took a feature across the origin of a circular source as the box (R-BIO binds 6 and 7),
    /// when all of these hold:
    /// - it names a source bundle (``extractedFromASourceBundle(_:)``) and a feature (`--feature-name x`, or the app's one
    ///   word `--feature-name=x`);
    /// - its region word lists two or more parts `start-end`, whose starts do not go back in the listed order, the first
    ///   starting at base 1 and one ending at the last base of the source record;
    /// - that record, found by name and then by alias in the source bundle's manifest, reads circular through
    ///   `BundleManifest.isCircularRecord`.
    /// The region alone does not name the fault, since the same words read right on a linear record. A source that cannot be
    /// read shows no row. Parts that go back were read in order or refused with words, so they match nothing. The window's
    /// own route records no feature and no parts. It reads the source bundle's manifest, and its record store read only.
    public static func tookAFeatureAcrossTheOrigin(_ envelope: ProvenanceEnvelope) -> Bool {
        let argv = envelope.argv
        guard extractedFromASourceBundle(envelope), !extractionArgumentValues(of: ["--feature-name"], in: argv).isEmpty,
              let region = extractionRegionWord(argv), let colon = region.lastIndex(of: ":") else { return false }
        let chromosome = String(region[..<colon])
        var parts: [(start: Int, end: Int)] = []
        for word in region[region.index(after: colon)...].split(separator: ",", omittingEmptySubsequences: false) {
            let ends = word.split(separator: "-", omittingEmptySubsequences: false)
            guard ends.count == 2, let start = Int(ends[0]), let end = Int(ends[1]), start >= 1, start <= end else { return false }
            parts.append((start, end))
        }
        guard !chromosome.isEmpty, parts.count >= 2, parts[0].start == 1,
              zip(parts, parts.dropFirst()).allSatisfy({ $0.start <= $1.start }),
              let source = extractionSourceBundle(envelope),
              let manifest = try? BundleManifest.load(from: source),
              let chromosomes = manifest.genome?.chromosomes,
              let record = chromosomes.first(where: { $0.name == chromosome })
                ?? chromosomes.first(where: { $0.aliases.contains(chromosome) }),
              parts.contains(where: { Int64($0.end) == record.length }) else { return false }
        return manifest.isCircularRecord(named: record.name, inBundleAt: source)
    }

    /// The source bundle an extraction record names: its `source_bundle` option, a file or an absolute path, else the input
    /// word after `extract sequence` when it is an absolute path. Nil when neither names one, since a relative path cannot be
    /// read without the folder the command ran in.
    static func extractionSourceBundle(_ envelope: ProvenanceEnvelope) -> URL? {
        switch envelope.options.explicit["source_bundle"] ?? envelope.options.resolvedDefaults["source_bundle"] {
        case .file(let url)?: return url
        case .string(let path)? where path.hasPrefix("/"): return URL(fileURLWithPath: path)
        default: break
        }
        let argv = envelope.argv
        guard let at = zip(argv, argv.dropFirst()).enumerated().first(where: { $0.element == ("extract", "sequence") })?.offset,
              argv.count > at + 2, argv[at + 2].hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: argv[at + 2])
    }
}
