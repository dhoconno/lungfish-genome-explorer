import Foundation

package enum ReportTableError: LocalizedError {
    case missing([String]), invalidHeader, invalidPreset, invalidRow, malformed, invalidFilter(String)
    package var errorDescription: String? {
        switch self {
        case .missing(let fields): "Missing columns — " + fields.joined(separator: ", ")
        case .invalidFilter(let field): "Check the filter value for \(field). Numeric comparisons require a finite number."
        case .invalidHeader: "The table needs a header with unique, nonempty column names."
        case .invalidPreset: "This output preset is invalid or uses an unsupported version."
        case .invalidRow: "Check the selected row numbers and ranges against the filtered table."
        case .malformed: "The table has inconsistent row lengths or an unterminated quoted field."
        }
    }
}

package struct ReportTable: Sendable {
    package let headers: [String]
    package let rows: [[String]]

    package init(headers: [String], rows: [[String]]) throws {
        guard !headers.isEmpty, !headers.contains(""), Set(headers).count == headers.count else {
            throw ReportTableError.invalidHeader
        }
        guard rows.allSatisfy({ $0.count == headers.count }) else { throw ReportTableError.malformed }
        self.headers = headers
        self.rows = rows
    }

    package init(contentsOf url: URL) throws {
        let input = try String(contentsOf: url, encoding: .utf8)
        let text = input.dropFirst(input.first == "\u{FEFF}" ? 1 : 0)
        let delimiter: Character = url.pathExtension.lowercased() == "csv" ? Self.csvDelimiter(header: text) : "\t"
        var records = [[String]]()
        var row = [String]()
        var value = ""
        var quoted = false
        var endedQuote = false
        for character in text {
            if quoted {
                if character == "\"" { quoted = false; endedQuote = true }
                else { value.append(character) }
            } else if character == delimiter || character.isNewline {
                row.append(value)
                value = ""
                endedQuote = false
                if character.isNewline {
                    records.append(row)
                    row = []
                    if records.count.isMultiple(of: 4096) { try Task.checkCancellation() }
                }
            } else if character == "\"" && (value.isEmpty || endedQuote) {
                if endedQuote { value.append("\"") }
                endedQuote = false
                quoted = true
            } else {
                guard !endedQuote else { throw ReportTableError.malformed }
                value.append(character)
            }
        }
        guard !quoted else { throw ReportTableError.malformed }
        if !row.isEmpty || !value.isEmpty || endedQuote { records.append(row + [value]) }
        guard let header = records.first else { throw ReportTableError.invalidHeader }
        try self.init(headers: header, rows: Array(records.dropFirst()))
    }

    /// Nextclade writes its `.csv` with `;` between fields and `,` inside them (`C241T,C3037T`), as spreadsheets do
    /// where the decimal mark is a comma. A `.csv` whose header line holds `;` and no `,` outside quotes is read with
    /// `;`, and every other `.csv` with `,`. A quote opens where the reader opens one, at a field's start or right
    /// after a closing quote.
    private static func csvDelimiter(header text: Substring) -> Character {
        var quoted = false
        var fieldStart = true
        var endedQuote = false
        var semicolon = false
        for character in text {
            if quoted {
                if character == "\"" { quoted = false; endedQuote = true }
            } else if character.isNewline {
                break
            } else if character == "," {
                return ","
            } else if character == ";" {
                semicolon = true
                fieldStart = true
                endedQuote = false
            } else if character == "\"" && (fieldStart || endedQuote) {
                quoted = true
                endedQuote = false
            } else {
                fieldStart = false
                endedQuote = false
            }
        }
        return semicolon ? ";" : ","
    }

    /// The CLI and saved presentation use one-based source IDs, independent of the visible sort.
    package static func rowArgument(_ selection: Set<Int>) -> String {
        let indexes = IndexSet(selection.sorted())
        return indexes.rangeView.map { range in
            let first = range.lowerBound + 1
            return range.count == 1 ? String(first) : "\(first)-\(range.upperBound)"
        }.joined(separator: ",")
    }

    package func selectedRows(_ argument: String, in visibleIDs: [Int]) throws -> [Int] {
        var requested = IndexSet()
        for part in argument.split(separator: ",", omittingEmptySubsequences: false) {
            let ends = part.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = ends.first.flatMap({ Int($0) }), let last = ends.last.flatMap({ Int($0) }),
                  first > 0, first <= last, last <= rows.count else { throw ReportTableError.invalidRow }
            requested.insert(integersIn: (first - 1)..<last)
        }
        let selected = visibleIDs.filter { requested.contains($0) }
        guard !requested.isEmpty, selected.count == requested.count else { throw ReportTableError.invalidRow }
        return selected
    }

    package struct Sort: Codable, Sendable, Equatable {
        package let column: String
        package let ascending: Bool
        package init(column: String, ascending: Bool) { self.column = column; self.ascending = ascending }
    }

    package struct Filters: Codable, Equatable, Sendable {
        package enum Comparison: String, CaseIterable, Codable, Sendable {
            case contains, equals, atLeast, greaterThan, atMost, lessThan, isEmpty, isNotEmpty
        }

        package struct Rule: Codable, Equatable, Sendable {
            package var column: String
            package var comparison: Comparison
            package var value: String

            package init(column: String, comparison: Comparison, value: String = "") {
                self.column = column
                self.comparison = comparison
                self.value = value
            }

            fileprivate func predicate(headers: [String]) throws -> ([String]) -> Bool {
                guard let index = headers.firstIndex(of: column) else { throw ReportTableError.missing([column]) }
                switch comparison {
                case .isEmpty: return { $0[index].isEmpty }
                case .isNotEmpty: return { !$0[index].isEmpty }
                case .equals: return { $0[index] == value }
                case .contains:
                    guard !value.isEmpty else { throw ReportTableError.invalidFilter(column) }
                    return { $0[index].range(of: value, options: .caseInsensitive) != nil }
                case .atLeast, .atMost, .greaterThan, .lessThan:
                    guard let bound = Double(value), bound.isFinite else { throw ReportTableError.invalidFilter(column) }
                    let compare: (Double, Double) -> Bool
                    switch comparison {
                    case .atLeast: compare = (>=)
                    case .atMost: compare = (<=)
                    case .greaterThan: compare = (>)
                    case .lessThan: compare = (<)
                    default: throw ReportTableError.invalidFilter(column)
                    }
                    return { row in
                        guard let number = Double(row[index]), number.isFinite else { return false }
                        return compare(number, bound)
                    }
                }
            }
        }

        package var rules: [Rule]
        package var matchAny: Bool

        package init(rules: [Rule] = [], matchAny: Bool = false) {
            self.rules = rules
            self.matchAny = matchAny
        }

        package func validate(headers: [String]) throws {
            for rule in rules { _ = try rule.predicate(headers: headers) }
        }
    }

    package func rowIDs(query: String, order: [Sort], filters: Filters = .init()) throws -> [Int] {
        let tests = try filters.rules.map { try $0.predicate(headers: headers) }
        let keys = try order.map { key -> (Int, Bool) in
            guard let index = headers.firstIndex(of: key.column) else { throw ReportTableError.missing([key.column]) }
            return (index, key.ascending)
        }
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let matches = try rows.indices.filter { index in
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            let row = rows[index]
            if !tests.isEmpty {
                let keep = filters.matchAny ? tests.contains { $0(row) } : tests.allSatisfy { $0(row) }
                if !keep { return false }
            }
            return terms.allSatisfy { term in row.contains { $0.range(of: term, options: .caseInsensitive) != nil } }
        }
        guard !keys.isEmpty else { return matches }
        var comparisons = 0
        return try matches.sorted { lhs, rhs in
            comparisons += 1
            if comparisons.isMultiple(of: 4096) { try Task.checkCancellation() }
            for (col, ascending) in keys {
                let a = rows[lhs][col]
                let b = rows[rhs][col]
                if a == b { continue }
                let x = Double(a).flatMap { $0.isFinite ? $0 : nil }
                let y = Double(b).flatMap { $0.isFinite ? $0 : nil }
                if let x, let y {
                    if x == y { continue }
                    return ascending ? x < y : x > y
                }
                if (x == nil) != (y == nil) { return x != nil }
                return ascending ? a < b : a > b
            }
            return lhs < rhs
        }
    }
}

