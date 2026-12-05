// AffectedResults+VariantTableExport.swift - The affected row of a Variants table exported under bar text older builds misread
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension AffectedResults.RecordName {
    /// `lungfish bundle export-annotation-table`, which the app's table export runs too (`AnnotationTableExport.swift:18`).
    public static let exportAnnotationTable = AnnotationTableExport.workflowName
}

extension AffectedResults {
    /// Lane AFF11 row 2 (rulings BIOQ Q1 and BIOQ3 item 7). Up to Preview 2026.11.24 (17377) the Variants filter bar read
    /// some rules as their opposite, such as `filter!=PASS; qual>=30`, or as a filter no variant meets, such as `chr=7` or
    /// `DP > 5`, with no words, and an export wrote the rows the table showed. The fixes from c88e3e683 to 800936879 read
    /// each such rule as written or refuse it with words. The export's record keeps the bar text, so the row shows on an
    /// export whose text holds such a rule (``exportedVariantsUnderMisreadBarText(_:)``).
    static let variantTableExportRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "VARIANT-BAR-NEGATED-FILTER-TYPE", kinds: [.variantTableExportNegatedRule], firstBuild: nil,
            lastBuild: 17377,
            sentence: "The version that wrote this table misread some filter rules, such as filter!=PASS or a single Chromosome "
                + "rule, as their opposite or as no rows, so the table may hold the wrong calls or none.",
            whatToDo: "Export the table again with this version.",
            fixCommit: "800936879"
        ),
    ]

    /// Whether a `bundle export-annotation-table` record wrote the Variants tab under bar text that builds up to 17377
    /// misread, read from the `text=` entry of its resolved `query` (`AnnotationTableDrawerView+ExportCapture.swift:357`).
    static func exportedVariantsUnderMisreadBarText(_ envelope: ProvenanceEnvelope) -> Bool {
        guard case .string(let tab)? = envelope.options.explicit["tab"], tab == AnnotationTableExport.Tab.variants.rawValue,
              case .array(let query)? = envelope.options.resolvedDefaults["query"] else { return false }
        let text = query.lazy.compactMap { entry -> String? in
            guard case .string(let line) = entry, line.hasPrefix("text=") else { return nil }
            return String(line.dropFirst("text=".count))
        }.first
        return text.map(olderBuildsMisreadABarRule) ?? false
    }

    /// Whether the Variants bar text `text` holds a rule that builds up to 17377 read as its opposite or as a filter no
    /// variant meets, with no words, and that this version reads as written or refuses with words. The oracle is f7cfdf6c0,
    /// Preview 2026.11.24. A text with a `;` is cut into clauses at each `;`, one without into tokens at its spaces, as its
    /// `parseVariantFilterText` cut them. A rule both builds read alike, such as `chromosome:7`, is not this row's.
    static func olderBuildsMisreadABarRule(_ text: String) -> Bool {
        if text.contains(";") { return text.split(separator: ";").contains { olderBuildsMisreadAClause(String($0)) } }
        let words = barWords(text)
        let olderSpans = Set(barTokens(words, anyKey: false).map { $0.span })
        return barTokens(words, anyKey: true).contains { token in
            // A token f7cfdf6c0 cut alike it read by its own branches. One this version joins from spaced words it read as
            // a name search of the words, such as `DP > 5` (c88e3e683, 0e6c3ec68, 7ff05cf82, 800936879).
            guard olderSpans.contains(token.span) else { return thisVersionReadsARule(token.text) }
            return token.span.count == 1 && olderBuildsMisreadAToken(token.text)
        }
    }

    /// The operators of a `;` clause in the order the bar looks for them, the first found anywhere in the clause.
    static let barOperators = ["!~", "^=", "$=", ">=", "<=", "!=", "~", ">", "<", "="]
    /// The keys the bar reads with a `:` (`knownClausePrefixes`).
    static let barColonKeys: Set<String> = [
        "chr", "chrom", "pos", "range", "type", "variant_type", "genes", "genelist", "gene_list", "filter",
    ]

    /// A clause as the bar splits it: the text before its operator (nil when empty or when it has none), the operator and
    /// the text after it, each trimmed. Nil for an empty clause.
    static func barClause(_ text: String) -> (key: String?, op: String, value: String)? {
        let clause = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clause.isEmpty else { return nil }
        for op in barOperators {
            guard let range = clause.range(of: op) else { continue }
            let key = clause[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return (key.isEmpty ? nil : key, op, clause[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return (nil, "", clause)
    }

    /// Whether f7cfdf6c0 read a clause on `key` (lower case) with `op` as an equality, as its opposite or as an INFO key no
    /// variant holds, where this version refuses it with words: filter and type with anything but `=`, qual and sc with
    /// `!=`, `~`, `^=`, `$=` or `!~` (0dfbf9bc9), a location or gene list key with anything but `=`, text, name and id with
    /// anything but `=` or `~`, and `!~`, `^=` or `$=` on any other key (5a48443d5, ebcb7037f).
    static func olderBuildsMisread(key: String, op: String) -> Bool {
        switch key {
        case "filter", "type", "variant_type": return op != "="
        case "qual", "quality", "sc", "samples", "samplecount": return ["!=", "~", "^=", "$=", "!~"].contains(op)
        case "chr", "chrom", "chromosome", "pos", "range", "region", "genes", "genelist", "gene_list": return op != "="
        case "text", "name", "id": return op != "=" && op != "~"
        default: return ["!~", "^=", "$="].contains(op)
        }
    }

    /// Whether f7cfdf6c0 misread a `;` clause. A clause with no operator on a key the bar reads with `:`, such as
    /// `filter:PASS` or `filter : PASS`, was a name search (2343a141c, 7ff05cf82). A `Sample[` or `count(` clause kept its route.
    static func olderBuildsMisreadAClause(_ text: String) -> Bool {
        guard let clause = barClause(text) else { return false }
        guard let key = clause.key else {
            guard let colon = clause.value.firstIndex(of: ":") else { return false }
            return barColonKeys.contains(clause.value[..<colon].trimmingCharacters(in: .whitespaces).lowercased())
        }
        return !opensASampleClause(key) && olderBuildsMisread(key: key.lowercased(), op: clause.op)
    }

    /// Whether f7cfdf6c0 misread a token of a text with no `;` that it cut as this version does. It read `chr=`, `chrom=`,
    /// `chromosome=`, `pos=` and `range=` with a range, `region=`, `text=`, `name=`, `id=`, `text~`, `name~` and `id~` as
    /// INFO keys no variant holds (ebcb7037f), `variant_type=` too (0c1cf0e0d), and each clause ``olderBuildsMisread(key:op:)``
    /// names. The branches both builds share come first, in this version's order.
    static func olderBuildsMisreadAToken(_ token: String) -> Bool {
        let lowered = token.lowercased()
        func after(_ prefixes: [String]) -> String? {
            prefixes.first { lowered.hasPrefix($0) }.map { String(token.dropFirst($0.count)) }
        }
        if after(["chr:", "chrom:"]) != nil { return false }
        if after(["chr=", "chrom=", "chromosome="]) != nil { return true }
        if let range = after(["pos:", "range:"]), barRange(range) { return false }
        if let range = after(["pos=", "range="]), barRange(range) { return true }
        if after(["region=", "text=", "name=", "id=", "text~", "name~", "id~"]) != nil { return true }
        if barComparison(token) { return false }
        if after(["variant_type="]) != nil { return true }
        if after(["type:", "type=", "variant_type:", "genes=", "genelist=", "gene_list=", "genes:", "genelist:", "gene_list:",
                  "filter=", "filter:"]) != nil { return false }
        guard !opensASampleClause(token), let clause = barClause(token), let key = clause.key else { return false }
        return olderBuildsMisread(key: key.lowercased(), op: clause.op)
    }

    /// Whether this version reads `token` as a rule, a refusal with words or a name search of a value, and not as a name
    /// search of the token itself.
    static func thisVersionReadsARule(_ token: String) -> Bool {
        let lowered = token.lowercased()
        let rules = ["chr:", "chrom:", "chr=", "chrom=", "chromosome=", "region=", "text=", "name=", "id=", "text~", "name~", "id~",
                     "type:", "type=", "variant_type:", "variant_type=", "genes=", "genelist=", "gene_list=", "genes:", "genelist:",
                     "gene_list:", "filter=", "filter:"]
        if rules.contains(where: lowered.hasPrefix) || opensASampleClause(token) || barComparison(token) { return true }
        if let prefix = ["pos:", "range:", "pos=", "range="].first(where: lowered.hasPrefix),
           barRange(String(token.dropFirst(prefix.count))) { return true }
        if let clause = barClause(token), let key = clause.key, olderBuildsMisread(key: key.lowercased(), op: clause.op) { return true }
        return VariantDatabase.InfoFilter.parse(token) != nil
    }

    static func opensASampleClause(_ text: String) -> Bool {
        ["sample[", "count("].contains { text.lowercased().hasPrefix($0) }
    }

    /// Whether `text` is a `start-end` range the bar reads, 1-based, with start at least 1 and end at least start.
    static func barRange(_ text: String) -> Bool {
        let parts = text.split(separator: "-", maxSplits: 1)
        guard parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]) else { return false }
        return start >= 1 && end >= start
    }

    /// Whether `token` is a QUAL or sample count comparison the bar reads with no `;`, such as `qual>=30`.
    static func barComparison(_ token: String) -> Bool {
        let lowered = token.lowercased()
        return ["qual", "quality", "sc", "samples", "samplecount"].contains { key in
            [">=", "<=", ">", "<", "="].contains { lowered.hasPrefix(key + $0) && Double(token.dropFirst((key + $0).count)) != nil }
        }
    }

    /// The words of a text with no `;`, cut at its spaces with the text inside `Sample[...]` kept whole, as both builds cut it.
    static func barWords(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            if character.isWhitespace {
                if !current.isEmpty { words.append(current) }
                current = ""
                continue
            }
            current.append(character)
            if character == "[", current.lowercased().hasSuffix("sample["), let close = text[index...].firstIndex(of: "]") {
                current.append(contentsOf: text[index...close])
                index = text.index(after: close)
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// The tokens `words` join into, each with the words it spans. A word joins the token before it when that token opens
    /// a clause and ends at an operator, or the word starts with one and the token is no whole `Sample[` clause yet.
    /// f7cfdf6c0 opened a clause only at `Sample[` or `count(`, with the operators `= < > !`. This version opens one at
    /// a bar key or an INFO key of the file's header too, with `~ ^ $ :` as well. Any word may be such a key, so `anyKey`
    /// opens a clause at every word.
    static func barTokens(_ words: [String], anyKey: Bool) -> [(text: String, span: Range<Int>)] {
        let operators: Set<Character> = anyKey ? ["=", "<", ">", "!", "~", "^", "$", ":"] : ["=", "<", ">", "!"]
        func opens(_ token: String) -> Bool {
            if opensASampleClause(token) { return true }
            let key = token.prefix { !operators.contains($0) }
            return anyKey && !key.isEmpty && token[key.endIndex...].allSatisfy { operators.contains($0) }
        }
        func continues(_ clause: String, with word: String) -> Bool {
            if let last = clause.last, operators.contains(last) { return true }
            guard let first = word.first, operators.contains(first) else { return false }
            return (try? VariantSmartFilter.parse(clause)) == nil
        }
        var tokens: [(text: String, span: Range<Int>)] = []
        for (index, word) in words.enumerated() {
            if let last = tokens.last, opens(last.text), continues(last.text, with: word) {
                tokens[tokens.count - 1] = (last.text + word, last.span.lowerBound..<(index + 1))
            } else {
                tokens.append((word, index..<(index + 1)))
            }
        }
        return tokens
    }
}
