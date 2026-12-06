import Foundation

/// GENEIOUS-PARTIAL-IMPORT-NO-DROPPED-KINDS and GENEIOUS-MULTI-DOC-XML-SILENT-DROP (panel decision P5). A real
/// Geneious export keeps every document in one XML file, so the words for the documents an import left out count
/// documents, not files, and cover the documents beside a sequence list the import decoded.
extension GeneiousImportCollectionService {
    /// The warnings for the Geneious documents an import left out, or none when it left none out.
    ///
    /// Every document in an XML that was neither decoded nor kept counts, and so does every document beside the
    /// sequences an XML gave. Some never count: a sequence list in an XML that was decoded, a nucleotide sequence
    /// document whose inline residues gave a sequence (`decodedDocumentCounts`), a document of an undecoded XML that the
    /// inline warning names (`inlineDocumentCounts`), and `OperationRecordDocument`, Geneious's record of how a
    /// document was made. A decoded XML that the scanner did not class, because it is over the scanner's size limit,
    /// gets its own line instead.
    ///
    /// - Parameters:
    ///   - items: the processed items, each with its destination.
    ///   - decodedDocumentCounts: keyed by the relative path of each XML file that gave a bundle, the nucleotide
    ///     sequence documents of each class whose inline residues gave a sequence.
    ///   - inlineDocumentCounts: keyed by the relative path of each XML file, the documents of each class that keep
    ///     residues inline and were not decoded.
    static func leftOutDocumentsWarnings(
        items: [GeneiousImportItem],
        decodedDocumentCounts: [String: [String: Int]],
        inlineDocumentCounts: [String: [String: Int]]
    ) -> [String] {
        var leftOut: [String: Int] = [:]
        var unchecked: [String] = []
        for item in items where item.kind != .geneiousSidecar {
            let decoded = decodedDocumentCounts[item.sourceRelativePath] != nil
            guard decoded || item.lgeDestination == nil else { continue }
            guard let counts = item.geneiousDocumentCounts else {
                if decoded { unchecked.append(item.sourceRelativePath) }
                continue
            }
            let named = (decoded ? decodedDocumentCounts : inlineDocumentCounts)[item.sourceRelativePath] ?? [:]
            for (documentClass, count) in counts {
                let kind = Self.lastClassPart(documentClass)
                if kind == "OperationRecordDocument" || (decoded && kind == "DefaultSequenceListDocument") {
                    continue
                }
                let left = count - (named[documentClass] ?? 0)
                guard left > 0 else { continue }
                leftOut[documentKindName(kind), default: 0] += left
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

    /// The format to export each kind of Geneious document as, in the words of ruling R-GENEIOUS.
    static let formatForEachKind = "such as GenBank for a sequence, FASTA for an alignment or Newick for a tree"

    /// The last part of a Geneious document class, such as `DefaultAlignmentDocument`.
    static func lastClassPart(_ documentClass: String) -> String {
        String(documentClass.split(separator: ".").last ?? Substring(documentClass))
    }

    /// The name a warning gives a kind of Geneious document: `alignment` and `tree` for Geneious's own alignment and
    /// tree documents, `sequence` for a nucleotide sequence document, and the last part of the class for every other.
    static func documentKindName(_ kind: String) -> String {
        switch lastClassPart(kind) {
        case "DefaultAlignmentDocument": return "alignment"
        case "DefaultPhylogenyDocument": return "tree"
        case "DefaultNucleotideSequence", "GenBankNucleotideSequence": return "sequence"
        default: return lastClassPart(kind)
        }
    }

    /// The documents of each class counted by kind, as `1 alignment and 2 trees`, with their total. Operation records
    /// are left out.
    static func countedDocumentKinds(_ countsByClass: [String: Int]) -> (list: String, total: Int) {
        let byKind = kindCounts(countsByClass)
        let parts = sortedKinds(byKind).map { kind -> String in
            let count = byKind[kind] ?? 0
            switch kind {
            case "alignment", "tree", "sequence": return count == 1 ? "1 \(kind)" : "\(count) \(kind)s"
            default: return count == 1 ? "1 \(kind) document" : "\(count) \(kind) documents"
            }
        }
        let list = parts.count < 2 ? parts.joined() : parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
        return (list, byKind.values.reduce(0, +))
    }

    /// The documents of each class named by kind with their count, as `alignment (1), tree (2)`, or an empty string.
    /// Operation records are left out.
    static func namedDocumentKinds(_ countsByClass: [String: Int]) -> String {
        let byKind = kindCounts(countsByClass)
        return sortedKinds(byKind).map { "\($0) (\(byKind[$0] ?? 0))" }.joined(separator: ", ")
    }

    private static func kindCounts(_ countsByClass: [String: Int]) -> [String: Int] {
        var byKind: [String: Int] = [:]
        for (documentClass, count) in countsByClass where count > 0 && lastClassPart(documentClass) != "OperationRecordDocument" {
            byKind[documentKindName(documentClass), default: 0] += count
        }
        return byKind
    }

    private static func sortedKinds(_ kindCounts: [String: Int]) -> [String] {
        kindCounts.keys.sorted { ($0.lowercased(), $0) < ($1.lowercased(), $1) }
    }

    /// The warning for the Geneious documents an import did not decode, import or keep, each kind named with its
    /// count, or nil when there are none.
    private static func droppedDocumentsWarning(kindCounts: [String: Int]) -> String? {
        let total = kindCounts.values.reduce(0, +)
        guard total > 0 else { return nil }
        let named = sortedKinds(kindCounts)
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
