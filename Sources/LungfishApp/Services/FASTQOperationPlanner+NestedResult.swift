// FASTQOperationPlanner+NestedResult.swift - Where a reads result made from one sample is published
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension FASTQDerivativeRequest {
    /// Whether a result of this request, made from one sample, nests under that sample (decision Q1 of the child-bundle
    /// plan): the Search & Subsetting, trim and filter requests of the Search & Subsetting and Trimming & Filtering tools.
    /// Downsample per Amplicon writes its own child (``AmpliconDownsampleRoute``), and every other request keeps its place.
    var nestsUnderItsInput: Bool {
        switch self {
        case .subsampleProportion, .subsampleCount, .searchText, .searchMotif, .sequencePresenceFilter,
             .lengthFilter, .deduplicate, .lowComplexityFilter,
             .fastpTrim, .qualityTrim, .adapterTrim, .fixedTrim, .primerRemoval:
            return true
        case .contaminantFilter, .pairedEndMerge, .pairedEndRepair, .errorCorrection, .reverseComplement, .translate,
             .demultiplex, .orient, .humanReadScrub, .ribosomalRNAFilter, .ampliconDownsample:
            return false
        }
    }
}

extension FASTQOperationToolID {
    /// The dialog's tools whose run on one sample shows its result under the sample, the tools whose requests
    /// ``FASTQDerivativeRequest/nestsUnderItsInput``.
    var nestsSingleInputResult: Bool {
        switch categoryID {
        case .searchSubsetting, .trimmingFiltering: return self != .ampliconDownsample
        default: return false
        }
    }
}

extension FASTQOperationPlanner {
    /// The sample a result nests under: the one reads bundle of a per-input run of a request that
    /// ``FASTQDerivativeRequest/nestsUnderItsInput``. Nil for every other run, whose result goes to the launch's folder.
    /// The input keeps its own path form. `standardizedFileURL` drops `/private` from a path that exists, so a sample
    /// under `/private/var` would give a result path that no longer shares its project's prefix, and the recorded
    /// command would replay into a folder of another form (FASTQDialogRowCommandReplayTests).
    /// A FASTA input keeps the launch's folder. A FASTA selection's input is a bundle in the app's temporary folder,
    /// which the sidebar never lists and the app removes at quit (L10 BIO B1).
    static func nestedResultParent(for request: FASTQOperationLaunchRequest) -> URL? {
        guard case .derivative(let derivative, let inputURLs, .perInput) = request, derivative.nestsUnderItsInput,
              inputURLs.count == 1, let input = inputURLs.first, FASTQBundle.isBundleURL(input),
              SequenceInputResolver.inputSequenceFormat(for: input) != .fasta else { return nil }
        return input
    }

    /// The folder a nesting run works and publishes in, the sample's `derivatives/`, which replaces the project's
    /// `Analyses/` for these runs.
    static func nestedResultFolder(for request: FASTQOperationLaunchRequest) -> URL? {
        nestedResultParent(for: request).map(FASTQBundle.derivativesDirectoryURL(in:))
    }

    /// The bundle a nesting run publishes: `<sample>/derivatives/<operation>.lungfishfastq`, with `-2`, `-3` and so on
    /// when the name is taken, as ``AmpliconDownsampleRoute/childBundleURL(for:fileManager:)`` names the amplicon child.
    /// The name leaves out the sample, which the sidebar row sits under and a batch export puts in front.
    static func nestedResultBundleURL(
        for request: FASTQOperationLaunchRequest,
        fileManager: FileManager = .default
    ) -> URL? {
        guard let folder = nestedResultFolder(for: request),
              case .derivative(let derivative, _, _) = request else { return nil }
        let ext = FASTQBundle.directoryExtension
        let stem = derivative.outputNameStem
        var candidate = folder.appendingPathComponent("\(stem).\(ext)", isDirectory: true)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(stem)-\(counter).\(ext)", isDirectory: true)
            counter += 1
        }
        return candidate
    }
}
