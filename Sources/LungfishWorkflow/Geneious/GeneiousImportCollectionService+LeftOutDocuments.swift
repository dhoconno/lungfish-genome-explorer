import Foundation

/// GENEIOUS-PARTIAL-IMPORT-NO-DROPPED-KINDS and GENEIOUS-MULTI-DOC-XML-SILENT-DROP (panel decision P5). A real
/// Geneious export keeps every document in one XML file, so the words for the documents an import left out count
/// documents, not files, and cover the documents beside a sequence list the import decoded.
extension GeneiousImportCollectionService {
    /// The warnings for the Geneious documents an import left out, or none when it left none out.
    ///
    /// Every document in an XML that was neither decoded nor kept counts, and so does every document beside a decoded
    /// sequence list. Two kinds never count: a sequence list in an XML that was decoded or whose inline sequences the
    /// inline warning names, and `OperationRecordDocument`, Geneious's record of how a document was made. A decoded XML
    /// that the scanner did not class, because it is over the scanner's size limit, gets its own line instead.
    ///
    /// - Parameters:
    ///   - items: the processed items, each with its destination.
    ///   - decodedPaths: the relative paths of the XML files that gave a bundle.
    ///   - inlinePaths: the relative paths of the XML files whose inline sequences the inline warning names.
    static func leftOutDocumentsWarnings(
        items: [GeneiousImportItem],
        decodedPaths: Set<String>,
        inlinePaths: Set<String>
    ) -> [String] {
        var leftOut: [String: Int] = [:]
        var unchecked: [String] = []
        for item in items where item.kind != .geneiousSidecar {
            let decoded = decodedPaths.contains(item.sourceRelativePath)
            guard decoded || item.lgeDestination == nil else { continue }
            guard let counts = item.geneiousDocumentCounts else {
                if decoded { unchecked.append(item.sourceRelativePath) }
                continue
            }
            let sequenceListsNamed = decoded || inlinePaths.contains(item.sourceRelativePath)
            for (documentClass, count) in counts {
                let kind = String(documentClass.split(separator: ".").last ?? Substring(documentClass))
                if kind == "OperationRecordDocument" || (sequenceListsNamed && kind == "DefaultSequenceListDocument") {
                    continue
                }
                leftOut[documentKindName(kind), default: 0] += count
            }
        }
        var warnings = unchecked.sorted().map {
            "Lungfish imported the sequences in \($0) but did not check that file for alignments, trees or other "
                + "documents, because it is too large to check. Open the export in Geneious to see what else it holds."
        }
        if let droppedWarning = droppedDocumentsWarning(kindCounts: leftOut) {
            warnings.append(droppedWarning)
        }
        return warnings
    }

    /// The name a warning gives a kind of Geneious document: `alignment` and `tree` for Geneious's own alignment and
    /// tree documents, and the last part of the class for every other kind.
    private static func documentKindName(_ kind: String) -> String {
        switch kind {
        case "DefaultAlignmentDocument": return "alignment"
        case "DefaultPhylogenyDocument": return "tree"
        default: return kind
        }
    }

    /// The warning for the Geneious documents an import did not decode, import or keep, each kind named with its
    /// count, or nil when there are none.
    private static func droppedDocumentsWarning(kindCounts: [String: Int]) -> String? {
        let total = kindCounts.values.reduce(0, +)
        guard total > 0 else { return nil }
        let named = kindCounts.keys
            .sorted { ($0.lowercased(), $0) < ($1.lowercased(), $1) }
            .map { "\($0) (\(kindCounts[$0] ?? 0))" }
            .joined(separator: ", ")
        let counted = total == 1 ? "1 Geneious document" : "\(total) Geneious documents"
        let ofKinds = kindCounts.count == 1 ? "of this kind" : "of these kinds"
        let them = total == 1 ? "it" : "them"
        return "Lungfish did not import \(counted) in this export, \(ofKinds): \(named). "
            + "Export \(them) from Geneious in another format, such as FASTA for an alignment or Newick for a tree, "
            + "and import that file."
    }
}
