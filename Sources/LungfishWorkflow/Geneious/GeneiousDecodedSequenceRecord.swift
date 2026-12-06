import Foundation

struct GeneiousDecodedSequenceRecord: Sendable, Equatable {
    let name: String
    let sequence: String
    let sidecarRelativePath: String
    let annotations: [GeneiousDecodedAnnotation]
    /// Whether the sequence is circular, as its Geneious document says, or nil when the document does not say.
    var isCircular: Bool? = nil
}
