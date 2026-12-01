// SampleFolderNaming.swift - The folder name of each sample of a batch
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The folder name of each sample of a batch whose folders a reader finds by the sample's name, as the TaxTriage read
/// layout and the Viral Recon result ingest find them. The pair moved here from the serial batch runner in 2.13 K1b
/// (ARCH 4), so the two features share one sanitizer, with every name it gives unchanged. The analysis run executor
/// names its unit folders with `AnalysesFolder.batchSampleDirectory(named:in:)`, which gives other names.
public enum SampleFolderNaming {
    public static func sanitizedDirectoryName(for sampleID: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let scalars = sampleID.unicodeScalars.map { scalar -> UnicodeScalar in
            allowed.contains(scalar) ? scalar : "_"
        }
        let candidate = String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in: CharacterSet(charactersIn: "._- "))
        if candidate.isEmpty || candidate == "." || candidate == ".." {
            return "sample"
        }
        return candidate
    }

    /// A sanitized directory name that no earlier sample in this batch took.
    ///
    /// Sanitization is lossy: "S 1" and "S_1" both collapse to "S_1". Without
    /// this the second sample writes into the first sample's directory and
    /// silently inherits its results, which attributes one sample's data to
    /// another. Every batch runner that lays out per-sample directories must
    /// use this, not `sanitizedDirectoryName` on its own.
    ///
    /// `usedNames` holds each name under its case-folded key, because the volumes that hold a project (APFS and ExFAT)
    /// ignore letter case: "Sample_1" and "sample_1" would be one folder, and the second sample would read the first
    /// one's results (trust session VR-SAME-NAME). A case-only repeat takes the next suffix, "sample_1-2". The name
    /// returned keeps its own case.
    public static func uniqueDirectoryName(
        for sampleID: String,
        usedNames: inout Set<String>
    ) -> String {
        let base = sanitizedDirectoryName(for: sampleID)
        var candidate = base
        var suffix = 2
        while usedNames.contains(volumeFoldKey(candidate)) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        usedNames.insert(volumeFoldKey(candidate))
        return candidate
    }

    /// The key a taken folder name is held under: the name as a case-insensitive volume compares it, which is its
    /// canonical mapping and then its case folding (FOLDER-NAME-FOLD-IS-LOWERCASED). `lowercased()` kept "σ" and "ς",
    /// two spellings of one letter, as two names. An ASCII name folds to its lowercase form, so its folder name is the
    /// one it had.
    static func volumeFoldKey(_ name: String) -> String {
        name.decomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
    }
}
