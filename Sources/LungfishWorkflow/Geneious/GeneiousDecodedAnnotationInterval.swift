import Foundation

/// One interval of a decoded Geneious annotation, 0-based and inclusive at both ends. Geneious stores its values
/// 1-based, and each decode path subtracts 1. The GFF3 writer adds the 1 back.
struct GeneiousDecodedAnnotationInterval: Sendable, Equatable {
    let minimumIndex: Int
    let maximumIndex: Int
    let direction: String
}
