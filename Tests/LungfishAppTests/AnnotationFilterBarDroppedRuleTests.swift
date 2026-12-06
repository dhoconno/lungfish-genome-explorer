// AnnotationFilterBarDroppedRuleTests.swift - The Annotations tab's filter bar reads each rule or says why not
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Fix ANNBAR (ruling BIOQ6, ANNOTATION-BAR-DROPPED-RULE). The Annotations tab's filter bar dropped a region, start or end
// value it could not read, so `type=gene; region=chr1` showed every gene on every chromosome. With no `;` it read only
// `key:` forms, so `chr=NC_045512` or the placeholder's own `type=gene` became a name search with 0 rows. Neither showed
// words. A region with no range is now the whole chromosome, every key reads with `=` and `:` on both routes, and a rule
// the bar cannot apply adds nothing and says "Rule not applied" with the form to write.

import XCTest
@testable import LungfishApp
@testable import LungfishWorkflow

@MainActor
final class AnnotationFilterBarDroppedRuleTests: XCTestCase {
    private static let regionWords = "Write region=<chromosome>:<start>-<end>, such as region=chr1:1-1000."

    // MARK: - The brief's texts

    func testAnUnreadRegionSaysWhyAndARegionWithNoRangeIsTheWholeChromosome() throws {
        let (dropped, line) = parsedWithSummary("type=gene; region=chr1:1,000-2,000")
        XCTAssertNil(dropped.chromosome, "an unread region sets no chromosome")
        XCTAssertEqual(dropped.typeFilter, ["gene"], "the type rule beside it still applies")
        XCTAssertTrue(line.contains("Rule not applied (region=chr1:1,000-2,000. \(Self.regionWords))"), "found \"\(line)\"")
        for text in ["region=chr1", "type=gene; region=chr1", "region:chr1", "region:chr1; type=gene"] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertEqual(query.chromosome, "chr1", "\(text) is the whole chromosome")
            XCTAssertNil(query.start, text)
            XCTAssertNil(query.end, text)
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
        }
        let range = try XCTUnwrap(AnnotationTableDrawerView(frame: .zero).parseRange("1-100"))
        for text in ["region=NC_045512.2:1-100", "region:NC_045512.2:1-100", "type=gene; region=NC_045512.2:1-100"] {
            let query = parsed(text)
            XCTAssertEqual(query.chromosome, "NC_045512.2", text)
            XCTAssertEqual(query.start, range.start, text)
            XCTAssertEqual(query.end, range.end, text)
            XCTAssertEqual(query.nameFilter, "", text)
        }
        for text in ["chr=NC_045512", "chrom=NC_045512", "chromosome=NC_045512", "chr:NC_045512"] {
            let query = parsed(text)
            XCTAssertEqual(query.chromosome, "NC_045512", "\(text) filters to that chromosome")
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
        }
        XCTAssertEqual(parsed("type=gene").typeFilter, ["gene"])
        XCTAssertEqual(parsed("type=gene").nameFilter, "")
        XCTAssertEqual(parsed("text=geneX").nameFilter, "geneX")
        let name = parsed("geneX")
        XCTAssertEqual(name.nameFilter, "geneX", "a bare word stays a name search")
        XCTAssertNil(name.chromosome)
        for (text, clause, words) in [("chr=chr1; start=1,000", "start=1,000", "Write start=<number>, such as start=100."),
                                      ("start:1,000", "start=1,000", "Write start=<number>, such as start=100."),
                                      ("end=2,000; type=gene", "end=2,000", "Write end=<number>, such as end=100.")] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertNil(query.start, text)
            XCTAssertNil(query.end, text)
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertTrue(line.contains("Rule not applied (\(clause). \(words))"), "\(text) must say why, found \"\(line)\"")
        }
    }

    // MARK: - A spaced rule with no semicolon

    /// Fix ANNBAR3 ruling 2 (ANNOTATION-BAR-SPACED-RULE). With no `;` the bar split at white space before it read a rule, so
    /// `type = gene`, `text ~ geneX` or `chr = NC_045512` searched names for the literal text, 0 rows with no words, and
    /// `type= gene` set an empty type and searched names for "gene". A spaced rule on a key the bar reads now reads as the
    /// Variants bar reads one, and applies or says "Rule not applied".
    func testASpacedRuleWithNoSemicolonIsReadAsTheRule() {
        for text in ["type = gene", "type= gene", "type =gene", "type : gene", "type: gene", "type :gene"] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertEqual(query.typeFilter, ["gene"], text)
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
        }
        XCTAssertEqual(parsed("text ~ geneX").nameFilter, "geneX")
        XCTAssertEqual(parsed("chr = NC_045512").chromosome, "NC_045512")
        XCTAssertEqual(parsed("chr = NC_045512").nameFilter, "")
        let both = parsed("chr = NC_045512 type = gene")
        XCTAssertEqual(both.chromosome, "NC_045512")
        XCTAssertEqual(both.typeFilter, ["gene"])
        XCTAssertEqual(both.nameFilter, "")
        for (text, clause) in [("chr != NC_045512", "chr!=NC_045512"), ("start > 100", "start>100")] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertNil(query.chromosome, text)
            XCTAssertNil(query.start, text)
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertTrue(line.contains("Rule not applied (\(clause). Write "), "\(text) must say why, found \"\(line)\"")
        }
        // Words that are no key of this bar keep their name search, as before.
        XCTAssertEqual(parsed("my gene = x").nameFilter, "my gene = x")
        XCTAssertEqual(parsed("geneX").nameFilter, "geneX")
    }

    // MARK: - The Annotations matrix

    /// Every key `parseAnnotationFilterText` reads, with `=`, `:` and `!=`, alone, before `; type=gene` and after
    /// `type=gene;`. The outcome follows the rules: `=` and `:` apply the key as written, and `!=`, which the bar read as
    /// `=`, says "Rule not applied" with the clause and sets nothing. No known key may become a name search or be dropped,
    /// and the type rule beside it always applies.
    func testEveryAnnotationKeyWithEqualsColonAndNotEqualsAppliesOrSaysWhyNot() throws {
        let probe = AnnotationTableDrawerView(frame: .zero)
        let locus = try XCTUnwrap(probe.parseRange("1-100"))
        let bounds = try XCTUnwrap(probe.parseRange("100-200"))
        typealias Query = AnnotationTableDrawerView.AnnotationFilterQuery
        let keys: [(key: String, value: String, check: (Query) -> Bool)] = [
            ("text", "geneX", { $0.nameFilter == "geneX" }), ("name", "geneX", { $0.nameFilter == "geneX" }),
            ("id", "geneX", { $0.nameFilter == "geneX" }), ("type", "gene", { $0.typeFilter == ["gene"] }),
            ("chr", "NC_1", { $0.chromosome == "NC_1" }), ("chrom", "NC_1", { $0.chromosome == "NC_1" }),
            ("chromosome", "NC_1", { $0.chromosome == "NC_1" }), ("strand", "+", { $0.strand == "+" }),
            ("start", "100", { $0.start == bounds.start }), ("end", "200", { $0.end == bounds.end }),
            ("region", "NC_1:1-100", { $0.chromosome == "NC_1" && $0.start == locus.start && $0.end == locus.end }),
            ("region", "NC_1", { $0.chromosome == "NC_1" && $0.start == nil && $0.end == nil }),
        ]
        for (key, value, check) in keys {
            for op in ["=", ":", "!="] {
                let clause = "\(key)\(op)\(value)"
                for text in [clause, "\(clause); type=gene", "type=gene; \(clause)"] {
                    let (query, line) = parsedWithSummary(text)
                    let paired = text.contains(";")
                    if paired {
                        XCTAssertEqual(query.typeFilter, ["gene"], "the type rule beside \(text) still applies")
                    }
                    if op == "!=" {
                        XCTAssertTrue(line.contains("Rule not applied (\(clause). "), "\(text) must say why, found \"\(line)\"")
                        XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
                        XCTAssertNil(query.chromosome, "\(text) must set no chromosome")
                        XCTAssertNil(query.strand, "\(text) must set no strand")
                        XCTAssertNil(query.start, "\(text) must set no start")
                        XCTAssertNil(query.end, "\(text) must set no end")
                        if !paired {
                            XCTAssertNil(query.typeFilter, "\(text) must set no type")
                        }
                    } else {
                        XCTAssertTrue(check(query), "\(text) applies as written")
                        XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
                        if !["text", "name", "id"].contains(key) {
                            XCTAssertEqual(query.nameFilter, "", "\(text) became a name search")
                        }
                    }
                }
            }
        }
    }

    // MARK: - The full matrix (fix ANNBAR3 ruling 3)

    /// The eleven keys the Annotations bar reads, times the ten parser operators and `:`, times four spacings (none, both
    /// sides, before only, after only), times three placements (alone, after `;` with another rule, beside another rule
    /// with no `;`). The head applies each rule as written or says "Rule not applied", never runs a silent name search and
    /// never drops a rule. The export row flags exactly the texts where f7cfdf6c0's parse, modelled from its code in
    /// ``olderFilter(_:)``, sets a different filter than the head applies.
    func testTheFullMatrixAppliesOrRefusesEveryCaseAndTheRowFlagsExactlyWhereF7cfdf6c0Differs() throws {
        // One drawer for all 1452 cases, since a drawer per case is slow and the parse reads only the text.
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.activeTab = .annotations
        let locus = try XCTUnwrap(drawer.parseRange("1-100"))
        let bounds = try XCTUnwrap(drawer.parseRange("100-200"))
        typealias Query = AnnotationTableDrawerView.AnnotationFilterQuery
        let keys: [(key: String, value: String, check: (Query) -> Bool)] = [
            ("text", "geneX", { $0.nameFilter == "geneX" }), ("name", "geneX", { $0.nameFilter == "geneX" }),
            ("id", "geneX", { $0.nameFilter == "geneX" }), ("type", "gene", { $0.typeFilter == ["gene"] }),
            ("chr", "NC_1", { $0.chromosome == "NC_1" }), ("chrom", "NC_1", { $0.chromosome == "NC_1" }),
            ("chromosome", "NC_1", { $0.chromosome == "NC_1" }), ("strand", "+", { $0.strand == "+" }),
            ("start", "100", { $0.start == bounds.start }), ("end", "200", { $0.end == bounds.end }),
            ("region", "NC_1:1-100", { $0.chromosome == "NC_1" && $0.start == locus.start && $0.end == locus.end }),
        ]
        func parsedWithSummary(_ text: String) -> (Query, String) {
            drawer.debugSetAnnotationFilterText(text)
            return (drawer.parseAnnotationFilterText(text), drawer.chipSummaryLabel.stringValue)
        }
        for (key, value, check) in keys {
            let besideSemicolon = key == "type" ? "strand=+" : "type=gene"
            let besideColon = key == "type" ? "strand:+" : "type:gene"
            let besideApplied: (Query) -> Bool = key == "type" ? { $0.strand == "+" } : { $0.typeFilter == ["gene"] }
            for op in ["=", "!=", "~", "!~", ">", "<", ">=", "<=", "^=", "$=", ":"] {
                let clause = "\(key)\(op)\(value)"
                let applies = op == "=" || op == ":" || (op == "~" && ["text", "name", "id"].contains(key))
                for typed in [clause, "\(key) \(op) \(value)", "\(key) \(op)\(value)", "\(key)\(op) \(value)"] {
                    for (text, paired) in [(typed, false), ("\(besideSemicolon); \(typed)", true), ("\(besideColon) \(typed)", true)] {
                        let (query, line) = parsedWithSummary(text)
                        if paired {
                            XCTAssertTrue(besideApplied(query), "the rule beside \(text) still applies")
                        }
                        if applies {
                            XCTAssertTrue(check(query), "\(text) applies as written")
                            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
                            if !["text", "name", "id"].contains(key) {
                                XCTAssertEqual(query.nameFilter, "", "\(text) became a name search")
                            }
                        } else {
                            XCTAssertTrue(line.contains("Rule not applied (\(clause). "), "\(text) must say why, found \"\(line)\"")
                            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
                            XCTAssertNil(query.chromosome, "\(text) must set no chromosome")
                            XCTAssertNil(query.start, "\(text) must set no start")
                            XCTAssertNil(query.end, "\(text) must set no end")
                            if key != "type" {
                                XCTAssertNil(query.strand, "\(text) must set no strand")
                            }
                            if !paired || key == "type" {
                                XCTAssertNil(query.typeFilter, "\(text) must set no type")
                            }
                        }
                        let differs = olderFilter(text, probe: drawer) != Filter(query)
                        XCTAssertEqual(flaggedByTheExportRow(text), differs,
                                       "\(text): f7cfdf6c0 \(differs ? "set a different filter" : "set the same filter")")
                    }
                }
            }
        }
    }

    /// The filter an Annotations bar parse sets.
    private struct Filter: Equatable {
        var name = ""
        var type: Set<String>?
        var chromosome: String?
        var strand: String?
        var start: Int?
        var end: Int?

        init() {}

        init(_ query: AnnotationTableDrawerView.AnnotationFilterQuery) {
            (name, type, chromosome, strand, start, end) =
                (query.nameFilter, query.typeFilter, query.chromosome, query.strand, query.start, query.end)
        }
    }

    /// f7cfdf6c0's `parseAnnotationFilterText`, from `git show f7cfdf6c0:Sources/LungfishApp/Views/Viewer/
    /// AnnotationTableDrawerView+Filtering.swift` (`:1401-1464`). A `;` text is cut by its `parseSearchClauses` (`:1359-1376`):
    /// the first operator of its list found anywhere, key and value trimmed. Its `;` arm switches on the key alone, so every
    /// operator reads as `=`. A text with no `;` is cut at white space and reads only `type:`, `chr:`, `chrom:`, `strand:`,
    /// `start:`, `end:` and `region:`. Its `parseRange` reads two numbers only (`:2135-2143`).
    private func olderFilter(_ text: String, probe: AnnotationTableDrawerView) -> Filter {
        func region(_ value: String) -> (chromosome: String, start: Int, end: Int)? {
            let pieces = value.split(separator: ":", maxSplits: 1).map(String.init)
            guard pieces.count == 2, !pieces[0].isEmpty, pieces[1].contains("-"), let range = probe.parseRange(pieces[1]) else { return nil }
            return (pieces[0], range.start, range.end)
        }
        func stored(_ value: String) -> (start: Int, end: Int)? { Int(value).flatMap { probe.parseRange("\($0)-\($0)") } }
        var filter = Filter()
        var free: [String] = []
        func set(region parsed: (chromosome: String, start: Int, end: Int)) {
            (filter.chromosome, filter.start, filter.end) = (parsed.chromosome, parsed.start, parsed.end)
        }
        if text.contains(";") {
            let operators = ["!~", "^=", "$=", ">=", "<=", "!=", "~", ">", "<", "="]
            for segment in text.split(separator: ";") {
                let token = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty else { continue }
                guard let at = operators.lazy.compactMap({ token.range(of: $0) }).first else {
                    free.append(token)
                    continue
                }
                let key = token[..<at.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = token[at.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                switch key {
                case "chr", "chrom", "chromosome": filter.chromosome = value
                case "strand": filter.strand = value
                case "start": filter.start = stored(value)?.start
                case "end": filter.end = stored(value)?.end
                case "region": if let parsed = region(value) { set(region: parsed) }
                case "type":
                    let types = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    if !types.isEmpty { filter.type = Set(types) }
                default: free.append(value)
                }
            }
        } else {
            for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
                func after(_ prefix: String) -> String? { word.lowercased().hasPrefix(prefix) ? String(word.dropFirst(prefix.count)) : nil }
                if let value = after("type:") {
                    filter.type = [value]
                } else if let value = after("chr:") ?? after("chrom:") {
                    filter.chromosome = value
                } else if let value = after("strand:") {
                    filter.strand = value
                } else if let value = after("start:"), let parsed = stored(value) {
                    filter.start = parsed.start
                } else if let value = after("end:"), let parsed = stored(value) {
                    filter.end = parsed.end
                } else if let value = after("region:"), let parsed = region(value) {
                    set(region: parsed)
                } else {
                    free.append(word)
                }
            }
        }
        filter.name = free.joined(separator: " ")
        return filter
    }

    /// Whether a `bundle export-annotation-table` record of the Annotations tab under `text`, written by Preview 2026.11.24,
    /// shows ANNOTATION-BAR-DROPPED-RULE.
    private func flaggedByTheExportRow(_ text: String) -> Bool {
        var envelope = ProvenanceEnvelope.fixture(
            workflowName: "lungfish bundle export-annotation-table",
            argv: ["lungfish-cli", "bundle", "export-annotation-table", "/p/b.lungfishref", "--tab", "annotations"]
        )
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.24 (17377)")
        envelope.options = ProvenanceOptions(
            explicit: ["tab": .string("annotations"), "outputFormat": .string("tsv")],
            resolvedDefaults: ["query": .array([.string("text=\(text)"), .string("types=gene")]), "rowCount": .integer(1)]
        )
        guard let kind = AffectedResults.kind(of: envelope) else { return false }
        return AffectedResults.rows(for: envelope, kind: kind).contains { $0.backlogID == "ANNOTATION-BAR-DROPPED-RULE" }
    }

    // MARK: - Helpers

    private func parsed(_ text: String) -> AnnotationTableDrawerView.AnnotationFilterQuery {
        AnnotationTableDrawerView(frame: .zero).parseAnnotationFilterText(text)
    }

    /// The parse of `text` and the chip bar's summary line once the Annotations tab holds `text` as its filter.
    private func parsedWithSummary(_ text: String) -> (AnnotationTableDrawerView.AnnotationFilterQuery, String) {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.activeTab = .annotations
        drawer.debugSetAnnotationFilterText(text)
        return (drawer.parseAnnotationFilterText(text), drawer.chipSummaryLabel.stringValue)
    }
}
