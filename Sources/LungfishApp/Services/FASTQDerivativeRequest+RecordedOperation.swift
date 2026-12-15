// FASTQDerivativeRequest+RecordedOperation.swift - The operation a result records, with the values that ran
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension FASTQDerivativeRequest {
    /// The operation a published result's manifest records: its kind, the tool and the command that ran, and for a
    /// request that ``nestsUnderItsInput`` the values that command carries. The sidebar row under the sample, the
    /// Trash line and provenance read them through ``FASTQDerivativeOperation/displaySummary``, so they state what was
    /// chosen and never a default (L10 UX B1). A value the command does not carry stays unset. Every other request
    /// records its kind, tool and command, as before.
    func recordedOperation(toolUsed: String, toolCommand: String?) -> FASTQDerivativeOperation {
        let kind = FASTQDerivativeOperationKind(rawValue: operationKindString) ?? .deduplicate
        var operation = FASTQDerivativeOperation(kind: kind, toolUsed: toolUsed, toolCommand: toolCommand)
        switch self {
        case .subsampleProportion(let proportion):
            operation.proportion = proportion
        case .subsampleCount(let count):
            operation.count = count
        case .lengthFilter(let min, let max):
            operation.minLength = min
            operation.maxLength = max
        case .searchText(let query, let field, let regex):
            operation.query = query
            operation.searchField = field
            operation.useRegex = regex
        case .searchMotif(let pattern, let regex):
            operation.query = pattern
            operation.useRegex = regex
        case .deduplicate(let preset, let substitutions, let optical, let opticalDistance):
            operation.deduplicatePreset = preset
            operation.deduplicateSubstitutions = substitutions
            operation.deduplicateOptical = optical
            operation.deduplicateOpticalDistance = optical ? opticalDistance : nil
        case .fastpTrim(let threshold, let windowSize, let mode, let adapterMode, let adapterSequence):
            operation.qualityThreshold = threshold
            operation.windowSize = windowSize
            operation.qualityTrimMode = mode
            operation.adapterMode = adapterMode
            operation.adapterSequence = adapterMode == .specified ? adapterSequence : nil
        case .qualityTrim(let threshold, let windowSize, let mode, _):
            operation.qualityThreshold = threshold
            operation.windowSize = windowSize
            operation.qualityTrimMode = mode
        case .adapterTrim(let mode, let sequence, let sequenceR2, let fastaFilename):
            operation.adapterMode = mode
            operation.adapterSequence = sequence
            operation.adapterSequenceR2 = sequenceR2
            operation.adapterFastaFilename = fastaFilename
        case .fixedTrim(let from5Prime, let from3Prime):
            operation.trimFrom5Prime = from5Prime
            operation.trimFrom3Prime = from3Prime
        case .lowComplexityFilter(let entropy, let window, let kmer):
            operation.entropyThreshold = entropy
            operation.entropyWindow = window
            operation.entropyKmer = kmer
        case .primerRemoval(let configuration):
            Self.record(configuration, in: &operation)
        case .sequencePresenceFilter(let sequence, let fastaPath, let searchEnd, let minOverlap, let errorRate,
                                     let keepMatched, let searchReverseComplement):
            operation.adapterFilterSequence = sequence
            operation.adapterFilterFastaPath = sequence == nil ? fastaPath : nil
            operation.adapterFilterSearchEnd = searchEnd
            operation.adapterFilterMinOverlap = minOverlap
            operation.adapterFilterErrorRate = errorRate
            operation.adapterFilterKeepMatched = keepMatched
            operation.adapterFilterSearchReverseComplement = searchReverseComplement
        case .contaminantFilter, .pairedEndMerge, .pairedEndRepair, .errorCorrection, .reverseComplement, .translate,
             .demultiplex, .orient, .humanReadScrub, .ribosomalRNAFilter, .ampliconDownsample:
            break
        }
        return operation
    }

    /// The primer values each engine's command carries (`FASTQOperationCLIInvocationBuilder`): cutadapt's linked run
    /// takes the reference, the minimum overlap and the error rate, and bbduk's takes the literal or the reference and
    /// its k-mer, minimum k-mer and Hamming distance, with its other flags held at their defaults.
    private static func record(_ configuration: FASTQPrimerTrimConfiguration, in operation: inout FASTQDerivativeOperation) {
        operation.primerTool = configuration.tool
        operation.primerSource = configuration.source
        operation.primerReadMode = configuration.readMode
        operation.primerTrimMode = configuration.mode
        switch configuration.source {
        case .literal: operation.primerForwardSequence = configuration.forwardSequence
        case .reference: operation.primerReferenceFasta = configuration.referenceFasta
        }
        switch configuration.tool {
        case .cutadapt:
            operation.primerMinimumOverlap = configuration.minimumOverlap
            operation.primerErrorRate = configuration.errorRate
        case .bbduk:
            operation.primerKtrimDirection = configuration.ktrimDirection
            operation.primerKmerSize = configuration.kmerSize
            operation.primerMinKmer = configuration.minKmer
            operation.primerHammingDistance = configuration.hammingDistance
        }
    }
}
