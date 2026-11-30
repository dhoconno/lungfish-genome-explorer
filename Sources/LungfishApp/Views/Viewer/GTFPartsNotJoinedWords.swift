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
    static func report(words: String) -> FailureReport {
        let isCDS = words.hasPrefix("This CDS")
        let step = isCDS ? "Join the parts of this CDS" : "Join the exons of this transcript"
        let done = words.hasSuffix("extract it again.") ? "Extracted" : "Copied"
        let title = "\(done). \(isCDS ? "The parts of this CDS are not joined" : "The exons are not joined")"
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
        let sentences = GTFPartsNotJoined.sentences(forTypes: annotations.map(\.type)) {
            gtfPartsNotJoinedWords(for: annotations[$0], route: route)
        }
        for words in sentences {
            ViewerRefusalSeam.present(GTFPartsNotJoined.report(words: words), in: window)
        }
    }
}
