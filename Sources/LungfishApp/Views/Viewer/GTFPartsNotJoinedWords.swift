// GTFPartsNotJoinedWords.swift - The words for a GTF transcript or CDS that an older version stored in parts
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishIO
import LungfishKit
import SQLite3

extension GTFPartsNotJoined {
    /// The route that an output mode of the Extract Sequence dialog takes.
    static func route(for outputMode: ExtractionOutputMode) -> Route {
        switch outputMode {
        case .clipboardNucleotide: return .copy
        case .clipboardProtein: return .translation
        case .newBundle: return .extraction
        }
    }

    /// The report that carries `words`: the first sentence says what is so, and the rest says what to do. The copy or the
    /// extraction itself worked, so the sheet's title says so first, "Copied." or "Extracted." by the sentence's last
    /// words, and then names the join that did not happen, never "Could not" (GTF-WORDS-TITLE-DOES-NOT-SAY-COPY-WORKED).
    /// The join is keyed on `type`, the piece's type, and not on the sentence's words (GTF-WORDS-TITLE-KEYED-ON-SENTENCE-PREFIX).
    static func report(words: String, type: AnnotationType) -> FailureReport {
        let isCDS = type == .cds
        // A misc_feature, misc_RNA or ncRNA piece has no exons to join (GTF-WORDS-MISC-PARTS-NO-WORD), the misc kind of
        // `GTFPartsNotJoined.partType(of:)`.
        let isFeature = type == .misc_feature || type == .ncRNA
        let step = isCDS ? "Join the parts of this CDS" : isFeature ? "Join the parts of this feature" : "Join the exons of this transcript"
        let done = words.hasSuffix("extract it again.") ? "Extracted" : "Copied"
        let notJoined = isCDS ? "The parts of this CDS are not joined"
            : isFeature ? "The parts of this feature are not joined" : "The exons are not joined"
        let title = "\(done). \(notJoined)"
        let split = words.range(of: ". ")
        let whatHappened = split.map { String(words[..<$0.lowerBound]) + "." } ?? words
        let nextStep = split.map { String(words[$0.upperBound...]) } ?? ""
        return FailureReport(failedStep: step, whatHappened: whatHappened, nextStep: nextStep, underlying: nil, title: title)
    }
}

// MARK: - The viewer's routes

extension SequenceViewerView {
    /// The words for a selected annotation on `route`, or nil when it gets none or the viewer holds no reference bundle.
    func gtfPartsNotJoinedWords(for annotation: SequenceAnnotation, route: GTFPartsNotJoined.Route) -> String? {
        guard let bundle = currentReferenceBundle else { return nil }
        return GTFPartsNotJoined.words(for: annotation, in: bundle, route: route)
    }

    /// Says so after a copy or an extraction of `request` when its annotation is a GTF row an older version stored in
    /// parts. A region gets nothing.
    func presentGTFPartsNotJoinedWords(for request: ExtractionRequest, route: GTFPartsNotJoined.Route) {
        guard case .annotation(let annotation) = request.source else { return }
        presentGTFPartsNotJoinedWords(for: [annotation], route: route)
    }

    /// Says so for a selection of annotations that a route took: one sheet for each sentence the selection earns, in
    /// selection order, so a long selection of old CDS lines gets one. The track is asked once for each kind of
    /// sentence (`GTFPartsNotJoined.sentences(forTypes:wordsFor:)`). The words go through `ViewerRefusalSeam`, so a test
    /// binds a recording presenter and no alert opens.
    func presentGTFPartsNotJoinedWords(for annotations: [SequenceAnnotation], route: GTFPartsNotJoined.Route) {
        var types: [String: AnnotationType] = [:]
        let sentences = GTFPartsNotJoined.sentences(forTypes: annotations.map(\.type)) { index in
            let words = gtfPartsNotJoinedWords(for: annotations[index], route: route)
            if let words { types[words] = annotations[index].type }
            return words
        }
        for words in sentences {
            guard let type = types[words] else { continue }
            ViewerRefusalSeam.present(GTFPartsNotJoined.report(words: words, type: type), in: window)
        }
    }
}
