// AffectedResults+CircularEnd.swift - The affected rows of a feature cut at a circular sequence's last base (C-CLIP-AFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults {
    /// The build of 51b7d6a96 (`git rev-list --count 51b7d6a96`). From it `lungfish import fasta --annotations x.bed` attaches the BED
    /// track with `createFromBED`, which clips no end, where an older build built the bundle with `NativeBundleBuilder`, which did.
    static let importFastaBEDAttachBuild = 9161

    /// Lane C-CLIP-AFF. Two rows for the results that builds up to Preview 2026.11.25 (18076) cut at a circular sequence's last base
    /// and said nothing. A record shows neither the topology nor the features, so each row is broad by kind and its first sentence
    /// carries the condition, as the review rulings word it. The table's one-sentence rule joins each ruling's sentences.
    static let circularEndRows: [AffectedResultRow] = [
        // C-CLIP review R2. Until C-CLIP (10d1139f3 with its review fold B1, build 18140) a GFF3 or BED end past a circular record's
        // length was cut at the last base, in a GFF3 or GTF track, and in a bundle built with a BED file (``builtABundleWithABEDFile(_:)``,
        // the kind of its own, since annotationBEDTrackOneLine names a BED track kept as one line). No build is measured as the first to
        // cut an end, so the first build is unsettled. The attach route kept the cut until C-CLIP-ROUTES (fcb7a89ea, build 18195), so
        // that commit is the row's fix. The words name one route, a new import from the GenBank record: attaching the file again adds
        // a track beside the cut one and holds only for a bundle that records its circularity (C-CLIP-AFF review R2).
        AffectedResultRow(
            backlogID: "GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED", kinds: [.annotationTrackImport, .annotationBEDBundleBuild],
            firstBuild: nil, lastBuild: 18076,
            sentence: "A GFF3 or BED file imported by an earlier build can hold a feature whose end runs past the end of a circular "
                + "sequence, such as a gene across the origin, and that build cut the feature at the sequence's last base and "
                + "said nothing, so its bases after the origin are missing from the annotation track and from every "
                + "extraction of it.",
            whatToDo: "If a feature in your file ran past the end, import the sequence again from its GenBank record with the file, "
                + "and if none did, nothing changed.",
            fixCommit: "fcb7a89ea"
        ),
        // C-GENEIOUS-2 review Q6. Before lane C-GENEIOUS an inline sequence set was refused, so the bundles at risk come from packed lists.
        // The fix is the reader fix 9b808b7cc (build 18173), which lands with def42d53e. The first build is unsettled, as the row above.
        AffectedResultRow(
            backlogID: "GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE", kinds: [.geneiousReferenceImport], firstBuild: nil, lastBuild: 18076,
            sentence: "A Geneious export saved in packed form and imported by an earlier version can be missing part of a feature that "
                + "runs across the origin of a circular sequence, and that version cut the feature at the sequence's last base "
                + "and said nothing, so its bases after the origin are missing from the annotation track and from every "
                + "extraction of it.",
            whatToDo: "If a circular sequence in your export has such a feature, import the export again to get the bases back, and if "
                + "none has, nothing changed.",
            fixCommit: "9b808b7cc"
        ),
    ]

    /// Whether `envelope`, the record of a bundle build, lists a BED annotation file, so a build that cut an end at the record's last
    /// base (`NativeBundleBuilder.clipBEDCoordinates`) built its track. That is a `NativeBundleBuilder.build` record that lists a
    /// `.bed` file, and a `lungfish import fasta` record of a build before 51b7d6a96 whose command names one (``importFastaBEDAttachBuild``).
    /// An attached BED track (`lungfish annotation track import`) and an `import fasta` of a later build stored the end as it stood.
    static func builtABundleWithABEDFile(_ envelope: ProvenanceEnvelope) -> Bool {
        func isBED(_ path: String) -> Bool {
            var name = path.lowercased()
            if name.hasSuffix(".gz") { name.removeLast(3) }
            return URL(fileURLWithPath: name).pathExtension == "bed"
        }
        switch envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) {
        case RecordName.nativeBundleBuild:
            let inputs = envelope.files.filter { $0.role == .input } + envelope.steps.flatMap(\.inputs)
            return inputs.contains { isBED($0.path) }
        case RecordName.importFasta:
            guard let named = builds(of: envelope), named.upperBound < importFastaBEDAttachBuild else { return false }
            return envelope.argv.dropFirst().contains(where: isBED)
        default:
            return false
        }
    }
}
