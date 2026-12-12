// AffectedResults+FeatureNamedLikeASequence.swift - The affected row of a whole sequence saved under a feature's name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension AffectedResults {
    /// The root name `lungfish extract contigs` writes (`ExtractContigsCommand.swift:175`).
    static let extractContigsRecordName = "lungfish extract contigs"

    /// EXTRACT-BUNDLE-FEATURE-NAMED-LIKE-SEQUENCE (BIO S1, lane EXTRACTBUNDLE2, SF1 of review EXTRACTBUNDLE). From 755ac803b
    /// (build 3727, 2026-08-05), Save as Bundle of the Extract Sequence dialog ran `extract contigs --contigs <source>
    /// --contig <the first word of each record's header>` whenever the viewer had one durable FASTA source. A feature's record
    /// starts with the feature's name, so on a loose FASTA document in a project, with a feature added by Add Annotation whose
    /// name began with the name of its sequence, the bundle held that whole sequence under the feature's name with no words.
    /// 98a379abc (lane bdb747778, build 18365) sends one feature to `extract sequence` of its region and several to the
    /// import of their records. The fix does not repair a bundle on open, since its bases were written whole. Every
    /// published release from 2026.8.1 (4192) holds the route, so the row holds from the route's own build.
    static let featureNamedLikeASequenceRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "EXTRACT-BUNDLE-FEATURE-NAMED-LIKE-SEQUENCE", kinds: [.contigsBundleNamedLikeASequence],
            firstBuild: 3727, lastBuild: 18228,
            sentence: "The version that made this bundle saved a whole sequence under a feature's name, with no warning, when "
                + "Save as Bundle was given a feature on a FASTA file and the feature's name began with the name of that "
                + "file's sequence.",
            whatToDo: "Make the bundle again from the feature with this version, unless it came from a whole sequence, whose "
                + "bases are right.",
            fixCommit: "98a379abc"
        ),
    ]

    /// Whether a `lungfish extract contigs` record built a bundle of one loose FASTA file, outside any reference bundle, under
    /// a name whose first word is one of the sequences it took, the record Save as Bundle of a feature wrote
    /// (EXTRACT-BUNDLE-FEATURE-NAMED-LIKE-SEQUENCE). It reads the argv, then the options the command records (`source`,
    /// `selectedContigs`, `bundle`, `bundleName`). A whole sequence saved under its own name writes the same record, which the
    /// row's words say. The genome FASTA of a reference bundle, which the navigator and the fixed route read for whole
    /// sequences only, and an assembly's `--assembly` input show no row.
    static func madeAWholeSequenceBundleUnderAFeaturesName(_ envelope: ProvenanceEnvelope) -> Bool {
        let argv = envelope.argv
        let options = envelope.options.explicit
        var built = argv.contains("--bundle")
        if case .boolean(let value)? = options["bundle"] { built = built || value }
        var sources = contigsArgumentValues(of: "--contigs", in: argv)
        if sources.isEmpty, !argv.contains("--assembly"), case .file(let url)? = options["source"] { sources = [url.path] }
        var selected = contigsArgumentValues(of: "--contig", in: argv)
        if selected.isEmpty, case .array(let values)? = options["selectedContigs"] {
            selected = values.compactMap { value in
                if case .string(let name) = value { return name }
                return nil
            }
        }
        var name = contigsArgumentValues(of: "--bundle-name", in: argv).first
        if name == nil, case .string(let recorded)? = options["bundleName"] { name = recorded }
        guard built, sources.count == 1, let source = sources.first,
              !URL(fileURLWithPath: source).pathComponents.contains(where: { $0.hasSuffix(".lungfishref") }),
              let firstWord = name?.split(whereSeparator: \.isWhitespace).first else { return false }
        return selected.contains(String(firstWord))
    }

    /// The values that follow `flag` in `argv`, as `flag value` or `flag=value`.
    private static func contigsArgumentValues(of flag: String, in argv: [String]) -> [String] {
        var values: [String] = []
        for (index, word) in argv.enumerated() {
            if word == flag, index + 1 < argv.count {
                values.append(argv[index + 1])
            } else if word.hasPrefix(flag + "=") {
                values.append(String(word.dropFirst(flag.count + 1)))
            }
        }
        return values
    }
}
