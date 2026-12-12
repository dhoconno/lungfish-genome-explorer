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
    /// `DP > 5`, with no words, and an export wrote the rows the table showed. The fixes from c88e3e683 to 82df74f91 read
    /// each such rule as written or refuse it with words. The export's record keeps the bar text, so the row shows on an
    /// export whose text holds such a rule (``exportedVariantsUnderMisreadBarText(_:)``).
    ///
    /// Fix ANNBAR (ruling BIOQ6) adds the Annotations twin: the Annotations bar dropped a region, start or end value it
    /// could not read, and with no `;` read only `key:` forms (``exportedAnnotationsUnderADroppedRule(_:)``).
    static let variantTableExportRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "VARIANT-BAR-NEGATED-FILTER-TYPE", kinds: [.variantTableExportNegatedRule], firstBuild: nil,
            lastBuild: 17377,
            sentence: "The version that wrote this table misread some filter rules, such as filter!=PASS or a single Chromosome "
                + "rule, as their opposite or as no rows, so the table may hold the wrong calls or none.",
            whatToDo: "Export the table again with this version.",
            fixCommit: "82df74f91"
        ),
        AffectedResultRow(
            backlogID: "ANNOTATION-BAR-DROPPED-RULE", kinds: [.annotationTableExportDroppedRule], firstBuild: nil,
            lastBuild: 17377,
            sentence: "The version that wrote this table misread some filter rules, such as region=chr1 after a semicolon or "
                + "chr=NC_045512 on its own, as no filter or as no rows, so the table may hold annotations from outside the "
                + "region or none.",
            whatToDo: "Export the table again with this version.",
            fixCommit: "2f92ac554"
        ),
        // Lane AFF1 item 2 (review CLINVAR blocker 1). Up to Stable 2026.11.27 (18228) the ClinVar Pathogenic chip and a bar
        // rule on `CLNSIG`, `clinvar` or `clinvar_sig` read `CLNDN` when the file had no significance key, so a disease name
        // such as `Enteropathogenic_E._coli_infection` matched `%athogenic%`. 48beba0f1 (build 18249) reads significance keys
        // only. `CLNDN` closed every ClinVar key list from the first, so no first build is set. The record keeps no INFO key of
        // the source, so the row shows on any Variants export under such a chip or rule (``exportedVariantsUnderAClinvarRule(_:)``)
        // and its sentence says "If".
        AffectedResultRow(
            backlogID: "VARIANT-CLINVAR-CLNDN-MATCH", kinds: [.variantTableExportClinvarDiseaseName], firstBuild: nil,
            lastBuild: 18228,
            sentence: "If the file behind this table named ClinVar diseases (CLNDN) but had no ClinVar significance (CLNSIG), "
                + "the version that wrote it took a variant whose disease name holds the letters \"pathogenic\" as pathogenic, "
                + "so the table may hold variants that are not pathogenic and may leave out variants that are.",
            whatToDo: "Export the table again with this version, which offers no ClinVar Pathogenic filter for such a file.",
            fixCommit: "48beba0f1"
        ),
    ]

    /// The name the Variants tab's ClinVar Pathogenic chip records in its `tokens=` entry (`VariantDatabase+Query.swift:467`).
    static let clinvarPathogenicToken = "clinvarPathogenic"
    /// The keys, in lower case, of a bar rule that builds up to 18228 read on `CLNDN` when the file had no significance key.
    static let clinvarSignificanceBarKeys: Set<String> = ["clnsig", "clinvar", "clinvar_sig"]

    /// Whether a `bundle export-annotation-table` record wrote the Variants tab under the ClinVar Pathogenic chip, a
    /// ``clinvarPathogenicToken`` name in a `tokens=` entry of its resolved `query`, or under bar text with a `~` rule on a
    /// key of ``clinvarSignificanceBarKeys``. A text with a `;` is cut at each `;`. One without is read whole and word by word
    /// at its white space, so `ClinVar_SIG ~ athogenic` and `qual>=30 clinvar_sig~athogenic` match, and `CLNDN~athogenic`
    /// and `CLNSIG=Pathogenic` do not.
    static func exportedVariantsUnderAClinvarRule(_ envelope: ProvenanceEnvelope) -> Bool {
        // A Genotypes export ran the same chips and bar (lane AFF4 item 4, ``variantFilteredExportTabs``).
        guard case .string(let tab)? = envelope.options.explicit["tab"], variantFilteredExportTabs.contains(tab),
              case .array(let query)? = envelope.options.resolvedDefaults["query"] else { return false }
        let chip = query.contains { entry in
            guard case .string(let line) = entry, line.hasPrefix("tokens=") else { return false }
            return line.dropFirst("tokens=".count).split(separator: ",").contains {
                $0.trimmingCharacters(in: .whitespaces) == clinvarPathogenicToken
            }
        }
        if chip { return true }
        guard let text = exportedVariantBarText(envelope) else { return false }
        let clauses = text.contains(";")
            ? text.split(separator: ";").map(String.init)
            : [text] + text.split(whereSeparator: \.isWhitespace).map(String.init)
        return clauses.contains { raw in
            guard let clause = barClause(raw), let key = clause.key?.lowercased() else { return false }
            return clause.op == "~" && clinvarSignificanceBarKeys.contains(key)
        }
    }

    /// The bar text a `bundle export-annotation-table` record of the tab `tab` wrote under, read from the `text=` entry of
    /// its resolved `query` (`AnnotationTableDrawerView+ExportCapture.swift:350`, `:357`), or nil for another tab.
    static func exportedBarText(_ envelope: ProvenanceEnvelope, tab expected: AnnotationTableExport.Tab) -> String? {
        guard case .string(let tab)? = envelope.options.explicit["tab"], tab == expected.rawValue,
              case .array(let query)? = envelope.options.resolvedDefaults["query"] else { return nil }
        return query.lazy.compactMap { entry -> String? in
            guard case .string(let line) = entry, line.hasPrefix("text=") else { return nil }
            return String(line.dropFirst("text=".count))
        }.first
    }

    /// Whether a `bundle export-annotation-table` record wrote the Variants or Genotypes tab under bar text that builds up to
    /// 17377 misread (a Genotypes export parses the same Variants bar, lane AFF4 review B2).
    static func exportedVariantsUnderMisreadBarText(_ envelope: ProvenanceEnvelope) -> Bool {
        exportedVariantBarText(envelope).map(olderBuildsMisreadABarRule) ?? false
    }

    /// Whether a `bundle export-annotation-table` record wrote the Annotations tab under bar text f7cfdf6c0 misread.
    static func exportedAnnotationsUnderADroppedRule(_ envelope: ProvenanceEnvelope) -> Bool {
        exportedBarText(envelope, tab: .annotations).map(olderBuildsMisreadAnAnnotationsRule) ?? false
    }

    /// The keys f7cfdf6c0's Annotations bar read, in lower case (`parseAnnotationFilterText`).
    static let annotationBarKeys: Set<String> = [
        "text", "name", "id", "type", "chr", "chrom", "chromosome", "strand", "start", "end", "region",
    ]

    /// Whether f7cfdf6c0's Annotations bar misread `text`, which this version reads or refuses with words (ruling BIOQ6
    /// items 5 to 8). (a) With a `;`: an unread region, start or end clause beside another non-empty clause it applied. A
    /// text whose only clauses are dropped ones showed every row, so it is not this row's. (b) With no `;`: a word on a key
    /// the bar reads written with any operator, since f7cfdf6c0 read only `:` there, or `region:`, `start:` or `end:` with a
    /// value it could not read. f7cfdf6c0 made each a name search with 0 rows. So it did with white space between a key and
    /// its operator or value, which it cut into name words and this version reads as one rule (ANNOTATION-BAR-SPACED-RULE).
    static func olderBuildsMisreadAnAnnotationsRule(_ text: String) -> Bool {
        if text.contains(";") {
            return olderBuildsDroppedAClauseBesideAnother(text, key: { annotationBarKeys.contains($0) })
                || text.split(separator: ";").contains { olderBuildsMisreadAnAnnotationsClause(String($0)) }
        }
        // This version cuts the text as its bar does (2f92ac554), so a spaced rule on a key it reads is one token.
        let tokens = VariantSmartFilter.tokens(of: text, keys: annotationBarKeys, includeBarKeys: false)
        if tokens.count < text.split(whereSeparator: \.isWhitespace).count { return true }
        return tokens.contains { token in
            // Any operator on a key the bar reads. f7cfdf6c0's no-`;` route read only `key:` and made every other form a
            // name search with 0 rows (review ANNBAR SF2, review ANNBAR2 SF1).
            if let clause = barClause(token), let key = clause.key, annotationBarKeys.contains(key.lowercased()) {
                return true
            }
            guard let colon = token.firstIndex(of: ":") else { return false }
            let key = token[..<colon].lowercased()
            // `chromosome:`, `text:`, `name:` or `id:` with any value, which f7cfdf6c0 made a name search (review ANNBAR SF2).
            if ["chromosome", "text", "name", "id"].contains(key) { return true }
            return ["region", "start", "end"].contains(key) && !olderBuildsReadAValue(key: key, String(token[token.index(after: colon)...]))
        }
    }

    /// Whether f7cfdf6c0's `;` route misread one Annotations clause: any operator on a key it reads that this version refuses
    /// (anything but `=`, and `~` on text, name or id), which it applied as `=` (f7cfdf6c0 `+Filtering.swift:1401-1432`), or
    /// `key:value` on such a key, which it made a name search with 0 rows (review ANNBAR SF2, BIOQ7 item 6).
    static func olderBuildsMisreadAnAnnotationsClause(_ raw: String) -> Bool {
        guard let clause = barClause(raw) else { return false }
        if let key = clause.key?.lowercased(), annotationBarKeys.contains(key) {
            return clause.op != "=" && !(clause.op == "~" && ["text", "name", "id"].contains(key))
        }
        guard clause.key == nil, let colon = clause.value.firstIndex(of: ":") else { return false }
        return annotationBarKeys.contains(clause.value[..<colon].trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// Whether a `;` text holds a region, start or end clause whose value f7cfdf6c0 could not read and so dropped, beside
    /// another non-empty clause that it applied. `isBound` names the keys whose start and end clauses count, so the
    /// Variants bar, which has no such keys, counts only its region clause (BIOQ6 item 10, aa9885bac).
    static func olderBuildsDroppedAClauseBesideAnother(_ text: String, key isBound: (String) -> Bool) -> Bool {
        let clauses = text.split(separator: ";").compactMap { barClause(String($0)) }
        let dropped = clauses.map { clause -> Bool in
            guard let key = clause.key?.lowercased(), clause.op == "=", key == "region" || (isBound(key) && ["start", "end"].contains(key))
            else { return false }
            return !olderBuildsReadAValue(key: key, clause.value)
        }
        return dropped.contains(true) && zip(clauses, dropped).contains { !$1 && !$0.value.isEmpty }
    }

    /// Whether f7cfdf6c0 read a region value (its `parseRegion`, one `:` and a `start-end` range) or a start or end value
    /// (`Int`).
    static func olderBuildsReadAValue(key: String, _ value: String) -> Bool {
        guard key == "region" else { return Int(value) != nil }
        let pieces = value.split(separator: ":", maxSplits: 1)
        return pieces.count == 2 && !pieces[0].isEmpty && barRange(String(pieces[1]))
    }

    /// Whether the Variants bar text `text` holds a rule that builds up to 17377 read as its opposite or as a filter no
    /// variant meets, with no words, and that this version reads as written or refuses with words. The oracle is f7cfdf6c0,
    /// Preview 2026.11.24. A text with a `;` is cut into clauses at each `;`, one without into tokens at its spaces, as its
    /// `parseVariantFilterText` cut them. A rule both builds read alike, such as `chromosome:7`, is not this row's.
    static func olderBuildsMisreadABarRule(_ text: String) -> Bool {
        if text.contains(";") {
            // An unread region dropped beside a rule f7cfdf6c0 applied is misread too (BIOQ6 item 10, aa9885bac).
            return text.split(separator: ";").contains { olderBuildsMisreadAClause(String($0)) }
                || olderBuildsDroppedAClauseBesideAnother(text, key: { _ in false })
        }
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
    /// The keys this version reads with a `:` as with `=` beyond `barColonKeys`, where f7cfdf6c0 made the text a name search
    /// (VARIANT-BAR-COLON-ANY-KEY, bc94df5b2).
    static let barColonKeysAdded: Set<String> = ["text", "name", "id", "region", "qual", "quality", "sc", "chromosome"]
    /// The operators of f7cfdf6c0's `InfoFilter.parse` in the order it looked for them, the first found anywhere.
    static let infoOperators = [">=", "<=", "!=", ">", "<", "=", "~"]

    /// Whether f7cfdf6c0 cut `text` at the first of `operators` found, in their order, where another starts further left.
    /// This version takes the leftmost, so a value may hold `>` or `<`, such as `HGVS=c.20A>T` (VARIANT-BAR-INFO-VALUE-GT,
    /// 4a7cc9ef1).
    static func olderBuildsCutAfterTheLeftmostOperator(_ text: String, operators: [String]) -> Bool {
        let starts = operators.compactMap { text.range(of: $0)?.lowerBound }
        guard let first = starts.first, let leftmost = starts.min() else { return false }
        return leftmost < first
    }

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
        // A second rule after a white space went into the first rule's value, such as `chr=7 pos=100-200`
        // (VARIANT-BAR-SPACE-JOINED-CLAUSE, 73ba77362).
        let colonKeys = barColonKeys.union(barColonKeysAdded)
        if barTokens(barWords(text), anyKey: true).dropFirst().contains(where: { token in
            colonKeys.contains { token.text.lowercased().hasPrefix($0 + ":") || token.text.lowercased().hasPrefix($0 + "=") }
        }) { return true }
        guard let key = clause.key else {
            guard let colon = clause.value.firstIndex(of: ":") else { return false }
            return colonKeys.contains(clause.value[..<colon].trimmingCharacters(in: .whitespaces).lowercased())
        }
        guard !opensASampleClause(key) else { return false }
        let lowered = key.lowercased()
        // A FILTER or type value that opens with `!` (12ace1cd4), and a position `parseRange` could not read, which the
        // clause dropped so every row showed (aa5b6c8a0).
        if ["filter", "type", "variant_type"].contains(lowered), clause.op == "=", clause.value.hasPrefix("!") { return true }
        if ["type", "variant_type"].contains(lowered), clause.op == "=", olderBuildsDroppedATypeName(clause.value) { return true }
        if ["pos", "range"].contains(lowered), clause.op == "=", !barRange(clause.value) { return true }
        return olderBuildsMisread(key: lowered, op: clause.op) || olderBuildsCutAfterTheLeftmostOperator(text, operators: barOperators)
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
        // A position f7cfdf6c0's `parseRange` could not read, such as one number, was an INFO key `pos` or a name search
        // (aa5b6c8a0).
        if after(["pos:", "range:", "pos=", "range="]) != nil { return true }
        if after(["region=", "text=", "name=", "id=", "text~", "name~", "id~"]) != nil { return true }
        // A colon on a key f7cfdf6c0 read only with `=` was a name search (bc94df5b2).
        if let colon = token.firstIndex(of: ":"), barClause(token)?.op == "", token.index(after: colon) < token.endIndex,
           barColonKeysAdded.contains(token[..<colon].lowercased()) { return true }
        if barComparison(token) { return false }
        if after(["variant_type="]) != nil { return true }
        // A FILTER or type value that opens with `!` was read as that text (12ace1cd4).
        if let value = after(["type:", "type=", "variant_type:", "filter=", "filter:"]), value.hasPrefix("!") { return true }
        if let value = after(["type:", "type=", "variant_type:"]), olderBuildsDroppedATypeName(value) { return true }
        if after(["type:", "type=", "variant_type:", "genes=", "genelist=", "gene_list=", "genes:", "genelist:", "gene_list:",
                  "filter=", "filter:"]) != nil { return false }
        guard !opensASampleClause(token), let clause = barClause(token), let key = clause.key else { return false }
        return olderBuildsMisread(key: key.lowercased(), op: clause.op)
            || olderBuildsCutAfterTheLeftmostOperator(token, operators: infoOperators)
    }

    /// Whether a type list names `Indel` or `SNV` in any letter case, or `SNP` in another case. f7cfdf6c0 compared each
    /// name as written and no database stores one, so the list dropped those calls, and the built-in `Indels Only` preset
    /// showed 0 rows with no words. 82df74f91 reads each as its chip's types (INDELPRESET, ruling BIOQ10 item 5).
    static func olderBuildsDroppedATypeName(_ value: String) -> Bool {
        value.split(whereSeparator: { $0 == "," || $0 == "|" }).contains { raw in
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return ["indel", "snv"].contains(name.lowercased()) || (name.lowercased() == "snp" && name != "SNP")
        }
    }

    /// Whether this version reads `token` as a rule, a refusal with words or a name search of a value, and not as a name
    /// search of the token itself.
    static func thisVersionReadsARule(_ token: String) -> Bool {
        let lowered = token.lowercased()
        let rules = ["chr:", "chrom:", "chr=", "chrom=", "chromosome=", "region=", "text=", "name=", "id=", "text~", "name~", "id~",
                     "type:", "type=", "variant_type:", "variant_type=", "genes=", "genelist=", "gene_list=", "genes:", "genelist:",
                     "gene_list:", "filter=", "filter:"] + barColonKeysAdded.map { $0 + ":" }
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
