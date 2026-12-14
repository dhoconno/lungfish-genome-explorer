// AffectedResults+BAMTrimSeveralSequences.swift - The affected row of a BAM primer trim over several sequences
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension AffectedResults {
    /// Lane F12 (KNOWN-ISSUES-BIO-2 items 1 and 4, REV-F10 B2). iVar matches primers to reads by position and ignores
    /// sequence names. From the first BAM primer trim, 4bdbda699 (1539), LGE gave iVar the whole BAM and the whole BED, so a
    /// trim whose scheme or BAM covered more than one sequence clipped reads with the primers of another sequence, with no
    /// warning. REV-F10 B2 refused a scheme of several sequences after Preview 2026.12.1 (18407), and lane F12's 7b0aee9cd
    /// refuses a BAM of several. A trim names the kind when its record shows either (``trimmedOverSeveralSequences(_:)``),
    /// and a variant track called from such a trim carries the row (``rowsOfTheTrimBehind(_:bundle:)``).
    static let bamTrimSeveralSequencesRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "BAM-PRIMER-TRIM-SEVERAL-SEQUENCES", kinds: [.bamPrimerTrimSeveralSequences], firstBuild: 1539,
            lastBuild: 18407,
            sentence: "If the primer scheme or the BAM covered more than one sequence, the trim of this alignment, or of the one "
                + "these variants were called from, clipped reads with the primers of another sequence.",
            whatToDo: "Redo the trim one sequence at a time, then call the variants again from the new alignments.",
            fixCommit: "7b0aee9cd"
        ),
    ]

    /// Whether a primer trim record shows a scheme or a BAM of more than one sequence (``trimmedWithASchemeOfSeveralSequences(_:)``,
    /// ``trimmedABAMOfSeveralSequences(_:)``). A file that cannot be read gives no, since the row cannot tell.
    static func trimmedOverSeveralSequences(_ envelope: ProvenanceEnvelope) -> Bool {
        trimmedWithASchemeOfSeveralSequences(envelope) || trimmedABAMOfSeveralSequences(envelope)
    }

    /// Whether the scheme of a primer trim names more than one sequence: the bundle of its `primer_scheme` option when it
    /// still loads, by its reference's contigs or its BED's column 1 as `PrimerSchemeResolver.resolve` reads them, and
    /// otherwise a BED file the record names.
    static func trimmedWithASchemeOfSeveralSequences(_ envelope: ProvenanceEnvelope) -> Bool {
        if let path = recordedText(envelope.options.explicit["primer_scheme"]),
           let scheme = try? PrimerSchemeBundle.load(from: URL(fileURLWithPath: path)) {
            return (scheme.manifest.referenceFasta?.contigs.count ?? 0) > 1 || bedNamesSeveralSequences(scheme.bedURL)
        }
        return envelope.files.contains { $0.path.hasSuffix(".bed") && bedNamesSeveralSequences(URL(fileURLWithPath: $0.path)) }
    }

    /// Whether the BAM of a primer trim lists more than one sequence: the BAI index beside each BAM the record names, the
    /// source and the trimmed one, whose header iVar copies, and each BAI index it names (``referenceCount(ofBAMIndexAt:)``).
    static func trimmedABAMOfSeveralSequences(_ envelope: ProvenanceEnvelope) -> Bool {
        let named = envelope.files.map(\.path)
            + ["source_bam", "output_bam"].compactMap { recordedText(envelope.options.explicit[$0]) }
        let indexes = Set(named.compactMap { path -> String? in
            if path.hasSuffix(".bai") { return path }
            return path.hasSuffix(".bam") ? path + ".bai" : nil
        })
        return indexes.contains { (referenceCount(ofBAMIndexAt: URL(fileURLWithPath: $0)) ?? 0) > 1 }
    }

    /// Whether the primer lines of the BED file at `url` name more than one sequence in column 1.
    static func bedNamesSeveralSequences(_ url: URL) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return PrimerSchemeResolver.primerSequenceNames(in: text).count > 1
    }

    /// The count of reference sequences of the BAI index at `url`, which is the count of @SQ lines of its BAM's header: the
    /// little-endian `n_ref` after the magic `BAI\1` (SAM/BAM format specification, section 5.2). Nil for a file that
    /// cannot be read or is no BAI index.
    static func referenceCount(ofBAMIndexAt url: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 8), head.count == 8,
              Array(head.prefix(4)) == Array("BAI\u{1}".utf8) else { return nil }
        let bytes = Array(head.suffix(4))
        let count = Int32(bitPattern: UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
        return Int(count)
    }

    /// The text of an option a record holds as a string or a file.
    private static func recordedText(_ value: ParameterValue?) -> String? {
        switch value {
        case .string(let text)?: return text
        case .file(let url)?: return url.path
        default: return nil
        }
    }
}
