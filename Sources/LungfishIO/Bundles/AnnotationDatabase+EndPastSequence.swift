// AnnotationDatabase+EndPastSequence.swift - A feature whose end runs past the end of its sequence
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED (S1, ruling R-BIO item 3). A GFF3 or BED feature whose end ran past the
/// length of its sequence was cut at the length with no words. GFF3 writes a feature across the origin of a circular
/// sequence that way (end = position + length on an `Is_circular` landmark), so it lost its bases after the origin on
/// every extraction route. On a sequence the bundle's topology reader reads as circular the feature is now stored as two
/// parts, `start..len` and `1..end-len`, which that reader takes as crossing the origin, and on any other the cut stays
/// and the bundle's warnings name the feature.
extension AnnotationDatabase {

    /// A feature whose end ran past the end of its sequence, so its bases past the end were left out: its name, type and
    /// sequence, its end (1-based), the sequence's length and the number of bases left out.
    package typealias EndPastSequence = (name: String, type: String, sequence: String, end: Int, length: Int, basesLeftOut: Int)

    /// How many such features the warnings name one by one before they count the rest.
    package static let endPastSequenceNamedLimit = 5

    /// The parts of a feature on a circular sequence of `length` bases, given as intervals (0-based, end exclusive) of
    /// which at least one runs past the end, with the bases past the end moved across the origin. A part that runs past
    /// the end is cut there and goes on from base 1, so `start..end` becomes `start..len` and `1..end-len`, and a part
    /// wholly past the end moves back by the length. The parts come back ascending with exact repeats dropped, so the
    /// topology reader takes two parts at base 1 and at the last base as crossing the origin. Nil when a part starts below
    /// 0, is empty or runs past twice the length, or when the moved bases would reach the parts that stay, or when parts
    /// stay and parts move but do not meet at the origin, since a feature longer than its sequence has no one reading. The
    /// caller then cuts the feature and warns.
    package static func partsAcrossOrigin(_ intervals: [(start: Int, end: Int)], length: Int) -> [(start: Int, end: Int)]? {
        guard length > 0 else { return nil }
        var staying: [(start: Int, end: Int)] = []
        var moved: [(start: Int, end: Int)] = []
        for interval in intervals {
            guard interval.start >= 0, interval.end > interval.start, interval.end <= 2 * length else { return nil }
            if interval.end <= length {
                staying.append(interval)
            } else if interval.start >= length {
                moved.append((start: interval.start - length, end: interval.end - length))
            } else {
                staying.append((start: interval.start, end: length))
                moved.append((start: 0, end: interval.end - length))
            }
        }
        guard let lastMoved = moved.map(\.end).max(), lastMoved < (staying.map(\.start).min() ?? length) else { return nil }
        // Parts that stay and parts that move must meet at the origin, the moved ones from base 1 and the staying ones to the
        // last base. Otherwise the stored parts keep no order across the origin, and the reader would take them ascending.
        if !staying.isEmpty, moved.map(\.start).min() != 0 || staying.map(\.end).max() != length { return nil }
        return (moved + staying).sorted { ($0.start, $0.end) < ($1.start, $1.end) }
            .reduce(into: [(start: Int, end: Int)]()) { kept, next in
                if kept.last?.start != next.start || kept.last?.end != next.end { kept.append(next) }
            }
    }

    /// The parts of a GFF3 feature on a circular sequence of `length` bases, given as intervals (0-based, end exclusive)
    /// whose ends may run past the length as GFF3 writes them, in the order they run along the plus strand: the parts
    /// that stay, ascending, then the parts moved across the origin, ascending, each moved as
    /// ``partsAcrossOrigin(_:length:)`` moves it. The parts need not meet at the origin, since the row keeps their order
    /// as its location text (``acrossOriginLocation(_:strand:)``), so an intron across the origin keeps its exons apart
    /// (GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS). Nil when a part starts below 0, is empty or runs past twice the
    /// length, or when the moved bases would reach the parts that stay, since a feature longer than its sequence has no
    /// one reading.
    package static func orderedPartsAcrossOrigin(_ intervals: [(start: Int, end: Int)], length: Int) -> [(start: Int, end: Int)]? {
        guard length > 0 else { return nil }
        var staying: [(start: Int, end: Int)] = []
        var moved: [(start: Int, end: Int)] = []
        for interval in intervals {
            guard interval.start >= 0, interval.end > interval.start, interval.end <= 2 * length else { return nil }
            if interval.end <= length {
                staying.append(interval)
            } else if interval.start >= length {
                moved.append((start: interval.start - length, end: interval.end - length))
            } else {
                staying.append((start: interval.start, end: length))
                moved.append((start: 0, end: interval.end - length))
            }
        }
        if let lastMoved = moved.map(\.end).max(), lastMoved >= (staying.map(\.start).min() ?? length) { return nil }
        func ascending(_ parts: [(start: Int, end: Int)]) -> [(start: Int, end: Int)] {
            parts.sorted { ($0.start, $0.end) < ($1.start, $1.end) }.reduce(into: [(start: Int, end: Int)]()) { kept, next in
                if kept.last?.start != next.start || kept.last?.end != next.end { kept.append(next) }
            }
        }
        let ordered = ascending(staying) + ascending(moved)
        return ordered.isEmpty ? nil : ordered
    }

