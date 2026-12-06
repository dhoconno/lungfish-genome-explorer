import Foundation

struct GeneiousDecodedSequenceSet: Sendable, Equatable {
    let documentRelativePath: String
    let documentName: String
    let records: [GeneiousDecodedSequenceRecord]
    let decodedSidecarPaths: Set<String>
    let annotationSidecarPaths: Set<String>
    let hasInlineAnnotations: Bool
    let warnings: [String]
    /// The nucleotide sequence documents, keyed by class, whose inline residues gave a record of this set.
    var decodedDocumentCounts: [String: Int] = [:]
}
