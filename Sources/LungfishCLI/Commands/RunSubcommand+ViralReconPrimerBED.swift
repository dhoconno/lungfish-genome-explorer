// RunSubcommand+ViralReconPrimerBED.swift - The command's check of the primer BED of a Viral Recon run
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishWorkflow

extension RunSubcommand {
    /// Refuses a local `primer_bed` that Viral Recon in Lungfish cannot use (``PrimerSchemeCapabilities``), with exit 3
    /// as a refused samplesheet row. A remote or gzip BED is left to the pipeline, which fetches and unpacks it.
    static func requireViralReconPrimerBED(params: [String: String]) throws {
        guard let value = params["primer_bed"], !value.isEmpty, !value.contains("://"),
              !value.lowercased().hasSuffix(".gz") else { return }
        let url = URL(fileURLWithPath: value).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { throw CLIError.inputFileNotFound(path: url.path) }
        // A run that names its own reference, `fasta` or a `genome` other than MN908947.3, is checked against that
        // reference by the pipeline's own contig check, and the refusal of another genome speaks of MN908947.3 only. A
        // primer with no strand and no direction in its name is refused whatever the reference (L6 review BIO SF1).
        func given(_ key: String) -> String? {
            params[key].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        let ownReference = given("fasta") != nil
            || given("genome").map { $0 != ViralReconReferenceCatalog.canonicalAccession } == true
        if let words = ViralReconPrimerSchemePolicy.runRefusal(primerBEDAt: url, ownReference: ownReference) {
            throw CLIError.validationFailed(errors: [words])
        }
    }
}
