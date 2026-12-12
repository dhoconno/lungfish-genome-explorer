// ViewerViewController+ExtractionDialogBundle.swift - Save as Bundle of the Extract Sequence dialog
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishIO

/// Save as Bundle of the Extract Sequence dialog (EXTRACTBUNDLE, walk of Preview 2026.11.28, W2 b). From 2026-08-05
/// (755ac803b) to here, a feature's Save as Bundle on a reference bundle ran `extract contigs --contigs <the bundle
/// folder> --contig <the feature's name>`, which failed on every bundle with "The file ... doesn't exist."
extension SequenceViewerView {
    /// Runs Save as Bundle for the features the dialog shows, each with the request and result its record came from.
    /// One feature goes to `createExtractionBundle`, the builder that New Bundle uses: `extract sequence <bundle>
    /// <region> --bundle` reads the feature's region on its strand from the open bundle, carries its tracks and records
    /// the feature and the source. Several features go to the import of the records the dialog shows, one sequence a
    /// feature, and never to `extract contigs`, which would read each feature's name as a sequence of the source.
    /// Returns false when a refusal or the write gate stopped it, which showed its own words.
    func saveExtractedFeaturesAsBundle(
        _ extracted: [(annotation: SequenceAnnotation, request: ExtractionRequest, result: LungfishCore.ExtractionResult)],
        records: [String],
        bundleName: String
    ) -> Bool {
        if extracted.count == 1, let feature = extracted.first {
            return createExtractionBundle(
                from: feature.result, request: feature.request, bundleName: bundleName, sampleFilter: computeVisibleSampleFilter()
            )
        }
        viewController?.createReferenceBundle(from: records, suggestedName: bundleName, wholeSequences: false)
        return true
    }
}

extension ViewerViewController {
    /// The FASTA file that `extract contigs --contigs` reads for the viewer's one durable source: a FASTA file itself,
    /// or the genome FASTA that a reference bundle's manifest names, as the navigator's Extract Sequences reads. Nil
    /// for any other source, such as a folder that is no reference bundle, which goes to the import of the records.
    /// `createReferenceBundle(from:suggestedName:wholeSequences:)` reads it only for whole sequences, since a record of
    /// a part, such as a feature, is named for the part and names no sequence of the source.
    static func contigsFASTA(for source: URL) -> URL? {
        guard FASTAOperationCatalog.inputSequenceFormat(for: source) == .fasta else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder), isFolder.boolValue else {
            return source
        }
        guard SequenceInputResolver.enclosingReferenceBundleURL(for: source) != nil else { return nil }
        return SequenceInputResolver.resolvePrimarySequenceURL(for: source)
    }
}
