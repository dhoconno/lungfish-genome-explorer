// AffectedResults+PrimerRewriteCR.swift - The affected row of a BAM primer trim from a BED file with old Mac or Windows line ends
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension AffectedResults {
    /// Lane C-AFFTRACK, review PIV row B (PRIMER-REWRITE-CRLF-FIRST-LINE and PRIMER-BED-CR-IVAR). From the first BAM primer
    /// trim, 4bdbda699 (1539), iVar read a scheme's BED file with lone CR line ends as one primer on either route, and the
    /// column-1 rewrite of a trim whose alignment names the reference differently kept only the first line of a CRLF file,
    /// until lane CRLF2's d51dfe25c and lane PIV's 1199cbc64. The kind is named where the scheme's BED file still shows it
    /// (``trimmedWithACarriageReturnBED(_:)``), and a variant track called from such a trim carries the row
    /// (``rowsOfTheTrimBehind(_:bundle:)``).
    static let primerRewriteCRRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "BAM-PRIMER-TRIM-BED-CR", kinds: [.bamPrimerTrimPrimerBEDWithCR], firstBuild: 1539, lastBuild: 15288,
            sentence: "If this alignment, or the one these variants were called from, was trimmed with a primer scheme whose BED "
                + "file was saved with old Mac line ends, or saved on Windows and written for another name of the alignment's "
                + "reference, the version that trimmed it had iVar trim only the first primer and leave the others on the reads.",
            whatToDo: "If so, run the primer trim again with this version, then call the variants again from the new alignment.",
            fixCommit: "1199cbc64"
        ),
        // L6 fix review BIO SF2 (PRIMER-BED-CR-IVAR on the command path). The row of the staged copy (VIRALRECON-PRIMER-BED-CR,
        // ``sweep20261128Rows``) ends at 15288, but `lungfish workflow run nf-core/viralrecon` gave iVar a caller's BED with
        // lone CR ends as it was until the L6 second fix round's d1909560f (18581). Its record names the caller's file, so
        // ``stagedAPrimerBEDWithACarriageReturn(_:)`` reads any primer BED input for a lone CR, and the row keeps to such a
        // record (``isRuledOut(_:by:)``).
        AffectedResultRow(
            backlogID: "VIRALRECON-PRIMER-BED-CR-CLI", kinds: [.viralReconPrimerBEDWithCR], firstBuild: 15289, lastBuild: 18532,
            sentence: "This run's primer BED file has old Mac line ends, and the lungfish command that ran it gave the file to "
                + "iVar as it was, so iVar trimmed only the first primer and left the others on the reads, with no warning.",
            whatToDo: "Run Viral Recon again with this version.",
            fixCommit: "d1909560f"
        ),
    ]

    /// Whether a Viral Recon record names a primer BED input that holds a CR byte no LF byte follows, which iVar reads as
    /// one primer (PRIMER-BED-CR-IVAR). A CRLF file is read line by line, and a file that is gone gives no.
    static func namedAPrimerBEDWithALoneCarriageReturn(_ envelope: ProvenanceEnvelope) -> Bool {
        envelope.files.contains {
            $0.role == .input && ($0.format == .bed || $0.path.hasSuffix(".bed"))
                && PrimerSchemeResolver.hasLoneCarriageReturn(URL(fileURLWithPath: $0.path))
        }
    }

    /// The kinds of a BAM primer trim, whose rows a variant track called from the trimmed BAM carries.
    static let bamPrimerTrimKinds: Set<AffectedResultKind> = [
        .bamPrimerTrimStrandlessScheme, .bamPrimerTrimPrimerBEDWithCR, .bamPrimerTrimSeveralSequences,
    ]

    /// Whether a primer trim record names a scheme whose BED file iVar read wrongly: the BED file holds a CR byte that no LF
    /// byte follows, which iVar reads as one line on any route, or it holds a CR byte and the trim renamed the reference
    /// (``renamedTheReference(_:scheme:)``). The BED file is the one of the `primer_scheme` bundle. The BED file the record
    /// names, a `.reference` that is a deleted temp file whenever the resolver wrote a copy, is never read, and neither its
    /// role nor its path counts as a rewrite. A scheme whose BED file cannot be read gives no, since the row cannot tell.
    static func trimmedWithACarriageReturnBED(_ envelope: ProvenanceEnvelope) -> Bool {
        guard let path = recordedPath(envelope.options.explicit["primer_scheme"]) else { return false }
        let schemeURL = URL(fileURLWithPath: path)
        let scheme = try? PrimerSchemeBundle.load(from: schemeURL)
        let bedURL = scheme?.bedURL ?? schemeURL.appendingPathComponent("primers.bed")
        guard let bytes = try? [UInt8](Data(contentsOf: bedURL)), bytes.contains(0x0D) else { return false }
        let loneCR = bytes.indices.contains { bytes[$0] == 0x0D && ($0 + 1 == bytes.count || bytes[$0 + 1] != 0x0A) }
        return loneCR || scheme.map { renamedTheReference(envelope, scheme: $0) } == true
    }

    /// Whether the trim took the resolver's equivalent route, which rewrote column 1 of the BED file: the record's
    /// `target_reference`, the reference name of the BAM, is not the scheme's canonical accession
    /// (`PrimerSchemeResolver.resolve`). A record with no `target_reference`, as builds before da2e78671 (1757) wrote, gives no.
    static func renamedTheReference(_ envelope: ProvenanceEnvelope, scheme: PrimerSchemeBundle) -> Bool {
        guard let target = recordedPath(envelope.options.explicit["target_reference"]), !target.isEmpty else { return false }
        return target != scheme.manifest.canonicalAccession
    }

    /// The rows of the primer trim that made the BAM a `lungfish variants call` record read (``trimRecordBehind(_:bundle:)``),
    /// each held against the builds of the trim's record, since the calls keep the reads the trim left. Empty for any other
    /// record and for a BAM no affected trim made.
    public static func rowsOfTheTrimBehind(_ envelope: ProvenanceEnvelope, bundle: URL? = nil) -> [AffectedResultRow] {
        guard envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) == RecordName.variantsCall,
              let trim = trimRecordBehind(envelope, bundle: bundle),
              let kind = kind(of: trim), bamPrimerTrimKinds.contains(kind) else { return [] }
        return rows(for: trim, kind: kind)
    }

    /// The record `lungfish bam primer-trim` wrote beside the BAM a variant call read: the BAM of the alignment track its
    /// `alignmentTrackID` names, in `bundle` and then in its recorded `bundlePath`, and then each BAM it names as an input.
    /// It reads the bundle's manifest and the sidecar beside each BAM (`PrimerTrimProvenanceLoader.sidecarURL(forBAMAt:)`).
    static func trimRecordBehind(_ envelope: ProvenanceEnvelope, bundle: URL?) -> ProvenanceEnvelope? {
        let options = envelope.options.explicit
        var bams: [URL] = []
        if let trackID = recordedPath(options["alignmentTrackID"]) {
            let bundles = [bundle, recordedPath(options["bundlePath"]).map { URL(fileURLWithPath: $0) }].compactMap { $0 }
            for bundleURL in bundles {
                guard let track = (try? BundleManifest.load(from: bundleURL))?.alignments.first(where: { $0.id == trackID }) else {
                    continue
                }
                let path = track.sourcePath
                bams.append(path.hasPrefix("/") ? URL(fileURLWithPath: path) : bundleURL.appendingPathComponent(path))
            }
        }
        let named = envelope.files + envelope.steps.flatMap(\.inputs)
        bams += named.filter { $0.role == .input && ($0.format == .bam || $0.path.hasSuffix(".bam")) }
            .map { URL(fileURLWithPath: $0.path) }
        for bam in bams {
            let sidecar = PrimerTrimProvenanceLoader.sidecarURL(forBAMAt: bam)
            guard FileManager.default.fileExists(atPath: sidecar.path),
                  let reading = (try? ProvenanceEnvelopeReader.read(fromSidecar: sidecar)) ?? nil else { continue }
            let trim = reading.envelope
            if trim.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) == RecordName.bamPrimerTrim { return trim }
        }
        return nil
    }

    /// The text of an option a record holds as a string or a file.
    private static func recordedPath(_ value: ParameterValue?) -> String? {
        switch value {
        case .string(let text)?: return text
        case .file(let url)?: return url.path
        default: return nil
        }
    }
}