package struct ReportPreset: Codable, Sendable, Equatable, Identifiable {
    package struct Column: Codable, Sendable, Equatable {
        package var field: String
        package var title: String
        package var width: Double?
        package var number: Bool
        package var numberFormat: WorkbookNumberFormat? = nil
    }

    package let id: String
    package let version: Int
    package var name: String
    package var columns: [Column]
    package var includeReportedIndels: Bool? = nil

    package static let original = Self(id: "original", version: 1, name: "Original", columns: [])
    package static let ryan: Self = {
        let fields = "REGION REF POS ALT ALT_FREQ TOTAL_DP ALT_DP ALT_RV ALT_QUAL REF_DP REF_RV REF_QUAL GFF_FEATURE REF_AA POS_AA ALT_AA REF_CODON ALT_CODON PVAL PASS".components(separatedBy: " ")
        let labels = ". ref pos qry freq totDP qryDP qryRV qryQC refDP refRV refQC gene refAA posAA qryAA refCodon qryCodon pval pass".components(separatedBy: " ")
        let widths = [0.5, 2.67, 6.0, 10.33, 6.33, 7.33, 7.33, 6.33, 6.33, 7.33, 6.33, 5.0, 6.33, 2.17, 5.17, 2.17, 5.83, 5.33, 5.33, 4.0]
        return Self(id: "ryan-variant", version: 1, name: "Ryan — Variant workbook", columns: fields.indices.map {
            Column(field: fields[$0], title: labels[$0], width: widths[$0], number: $0 == 4 || $0 == 18,
                   numberFormat: $0 == 4 ? .general : ($0 == 18 ? .scientific : nil))
        }, includeReportedIndels: true)
    }()

    package func duplicate(named name: String) -> Self {
        Self(id: UUID().uuidString, version: version, name: name, columns: columns, includeReportedIndels: includeReportedIndels)
    }

    package func resolved(for table: ReportTable) throws -> [Column] {
        guard version == 1, !name.isEmpty, Set(columns.map(\.title)).count == columns.count, Set(columns.map(\.field)).count == columns.count,
              columns.allSatisfy({ ($0.width ?? 1) > 0 && ($0.width ?? 1) <= 255 && !$0.title.isEmpty }) else {
            throw ReportTableError.invalidPreset
        }
        if columns.isEmpty {
            return table.headers.map { Column(field: $0, title: $0, width: nil, number: false) }
        }
        let missing = columns.map(\.field).filter { !table.headers.contains($0) }
        guard missing.isEmpty else { throw ReportTableError.missing(missing) }
        return columns
    }

    package func project(_ table: ReportTable, rows selected: [Int]? = nil, forWorkbook: Bool = true) throws -> ScientificTableData {
        let layout = try resolved(for: table)
        let indices = layout.compactMap { table.headers.firstIndex(of: $0.field) }
        let columns = layout.map { column in
            var result = ScientificTableColumn(id: column.field, title: column.title)
            result.workbookWidth = column.width
            if column.number { result.workbookNumberFormat = column.numberFormat ?? .decimal }
            return result
        }
        let ids = selected ?? Array(table.rows.indices)
        let rows = try ids.map { row -> [ScientificTableCell] in
            guard table.rows.indices.contains(row) else { throw ReportTableError.invalidRow }
            if row.isMultiple(of: 512) { try Task.checkCancellation() }
            return indices.enumerated().map { offset, index in
                let value = table.rows[row][index]
                if value.isEmpty { return .empty }
                if forWorkbook, layout[offset].number, let number = Double(value), number.isFinite { return .number(number) }
                return .text(value)
            }
        }
        var report = ScientificTableData(name: "Report", columns: columns, rows: rows)
        if !forWorkbook { report.verbatimDelimitedText = true }
        if forWorkbook, includeReportedIndels == true {
            report.additionalSheets = [try Self.indelSheet(table, ids: ids)]
        }
        return report
    }

    /// Show only the existing annotations attached to signed ALT alleles.
    /// Do not combine feature rows, translate sequence or fill absent values.
    private static func indelSheet(_ table: ReportTable, ids: [Int]) throws -> ScientificTableData {
        let fields = ["GFF_FEATURE", "ALT", "REF_AA", "POS_AA", "ALT_AA"]
        let indexes = try fields.map { field in
            guard let column = table.headers.firstIndex(of: field) else { throw ReportTableError.missing([field]) }
            return column
        }
        let headings = ["Source row", "Gene", "Allele", "Reported ref AA", "Reported AA position", "Reported alt AA"]
        let columns = headings.map { ScientificTableColumn(id: $0, title: $0) }
        var annotations = [[ScientificTableCell]]()
        for id in ids {
            if id.isMultiple(of: 512) { try Task.checkCancellation() }
            let source = table.rows[id]
            let allele = source[indexes[1]]
            guard allele.count > 1, allele.hasPrefix("+") || allele.hasPrefix("-") else { continue }
            var values: [ScientificTableCell] = [.integer(Int64(id + 1))]
            for index in indexes { values.append(source[index].isEmpty ? .empty : .text(source[index])) }
            annotations.append(values)
        }
        return ScientificTableData(name: "Indels", columns: columns, rows: annotations)
    }
}
