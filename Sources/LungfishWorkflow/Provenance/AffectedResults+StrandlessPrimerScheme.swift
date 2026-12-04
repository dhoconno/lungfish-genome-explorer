// AffectedResults+StrandlessPrimerScheme.swift - The affected row of a trim or Viral Recon run from a strandless scheme
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension AffectedResults.RecordName {
    /// The root of the sidecar record `lungfish bam primer-trim`, which the app's primer trim runs, writes beside the
    /// trimmed BAM (`BAMPrimerTrimPipeline.swift:250`, `PrimerTrimProvenanceLoader`).
    public static let bamPrimerTrim = "lungfish bam primer-trim"
}

extension AffectedResults {
    /// Lane BEDS (PRIMER-BED-NO-STRAND-WRONG-TRIM, ruling PRB5-B, ARCH Q-A1). From the first BAM primer trim, 4bdbda699
    /// (1539), and Viral Recon's primer staging from be56a5d8e (1618), LGE gave iVar a scheme's BED file with no strand
    /// column as it was, so iVar matched primers whatever their direction, until lane BEDS's 81d4034d5. A trim names the
    /// kind when its scheme's BED file has a primer line with no strand (``trimmedWithAStrandlessScheme(_:)``), and a
    /// Viral Recon run when the copy it staged has one (``stagedAStrandlessPrimerBED(_:)``).
    static let strandlessPrimerSchemeRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "PRIMER-BED-NO-STRAND-WRONG-TRIM",
            kinds: [.bamPrimerTrimStrandlessScheme, .viralReconStrandlessPrimerBED], firstBuild: 1539, lastBuild: 15288,
            sentence: "This run's primer scheme has a BED file with no strand column (4 or 5 columns, like ARTIC's scheme.bed), "
                + "and the version that ran it cut real bases from some reads near primer sites, with no warning.",
            whatToDo: "Run the trim or Viral Recon again with this version.",
            fixCommit: "81d4034d5"
        ),
    ]

    /// Whether a primer trim record names a scheme whose BED file has a primer line with no strand: the bundle of its
    /// `primer_scheme` option when it still loads, and otherwise a BED file the record names. A file that cannot be read
    /// gives no, since the row cannot tell.
    static func trimmedWithAStrandlessScheme(_ envelope: ProvenanceEnvelope) -> Bool {
        if case .string(let path)? = envelope.options.explicit["primer_scheme"],
           let scheme = try? PrimerSchemeBundle.load(from: URL(fileURLWithPath: path)) {
            return PrimerSchemeResolver.bedLacksStrand(scheme.bedURL)
        }
        return envelope.files.contains {
            $0.path.hasSuffix(".bed") && PrimerSchemeResolver.bedLacksStrand(URL(fileURLWithPath: $0.path))
        }
    }

    /// Whether a Viral Recon record names as an input the primer BED file the run staged at `primers/primers.bed`
    /// (`ViralReconPrimerStager.swift:41`), and that copy has a primer line with no strand. A copy that is gone gives no.
    static func stagedAStrandlessPrimerBED(_ envelope: ProvenanceEnvelope) -> Bool {
        guard let staged = envelope.files.first(where: { $0.role == .input && $0.path.hasSuffix("/primers/primers.bed") }) else {
            return false
        }
        return PrimerSchemeResolver.bedLacksStrand(URL(fileURLWithPath: staged.path))
    }
}
