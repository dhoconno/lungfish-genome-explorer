// AnnotationDatabase+BuildingNamedParts.swift - The parts a one-line GFF3 row's location text names
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension AnnotationDatabase {
    /// The blocks of a one-line GFF3 row that is not a CDS, read from the location text it keeps
    /// (`GenBankReader.rawLocationQualifierKey`): their count, their sizes and their starts from the line's start, as the
    /// import stores blocks. `line` is the row's span, 0-based and half-open.
    ///
    /// The GFF3 export (`AnnotationDatabaseGFFExporter`) writes a gene, mRNA or misc_feature whose parts do not cross the
    /// origin as one line from its lowest start to its highest end, with that text in column 9, so the file iVar, Viral
    /// Recon and the sidecar read keeps its ordinary lines. A bundle merge imports that export, and it stored the line as
    /// one part: a GenBank mRNA `join(101..200,301..400)` with no exon children held its intron, and Extract gave the
    /// intron's bases with no words (F1 of lane GFF3EXPORT2). The text is read as `toAnnotation()` reads it
    /// (`GenBankReader.parseLocation`), and `toAnnotation()` then gives the parts in the text's order, so a row whose parts
    /// cross the origin, which an earlier build's merge stored as one part, gets them back too.
    ///
    /// Nil, and the row keeps its one part as before, when the line keeps no text (as in every file another tool writes),
    /// the reader refuses the text, it names one part, or its parts overlap, leave the line or do not reach both of its
    /// ends. A text with a span that crosses the origin, such as `4990..10`, needs the record's length and is not read.
    static func blocksNamed(
        by location: String?, line: (start: Int, end: Int)
    ) -> (count: Int, sizes: String, starts: String)? {
        guard let raw = location else { return nil }
        let text = (raw.removingPercentEncoding ?? raw).filter { !$0.isWhitespace }
        guard let named = try? GenBankReader.parseLocation(text, lineNumber: 0).0, named.count > 1 else { return nil }
        let parts = named.map { (start: $0.start, end: $0.end) }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        guard parts.first?.start == line.start, parts.last?.end == line.end,
              parts.allSatisfy({ $0.end > $0.start }),
              zip(parts, parts.dropFirst()).allSatisfy({ $0.end <= $1.start }) else { return nil }
        return (parts.count, parts.map { "\($0.end - $0.start)" }.joined(separator: ","),
                parts.map { "\($0.start - line.start)" }.joined(separator: ","))
    }
}
