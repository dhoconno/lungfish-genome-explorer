// GeneiousImportCollectionService+OriginFeatures.swift - features across the origin of a circular Geneious sequence
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension GeneiousImportCollectionService {

    /// A feature the bundle cuts at the last base of its sequence, since a part of it ends past that base and was not moved
    /// across the origin: its name, type and sequence, its end (1-based), the sequence's length, the bases left out, and
    /// whether the sequence is marked circular.
    struct FeaturePastTheEnd: Equatable {
        let name: String
        let type: String
        let sequence: String
        let end: Int
        let length: Int
        let basesLeftOut: Int
        let isCircular: Bool
    }

    /// How many such features the warnings name one by one before they count the rest, as the bundle's warnings do for a
    /// GFF3 or BED feature (lane C-CLIP).
    static let featuresPastTheEndNamedLimit = 5

    /// GENEIOUS-INLINE-SEQUENCES-REFUSED and GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE (BIO). Geneious writes a feature
    /// across the origin of a circular sequence with an interval whose end passes the sequence's last base, as GFF3 does,
    /// and the bundle cuts each feature at the end of its sequence. So on a circular sequence the feature's intervals
    /// (0-based, inclusive) move across the origin by the rule lane C-CLIP gives a GFF3 or BED feature: an interval past
    /// the last base is cut there and goes on from the first, so `low...high` becomes `low...length-1` and
    /// `0...high-length`, and an interval wholly past the end moves back by the length. The bundle stores the parts as one
    /// feature, whose blocks at the first and the last base the topology reader takes as crossing the origin. A feature
    /// with an interval starting below 0 or reaching twice the length, or whose moved bases would reach or touch the
    /// intervals that stay, or whose parts that stay and parts that move do not meet at the origin, does not fit once
    /// around the sequence, so it is kept as written, as is every feature of a sequence not marked circular, and the
    /// bundle cuts it at the last base (``featurePastTheEnd`` names it). The parts keep the order Geneious wrote, with each
    /// cut interval's part from the first base after its part up to the last.
    static func intervalsOnTheSequence(
        _ intervals: [GeneiousDecodedAnnotationInterval],
        length: Int,
        isCircular: Bool
    ) -> [GeneiousDecodedAnnotationInterval] {
        guard isCircular, length > 0,
              intervals.contains(where: { max($0.minimumIndex, $0.maximumIndex) >= length }) else { return intervals }
        var parts: [GeneiousDecodedAnnotationInterval] = []
        var stayingStarts: [Int] = [], stayingEnds: [Int] = []
        var movedStarts: [Int] = [], movedEnds: [Int] = []
        for interval in intervals {
            let low = min(interval.minimumIndex, interval.maximumIndex)
            let high = max(interval.minimumIndex, interval.maximumIndex)
            guard low >= 0, high < 2 * length else { return intervals }
            if high < length {
                parts.append(interval)
                stayingStarts.append(low)
                stayingEnds.append(high)
            } else if low >= length {
                parts.append(GeneiousDecodedAnnotationInterval(
                    minimumIndex: low - length, maximumIndex: high - length, direction: interval.direction
                ))
                movedStarts.append(low - length)
                movedEnds.append(high - length)
            } else {
                parts.append(GeneiousDecodedAnnotationInterval(
                    minimumIndex: low, maximumIndex: length - 1, direction: interval.direction
                ))
                parts.append(GeneiousDecodedAnnotationInterval(
                    minimumIndex: 0, maximumIndex: high - length, direction: interval.direction
                ))
                stayingStarts.append(low)
                stayingEnds.append(length - 1)
                movedStarts.append(0)
                movedEnds.append(high - length)
            }
        }
        // C-CLIP's `lastMoved < firstStaying` on end-exclusive parts: a base must lie between the moved and the staying.
        guard let lastMoved = movedEnds.max(), lastMoved + 1 < (stayingStarts.min() ?? length) else { return intervals }
        // C-CLIP's review B1: the parts that stay and the parts that move must meet at the origin, the moved ones from the
        // first base and the staying ones to the last. Otherwise the stored parts keep no order across the origin, and the
        // topology reader would take them ascending.
        if !stayingStarts.isEmpty, movedStarts.min() != 0 || stayingEnds.max() != length - 1 { return intervals }
        return parts
    }

    /// The feature `annotation` on the sequence named `sequence` when one of its `parts`, as
    /// ``intervalsOnTheSequence(_:length:isCircular:)`` placed them, ends past the last base of the `length` bases, so the
    /// bundle cuts it there, or nil when every part lies on the sequence.
    static func featurePastTheEnd(
        _ annotation: GeneiousDecodedAnnotation,
        parts: [GeneiousDecodedAnnotationInterval],
        sequence: String,
        length: Int,
        isCircular: Bool
    ) -> FeaturePastTheEnd? {
        var basesLeftOut = 0
        var end = 0
        for part in parts {
            let low = min(part.minimumIndex, part.maximumIndex)
            let high = max(part.minimumIndex, part.maximumIndex)
            guard high >= length else { continue }
            basesLeftOut += high + 1 - max(low, length)
            end = max(end, high + 1)
        }
        guard basesLeftOut > 0 else { return nil }
        return FeaturePastTheEnd(
            name: annotation.description.isEmpty ? annotation.type : annotation.description,
            type: annotation.type,
            sequence: sequence,
            end: end,
            length: length,
            basesLeftOut: basesLeftOut,
            isCircular: isCircular
        )
    }

    /// The words of the warning for one feature cut at the last base of its sequence: what was left out, why, and what to
    /// do (UX 1). On a sequence not marked circular the bases may lie across the origin, which a GenBank export keeps.
    static func featurePastTheEndWords(_ feature: FeaturePastTheEnd) -> String {
        let leftOut = feature.basesLeftOut == 1 ? "its last base was" : "its last \(feature.basesLeftOut) bases were"
        let cut = "Feature \"\(feature.name)\" (\(feature.type)) on \(feature.sequence) ends at base \(feature.end), past "
            + "the end of the sequence at base \(feature.length), so \(leftOut) left out."
        guard !feature.isCircular else {
            return cut + " The sequence is circular, but the feature does not fit once around it, or its parts do not meet "
                + "at the origin, so it cannot run across the origin. Check the feature's position in Geneious."
        }
        return cut + " The Geneious export does not mark this sequence as circular. If it is circular, those bases lie "
            + "across the origin. Export the sequence from Geneious as GenBank and import that file to keep them."
    }

    /// The warnings for the features of one bundle cut at the last base of their sequence: the first five by name, then
    /// one that counts the rest, so an export made for another sequence does not bury the import in warnings. The import
    /// lists its warnings sorted, so the count's words read right in any place and sort after the named features.
    static func featuresPastTheEndMessages(_ features: [FeaturePastTheEnd]) -> [String] {
        var messages = features.prefix(featuresPastTheEndNamedLimit).map(featurePastTheEndWords)
        let more = features.count - featuresPastTheEndNamedLimit
        if more == 1 {
            messages.append("For 1 more feature that ends past the end of its sequence, the bases past the end were left "
                + "out too.")
        } else if more > 1 {
            messages.append("For \(more) more features that end past the end of their sequence, the bases past the end "
                + "were left out too.")
        }
        return messages
    }
}