    /// The location text a row keeps (`GenBankReader.rawLocationQualifierKey`) for parts that cross the origin, given in
    /// the plus-strand order of ``orderedPartsAcrossOrigin(_:length:)``: `join(4801..4900,101..200)`, inside
    /// `complement(...)` on the minus strand. `AnnotationDatabaseRecord.toAnnotation()` reloads the parts in that order
    /// and puts the 5' phase on the 5' part, so every reader of the reading order, Extract and the translation track
    /// alike, reads the parts 5' to 3' (GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART). Nil for fewer than two parts or
    /// parts that stay ascending, which read as any other feature does.
    package static func acrossOriginLocation(_ parts: [(start: Int, end: Int)], strand: String) -> String? {
        guard parts.count > 1, zip(parts, parts.dropFirst()).contains(where: { $1.start < $0.start }) else { return nil }
        let join = "join(" + parts.map { "\($0.start + 1)..\($0.end)" }.joined(separator: ",") + ")"
        return strand == "-" ? "complement(\(join))" : join
    }

    /// The parts of `parts` ascending, as a row stores its blocks.
    static func ascendingParts(_ parts: [(start: Int, end: Int)]) -> [(start: Int, end: Int)] {
        parts.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// Where a GFF3 feature that spans `span` with the parts `intervals` (0-based, end exclusive) is stored on a sequence
    /// of `length` bases. When its end runs past the length and `circular()` says the sequence is circular, its parts,
    /// each cut first to the span, move across the origin and come back in plus-strand order
    /// (``orderedPartsAcrossOrigin(_:length:)``), with the span from their lowest start to their highest end. Otherwise the
    /// span is cut at both ends of the sequence as before, and an end past the length is added to `endsPast`.
    /// `circular()` is asked only for a feature past the end.
    static func placed(
        span: (start: Int, end: Int), parts intervals: [(start: Int, end: Int)], length: Int, circular: () -> Bool,
        feature: (name: String, type: String, sequence: String), endsPast: inout [EndPastSequence]
    ) -> (start: Int, end: Int, acrossOrigin: [(start: Int, end: Int)]?) {
        if span.end > length, circular(), let parts = orderedPartsAcrossOrigin(intervals.compactMap { interval in
            let start = max(interval.start, span.start), end = min(interval.end, span.end)
            return end > start ? (start: start, end: end) : nil
        }, length: length) {
            return (parts.map(\.start).min() ?? 0, parts.map(\.end).max() ?? length, parts)
        }
        if span.end > length {
            endsPast.append((name: feature.name, type: feature.type, sequence: feature.sequence, end: span.end, length: length,
                             basesLeftOut: span.end - max(span.start, length)))
        }
        let start = max(0, min(span.start, length))
        return (start, max(start, min(span.end, length)), nil)
    }

    /// The words of a bundle warning for one feature whose end ran past the end of its sequence: what was left out, what
    /// to check, and why a circular sequence loses the bases across its origin (UX 1). Every route warns only where the
    /// one topology reader did not read the sequence as circular, so the words say that of this bundle (C-CLIP review R5).
    package static func endPastSequenceWords(_ feature: EndPastSequence) -> String {
        let leftOut = feature.basesLeftOut == 1 ? "its last base was" : "its last \(feature.basesLeftOut) bases were"
        return "Feature \"\(feature.name)\" (\(feature.type)) on \(feature.sequence) ends at base \(feature.end), past the end "
            + "of the sequence at base \(feature.length), so \(leftOut) left out. Check that the annotation file was made for "
            + "this sequence. If the sequence is circular, those bases lie across the origin, but this bundle does not record "
            + "the sequence as circular. A bundle built from a GenBank record marked circular keeps them."
    }

    /// The words of the warning that counts the features past the end after the first ``endPastSequenceNamedLimit``.
    package static func endPastSequenceMoreWords(_ count: Int) -> String {
        count == 1
            ? "1 more feature ends past the end of its sequence, and its bases past the end were left out too."
            : "\(count) more features end past the end of their sequence, and their bases past the end were left out too."
    }

    /// The warnings' words for features cut at the end of their sequence: the first five by name, then one that counts
    /// the rest, so a file made for another assembly does not bury the bundle in warnings.
    package static func endPastSequenceMessages(_ features: [EndPastSequence]) -> [String] {
        var messages = features.prefix(endPastSequenceNamedLimit).map(endPastSequenceWords)
        if features.count > endPastSequenceNamedLimit {
            messages.append(endPastSequenceMoreWords(features.count - endPastSequenceNamedLimit))
        }
        return messages
    }

    /// Creates the database from a GFF3 file as ``createFromGFF3(countingRepeatsIn:outputURL:chromosomeSizes:)`` does, and
    /// stores a feature that runs past the end of a sequence `isCircularSequence` names across its origin, as two parts
    /// `start..len` and `1..end-len`. Returns the features that ran past the end of any other sequence and were cut
    /// there, for the bundle's warnings. `importWarnings` takes the words the older overload returns as `warnings`, for
    /// a route that hands them on, as the attach route does.
    package static func createFromGFF3(
        countingRepeatsIn gffURL: URL,
        outputURL: URL,
        chromosomeSizes: [(String, Int64)],
        isCircularSequence: (String) -> Bool,
        importWarnings: ([String]) -> Void = { _ in }
    ) async throws -> (stored: Int, repeatedLinesSkipped: Int, endsPastSequence: [EndPastSequence]) {
        var skipped = 0
        var endsPast: [EndPastSequence] = []
        let stored = try await createFromGFF3(
            gffURL: gffURL, outputURL: outputURL, chromosomeSizes: chromosomeSizes, buildPlan: .default,
            repeatedLinesSkipped: { skipped = $0 }, importWarnings: importWarnings, isCircularSequence: isCircularSequence,
            endsPastSequence: { endsPast = $0 }
        )
        return (stored, skipped, endsPast)
    }
}
