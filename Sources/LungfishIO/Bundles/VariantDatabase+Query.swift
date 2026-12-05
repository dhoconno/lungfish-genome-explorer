// VariantDatabase+Query.swift - Region queries
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import SQLite3
import LungfishCore
import os.log

extension VariantDatabase {

    // MARK: - Region Query

    /// Queries variants overlapping a genomic region.
    ///
    /// This is the primary query for rendering — returns all variants whose
    /// `[position, end_pos)` interval overlaps the given `[start, end)` region.
    public func query(
        chromosome: String,
        start: Int,
        end: Int,
        types: Set<String> = [],
        minQuality: Double? = nil,
        onlyPassing: Bool = false,
        limit: Int = 50_000
    ) -> [VariantDatabaseRecord] {
        do {
            return try queryRegionThrowing(
                chromosome: chromosome,
                start: start,
                end: end,
                types: types,
                minQuality: minQuality,
                onlyPassing: onlyPassing,
                limit: limit
            )
        } catch {
            variantDBLogger.error("Failed to query variants: \(error.localizedDescription)")
            return []
        }
    }

    func queryRegionThrowing(
        chromosome: String,
        start: Int,
        end: Int,
        types: Set<String> = [],
        minQuality: Double? = nil,
        onlyPassing: Bool = false,
        limit: Int = 50_000
    ) throws -> [VariantDatabaseRecord] {
        guard let db else {
            throw VariantDatabaseError.openFailed("Database handle is nil")
        }

        var sql = "SELECT id, chromosome, position, end_pos, variant_id, ref, alt, variant_type, quality, filter, info, sample_count FROM variants"
        var conditions: [String] = []
        var bindingsText: [(Int32, String)] = []
        var bindingsInt64: [(Int32, Int64)] = []
        var bindingsDouble: [(Int32, Double)] = []
        var paramIndex: Int32 = 1

        conditions.append("chromosome = ?")
        bindingsText.append((paramIndex, chromosome))
        paramIndex += 1

        conditions.append("position < ?")
        bindingsInt64.append((paramIndex, Int64(end)))
        paramIndex += 1

        conditions.append("end_pos > ?")
        bindingsInt64.append((paramIndex, Int64(start)))
        paramIndex += 1

        if !types.isEmpty {
            let placeholders = types.map { _ in "?" }.joined(separator: ",")
            conditions.append("variant_type IN (\(placeholders))")
            for t in types.sorted() {
                bindingsText.append((paramIndex, t))
                paramIndex += 1
            }
        }

        if let minQ = minQuality {
            conditions.append("quality >= ?")
            bindingsDouble.append((paramIndex, minQ))
            paramIndex += 1
        }

        if onlyPassing {
            conditions.append("(filter = 'PASS' OR filter = '.' OR filter IS NULL)")
        }

        sql += " WHERE " + conditions.joined(separator: " AND ")
        sql += " ORDER BY position"
        sql += " LIMIT \(limit)"

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(db))
            throw VariantDatabaseError.queryFailed("Failed to prepare region query: \(message)")
        }
        guard let stmt else {
            throw VariantDatabaseError.queryFailed("Failed to prepare region query: missing SQLite statement")
        }

        for (idx, value) in bindingsText {
            variantDBBindText(stmt, idx, value)
        }
        for (idx, value) in bindingsInt64 {
            sqlite3_bind_int64(stmt, idx, value)
        }
        for (idx, value) in bindingsDouble {
            sqlite3_bind_double(stmt, idx, value)
        }

        return try readVariantRowsThrowing(stmt: stmt)
    }

    /// Queries variant count in a region (without fetching full records).
    public func queryCount(chromosome: String, start: Int, end: Int) -> Int {
        guard let db else { return 0 }

        let sql = "SELECT COUNT(*) FROM variants WHERE chromosome = ? AND position < ? AND end_pos > ?"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }

        variantDBBindText(stmt, 1, chromosome)
        sqlite3_bind_int64(stmt, 2, Int64(end))
        sqlite3_bind_int64(stmt, 3, Int64(start))

        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    /// Queries variants matching the per-sample smart-filter grammar.
    public func query(smartFilter text: String, limit: Int = 5000) throws -> [VariantDatabaseRecord] {
        try query(smartFilter: VariantSmartFilter.parse(text), limit: limit)
    }

    /// Queries variants matching a parsed per-sample smart-filter.
    public func query(smartFilter filter: VariantSmartFilter, limit: Int = 5000) throws -> [VariantDatabaseRecord] {
        guard let db else { return [] }
        let compiled = try filter.compileSQL(limit: limit)
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, compiled.sql, -1, &stmt, nil) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(db))
            throw VariantDatabaseError.openFailed(message)
        }
        for (index, binding) in compiled.bindings.enumerated() {
            let parameterIndex = Int32(index + 1)
            switch binding {
            case .text(let value):
                variantDBBindText(stmt, parameterIndex, value)
            case .double(let value):
                sqlite3_bind_double(stmt, parameterIndex, value)
            case .int(let value):
                sqlite3_bind_int64(stmt, parameterIndex, Int64(value))
            }
        }
        return readVariantRows(stmt: stmt!)
    }

    /// A filter expression on a VCF INFO field (e.g., `DP>20`, `AF>=0.05`).
    public struct InfoFilter: Sendable {
        public let key: String
        public let op: ComparisonOp
        public let value: String
        /// More keys the filter reads in the same step, after `key`. The High Impact token lists every impact key the
        /// file holds, so `ANN_IMPACT` and `CSQ_IMPACT` filter together and a variant is found by either.
        public let alsoKeys: [String]
        /// True when the filter was typed as the `gene` alias, so a GENEINFO key among its keys is compared by its
        /// entries (`wholeValueEquals`). A GENEINFO typed in full compares its whole value.
        public let isGeneAlias: Bool

        public enum ComparisonOp: String, Sendable {
            case gt = ">"
            case gte = ">="
            case lt = "<"
            case lte = "<="
            case eq = "="
            case neq = "!="
            case like = "~"
        }

        public init(key: String, op: ComparisonOp, value: String, alsoKeys: [String] = [], isGeneAlias: Bool = false) {
            self.key = key
            self.op = op
            self.value = value
            self.alsoKeys = alsoKeys
            self.isGeneAlias = isGeneAlias
        }

        /// Parses a filter string like "DP>20" or "AF>=0.05" or "GENE~BRCA".
        /// Returns nil if the string doesn't match any recognized pattern.
        public static func parse(_ text: String) -> InfoFilter? {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            // The operator that starts leftmost, the longest on a tie so ">=" wins over ">", so a value may hold one, as the
            // HGVS value of `HGVS=c.20A>T` does (VARIANT-BAR-INFO-VALUE-GT).
            let found = [ComparisonOp.gte, .lte, .neq, .gt, .lt, .eq, .like].compactMap { op in
                trimmed.range(of: op.rawValue).map { (op: op, range: $0) }
            }
            guard let match = found.min(by: { a, b in
                a.range.lowerBound != b.range.lowerBound
                    ? a.range.lowerBound < b.range.lowerBound : a.op.rawValue.count > b.op.rawValue.count
            }) else { return nil }
            let op = match.op
            let key = String(trimmed[trimmed.startIndex..<match.range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[match.range.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !value.isEmpty else { return nil }
            // Numeric operators require a numeric RHS; invalid numeric tokens are not filters.
            if op == .gt || op == .gte || op == .lt || op == .lte {
                guard Double(value) != nil else { return nil }
            }
            return InfoFilter(key: key, op: op, value: value)
        }

        /// SQL condition fragment for an EXISTS subquery on variant_info.
        func sqlCondition(paramIndex: inout Int32) -> (sql: String, bindings: [(Int32, String)]) {
            var bindings: [(Int32, String)] = []
            let allKeys = [key] + alsoKeys
            if let complement = aliasComplementCondition(allKeys, paramIndex: &paramIndex) { return complement }
            if let mixed = mixedKindsCondition(allKeys, paramIndex: &paramIndex) { return mixed }
            for name in allKeys {
                bindings.append((paramIndex, name))
                paramIndex += 1
            }
            let valueParam = paramIndex; paramIndex += 1
            // An equality or an inequality on a key that holds a comma-joined list tests the members of the list, so
            // `!=` keeps the variants that `=` drops. A value that holds a comma is a whole joined list, as the value
            // picker offers, and keeps the whole-value comparison.
            let matchesMember = (op == .eq || op == .neq) && !value.contains(",") && allKeys.allSatisfy(Self.holdsValueList)
            bindings.append((valueParam, op == .like ? SQLiteLikePattern.contains(value) : value))

            let cast = "CAST(vi.value AS REAL)"
            // One member of the list, compared in the case it is written, as `=` compares a whole value. Gene symbols
            // that differ only by case are different genes.
            let member = "instr(',' || vi.value || ',', ',' || ? || ',')"
            let cmp: String
            switch op {
            case .gt:   cmp = "\(cast) > CAST(? AS REAL)"
            case .gte:  cmp = "\(cast) >= CAST(? AS REAL)"
            case .lt:   cmp = "\(cast) < CAST(? AS REAL)"
            case .lte:  cmp = "\(cast) <= CAST(? AS REAL)"
            case .eq:
                cmp = matchesMember ? "\(member) > 0" : wholeValueEquals(paramIndex: &paramIndex, bindings: &bindings)
            case .neq:  cmp = matchesMember ? "\(member) = 0" : "vi.value != ?"
            case .like: cmp = likeCondition  // The ClinVar chip's `~athogenic` leaves out `Conflicting_*`.
            }

            let placeholders = allKeys.map { _ in "?" }.joined(separator: ", ")
            let keyMatch = alsoKeys.isEmpty ? "vi.key COLLATE NOCASE = ?" : "vi.key COLLATE NOCASE IN (\(placeholders))"
            let sql = "EXISTS (SELECT 1 FROM variant_info vi WHERE vi.variant_id = variants.id AND \(keyMatch) AND \(cmp))"
            return (sql: sql, bindings: bindings)
        }

        /// True when `name` holds a comma-joined list, as every `ANN_` and `CSQ_` part, impact key and plain gene key (`GENE`
        /// and `SYMBOL`) does, since a comma separates the items of a VCF INFO value. GENEINFO is `|`-joined, not this.
        static func holdsValueList(_ name: String) -> Bool {
            let upper = name.uppercased()
            return upper.hasPrefix("ANN_") || upper.hasPrefix("CSQ_") || upper == "GENE" || upper == "SYMBOL"
                || VariantDatabase.impactInfoKeys.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
    }

    /// Queries variants with optional type filter, name filter, INFO filters, and pre-materialized token caches.
    ///
    /// When `activeTokens` is non-empty, matching pre-materialized temp tables are used
    /// via INNER JOIN for instant filtering, and redundant WHERE clauses are skipped.
    public func queryForTable(
        chromosome: String? = nil,
        nameFilter: String = "",
        types: Set<String> = [],
        infoFilters: [InfoFilter] = [],
        sampleNames: Set<String> = [],
        smartFilter: VariantSmartFilter? = nil,
        activeTokens: Set<String> = [],
        limit: Int = 5000
    ) -> [VariantDatabaseRecord] {
        guard let db else { return [] }

        // Collect token JOINs and determine which WHERE clauses they supersede.
        var tokenJoins: [String] = []
        var supersededFilters = SupersededFilters()
        for token in activeTokens {
            if let join = tokenJoinSQL(for: token) {
                tokenJoins.append(join)
                supersededFilters.add(token)
            }
        }

        // Fall back to legacy high-impact JOIN for sole IMPACT=HIGH filter when no token cache.
        let useHighImpactJoin = tokenJoins.isEmpty && isHighImpactOnlyFilter(infoFilters)
        let effectiveInfoFilters = useHighImpactJoin ? [] : supersededFilters.filterInfoFilters(infoFilters, in: self)

        let useQualifiedCols = !tokenJoins.isEmpty || useHighImpactJoin
        let selectCols = useQualifiedCols
            ? "variants.id, variants.chromosome, variants.position, variants.end_pos, variants.variant_id, variants.ref, variants.alt, variants.variant_type, variants.quality, variants.filter, variants.info, variants.sample_count"
            : "id, chromosome, position, end_pos, variant_id, ref, alt, variant_type, quality, filter, info, sample_count"
        var sql = "SELECT \(selectCols) FROM variants"
        for join in tokenJoins { sql += " \(join)" }
        if useHighImpactJoin { sql += " \(highImpactJoinSQL())" }

        var conditions: [String] = []
        var bindings: [(Int32, VariantSmartBinding)] = []
        var paramIndex: Int32 = 1

        if let chromosome {
            conditions.append("variants.chromosome = ?")
            bindings.append((paramIndex, .text(chromosome)))
            paramIndex += 1
        }

        if !nameFilter.isEmpty {
            conditions.append("variants.variant_id LIKE ? ESCAPE '\\'")
            bindings.append((paramIndex, .text(SQLiteLikePattern.contains(nameFilter))))
            paramIndex += 1
        }

        if !types.isEmpty && !supersededFilters.typesSuperseded {
            let placeholders = types.map { _ in "?" }.joined(separator: ",")
            conditions.append("variants.variant_type IN (\(placeholders))")
            for t in types.sorted() {
                bindings.append((paramIndex, .text(t)))
                paramIndex += 1
            }
        }

        if !sampleNames.isEmpty {
            let sortedNames = sampleNames.sorted()
            let placeholders = sortedNames.map { _ in "?" }.joined(separator: ",")
            conditions.append("EXISTS (SELECT 1 FROM genotypes g WHERE g.variant_id = variants.id AND g.sample_name IN (\(placeholders)))")
            for sampleName in sortedNames {
                bindings.append((paramIndex, .text(sampleName)))
                paramIndex += 1
            }
        }

        for filter in effectiveInfoFilters {
            let (filterSQL, filterBindings) = filter.sqlCondition(paramIndex: &paramIndex)
            conditions.append(filterSQL)
            bindings.append(contentsOf: filterBindings.map { ($0.0, .text($0.1)) })
        }

        if let smartFilter {
            guard let compiledSmartFilter = try? smartFilter.compileSQLConditions() else { return [] }
            conditions.append(contentsOf: compiledSmartFilter.conditions)
            for binding in compiledSmartFilter.bindings {
                bindings.append((paramIndex, binding))
                paramIndex += 1
            }
        }

        if !conditions.isEmpty {
            sql += " WHERE " + conditions.joined(separator: " AND ")
        }
        sql += " ORDER BY variants.chromosome, variants.position LIMIT \(limit)"

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

        for (idx, value) in bindings {
            variantDBBindSmartBinding(stmt, idx, value)
        }

        return readVariantRows(stmt: stmt!)
    }

    /// Throwing export counterpart that distinguishes completion from SQLite
    /// interruption/failure and therefore cannot publish a truncated all-match export.
    public func queryForTableExport(
        chromosome: String? = nil,
        nameFilter: String = "",
        types: Set<String> = [],
        infoFilters: [InfoFilter] = [],
        sampleNames: Set<String> = [],
        smartFilter: VariantSmartFilter? = nil,
        activeTokens: Set<String> = [],
        limit: Int
    ) throws -> [VariantDatabaseRecord] {
        guard let db else { throw VariantDatabaseError.openFailed("Database handle is nil") }
        var tokenJoins: [String] = []
        var supersededFilters = SupersededFilters()
        for token in activeTokens {
            if let join = tokenJoinSQL(for: token) {
                tokenJoins.append(join)
                supersededFilters.add(token)
            }
        }
        let useHighImpactJoin = tokenJoins.isEmpty && isHighImpactOnlyFilter(infoFilters)
        let effectiveInfoFilters = useHighImpactJoin ? [] : supersededFilters.filterInfoFilters(infoFilters, in: self)
        let useQualifiedColumns = !tokenJoins.isEmpty || useHighImpactJoin
        let selectColumns = useQualifiedColumns
            ? "variants.id, variants.chromosome, variants.position, variants.end_pos, variants.variant_id, variants.ref, variants.alt, variants.variant_type, variants.quality, variants.filter, variants.info, variants.sample_count"
            : "id, chromosome, position, end_pos, variant_id, ref, alt, variant_type, quality, filter, info, sample_count"
        var sql = "SELECT \(selectColumns) FROM variants"
        for join in tokenJoins { sql += " \(join)" }
        if useHighImpactJoin { sql += " \(highImpactJoinSQL())" }
        var conditions: [String] = []
        var bindings: [(Int32, VariantSmartBinding)] = []
        var parameterIndex: Int32 = 1
        if let chromosome {
            conditions.append("variants.chromosome = ?")
            bindings.append((parameterIndex, .text(chromosome)))
            parameterIndex += 1
        }
        if !nameFilter.isEmpty {
            conditions.append("variants.variant_id LIKE ? ESCAPE '\\'")
            bindings.append((parameterIndex, .text(SQLiteLikePattern.contains(nameFilter))))
            parameterIndex += 1
        }
        if !types.isEmpty && !supersededFilters.typesSuperseded {
            conditions.append("variants.variant_type IN (\(types.map { _ in "?" }.joined(separator: ",")))")
            for type in types.sorted() {
                bindings.append((parameterIndex, .text(type)))
                parameterIndex += 1
            }
        }
        if !sampleNames.isEmpty {
            let names = sampleNames.sorted()
            conditions.append("EXISTS (SELECT 1 FROM genotypes g WHERE g.variant_id = variants.id AND g.sample_name IN (\(names.map { _ in "?" }.joined(separator: ","))))")
            for name in names {
                bindings.append((parameterIndex, .text(name)))
                parameterIndex += 1
            }
        }
        for filter in effectiveInfoFilters {
            let (condition, values) = filter.sqlCondition(paramIndex: &parameterIndex)
            conditions.append(condition)
            bindings.append(contentsOf: values.map { ($0.0, .text($0.1)) })
        }
        if let smartFilter {
            let compiled = try smartFilter.compileSQLConditions()
            conditions.append(contentsOf: compiled.conditions)
            for binding in compiled.bindings {
                bindings.append((parameterIndex, binding))
                parameterIndex += 1
            }
        }
        if !conditions.isEmpty { sql += " WHERE " + conditions.joined(separator: " AND ") }
        sql += " ORDER BY variants.chromosome, variants.position LIMIT \(max(0, limit))"
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw VariantDatabaseError.queryFailed(String(cString: sqlite3_errmsg(db)))
        }
        for (index, binding) in bindings { variantDBBindSmartBinding(statement, index, binding) }
        return try readVariantRowsThrowing(stmt: statement)
    }

    /// Tracks which WHERE clauses are superseded by pre-materialized token JOINs.
    struct SupersededFilters {
        var typesSuperseded = false
        /// The filter each ready token table serves, as `SmartFilterTokens` emits it: the keys it may name, in the order
        /// its builders take one, its op and its value. A filter typed or set on a column keeps its WHERE clause unless it
        /// is that filter on the table's own key or on a key the file lacks (X3-3 review B1, re-review B1, final B1).
        var tokenFilters: [(keys: [String], op: InfoFilter.ComparisonOp, value: String)] = []

        mutating func add(_ tokenName: String) {
            switch tokenName {
            case "passOnly", "qualityGE30":
                break
            case "snv", "indel": typesSuperseded = true
            case "depthGE10": tokenFilters.append((["DP"], .gte, "10"))
            case "rareVariant": tokenFilters.append((VariantDatabase.rareTokenKeyOrder, .lt, "0.01"))
            case "highImpact":
                tokenFilters.append((["IMPACT", "impact", "ANN_IMPACT", "CSQ_IMPACT"], .eq, "HIGH"))
            case "clinvarPathogenic": tokenFilters.append((VariantDatabase.clinvarTokenKeyOrder, .like, "athogenic"))
            default: break  // `highImpactBiological` also holds consequence terms, so it serves no impact filter.
            }
        }

        /// Removes the InfoFilters a token JOIN already applies and keeps every other filter.
        func filterInfoFilters(_ filters: [InfoFilter], in database: VariantDatabase) -> [InfoFilter] {
            var storedImpactKeys: Set<String>?
            var declaredKeys: Set<String>?
            return filters.filter { filter in
                guard let served = tokenFilters.first(where: {
                    $0.keys.contains(filter.key) && $0.op == filter.op && $0.value == filter.value
                }) else { return true }
                if served.value == "HIGH" {
                    // `_high_impact` holds the variants of every impact key the file stores, so it serves only a filter
                    // that names each of them.
                    if storedImpactKeys == nil { storedImpactKeys = database.storedImpactKeys() }
                    return !(storedImpactKeys ?? []).isSubset(of: Set(([filter.key] + filter.alsoKeys).map { $0.uppercased() }))
                }
                guard filter.alsoKeys.isEmpty else { return true }
                // `_tok_dp10`, `_tok_rare` and `_tok_clinvar` each hold one key, the first of `served.keys` the file declares.
                // A filter on another declared key keeps its WHERE clause. One on a key the file lacks is the chip's, named from
                // another track's keys, so the table stands in for it and the rows match the chip's count (X3-3 final B1).
                if declaredKeys == nil { declaredKeys = Set(database.infoKeys().map(\.key)) }
                let declared = declaredKeys ?? []
                return declared.contains(filter.key) && served.keys.first(where: { declared.contains($0) }) != filter.key
            }
        }
    }

    /// Returns variant count matching optional filters.
    public func queryCountForTable(
        chromosome: String? = nil,
        nameFilter: String = "",
        types: Set<String> = [],
        infoFilters: [InfoFilter] = [],
        sampleNames: Set<String> = [],
        smartFilter: VariantSmartFilter? = nil,
        activeTokens: Set<String> = []
    ) -> Int {
        guard let db else { return 0 }

        // Collect token JOINs and determine which WHERE clauses they supersede.
        var tokenJoins: [String] = []
        var supersededFilters = SupersededFilters()
        for token in activeTokens {
            if let join = tokenJoinSQL(for: token) {
                tokenJoins.append(join)
                supersededFilters.add(token)
            }
        }

        let useHighImpactJoin = tokenJoins.isEmpty && isHighImpactOnlyFilter(infoFilters)
        let effectiveInfoFilters = useHighImpactJoin ? [] : supersededFilters.filterInfoFilters(infoFilters, in: self)

        var sql = "SELECT COUNT(*) FROM variants"
        for join in tokenJoins { sql += " \(join)" }
        if useHighImpactJoin { sql += " \(highImpactJoinSQL())" }

        var conditions: [String] = []
        var bindings: [(Int32, VariantSmartBinding)] = []
        var paramIndex: Int32 = 1

        if let chromosome {
            conditions.append("variants.chromosome = ?")
            bindings.append((paramIndex, .text(chromosome)))
            paramIndex += 1
        }

        if !nameFilter.isEmpty {
            conditions.append("variants.variant_id LIKE ? ESCAPE '\\'")
            bindings.append((paramIndex, .text(SQLiteLikePattern.contains(nameFilter))))
            paramIndex += 1
        }

        if !types.isEmpty && !supersededFilters.typesSuperseded {
            let placeholders = types.map { _ in "?" }.joined(separator: ",")
            conditions.append("variants.variant_type IN (\(placeholders))")
            for t in types.sorted() {
                bindings.append((paramIndex, .text(t)))
                paramIndex += 1
            }
        }

        if !sampleNames.isEmpty {
            let sortedNames = sampleNames.sorted()
            let placeholders = sortedNames.map { _ in "?" }.joined(separator: ",")
            conditions.append("EXISTS (SELECT 1 FROM genotypes g WHERE g.variant_id = variants.id AND g.sample_name IN (\(placeholders)))")
            for sampleName in sortedNames {
                bindings.append((paramIndex, .text(sampleName)))
                paramIndex += 1
            }
        }

        for filter in effectiveInfoFilters {
            let (filterSQL, filterBindings) = filter.sqlCondition(paramIndex: &paramIndex)
            conditions.append(filterSQL)
            bindings.append(contentsOf: filterBindings.map { ($0.0, .text($0.1)) })
        }

        if let smartFilter {
            guard let compiledSmartFilter = try? smartFilter.compileSQLConditions() else { return 0 }
            conditions.append(contentsOf: compiledSmartFilter.conditions)
            for binding in compiledSmartFilter.bindings {
                bindings.append((paramIndex, binding))
                paramIndex += 1
            }
        }

        if !conditions.isEmpty {
            sql += " WHERE " + conditions.joined(separator: " AND ")
        }

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }

        for (idx, value) in bindings {
            variantDBBindSmartBinding(stmt, idx, value)
        }

        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    /// Region-filtered variant query for table display.
    /// Combines the region constraint of `query()` with the name/type/info filters of `queryForTable()`.
    public func queryForTableInRegion(
        chromosome: String,
        start: Int,
        end: Int,
        nameFilter: String = "",
        types: Set<String> = [],
        infoFilters: [InfoFilter] = [],
        sampleNames: Set<String> = [],
        smartFilter: VariantSmartFilter? = nil,
        activeTokens: Set<String> = [],
        limit: Int = 5000
    ) -> [VariantDatabaseRecord] {
        guard let db else { return [] }

        // Collect token JOINs and determine which WHERE clauses they supersede.
        var tokenJoins: [String] = []
        var supersededFilters = SupersededFilters()
        for token in activeTokens {
            if let join = tokenJoinSQL(for: token) {
                tokenJoins.append(join)
                supersededFilters.add(token)
            }
        }

        let useHighImpactJoin = tokenJoins.isEmpty && isHighImpactOnlyFilter(infoFilters)
        let effectiveInfoFilters = useHighImpactJoin ? [] : supersededFilters.filterInfoFilters(infoFilters, in: self)

        let useQualifiedCols = !tokenJoins.isEmpty || useHighImpactJoin
        let selectCols = useQualifiedCols
            ? "variants.id, variants.chromosome, variants.position, variants.end_pos, variants.variant_id, variants.ref, variants.alt, variants.variant_type, variants.quality, variants.filter, variants.info, variants.sample_count"
            : "id, chromosome, position, end_pos, variant_id, ref, alt, variant_type, quality, filter, info, sample_count"
        var sql = "SELECT \(selectCols) FROM variants"
        for join in tokenJoins { sql += " \(join)" }
        if useHighImpactJoin { sql += " \(highImpactJoinSQL())" }

        let colPrefix = useQualifiedCols ? "variants." : ""
        var conditions: [String] = ["\(colPrefix)chromosome = ?1", "\(colPrefix)position < ?2", "\(colPrefix)end_pos > ?3"]
        var bindings: [(Int32, VariantSmartBinding)] = [(1, .text(chromosome))]
        let intBindings: [(Int32, Int)] = [(2, end), (3, start)]
        var paramIndex: Int32 = 4

        if !nameFilter.isEmpty {
            conditions.append("\(colPrefix)variant_id LIKE ?\(paramIndex) ESCAPE '\\'")
            bindings.append((paramIndex, .text(SQLiteLikePattern.contains(nameFilter))))
            paramIndex += 1
        }

        if !types.isEmpty && !supersededFilters.typesSuperseded {
            let placeholders = types.enumerated().map { "?\(paramIndex + Int32($0.offset))" }.joined(separator: ",")
            conditions.append("\(colPrefix)variant_type IN (\(placeholders))")
            for t in types.sorted() {
                bindings.append((paramIndex, .text(t)))
                paramIndex += 1
            }
        }

        if !sampleNames.isEmpty {
            let sortedNames = sampleNames.sorted()
            let placeholders = sortedNames.enumerated().map { "?\(paramIndex + Int32($0.offset))" }.joined(separator: ",")
            conditions.append("EXISTS (SELECT 1 FROM genotypes g WHERE g.variant_id = variants.id AND g.sample_name IN (\(placeholders)))")
            for sampleName in sortedNames {
                bindings.append((paramIndex, .text(sampleName)))
                paramIndex += 1
            }
        }

        for filter in effectiveInfoFilters {
            let (filterSQL, filterBindings) = filter.sqlCondition(paramIndex: &paramIndex)
            conditions.append(filterSQL)
            bindings.append(contentsOf: filterBindings.map { ($0.0, .text($0.1)) })
        }

        if let smartFilter {
            guard let compiledSmartFilter = try? smartFilter.compileSQLConditions() else { return [] }
            conditions.append(contentsOf: compiledSmartFilter.conditions)
            for binding in compiledSmartFilter.bindings {
                bindings.append((paramIndex, binding))
                paramIndex += 1
            }
        }

        sql += " WHERE " + conditions.joined(separator: " AND ")
        sql += " ORDER BY \(colPrefix)chromosome, \(colPrefix)position LIMIT \(limit)"

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

        for (idx, value) in bindings {
            variantDBBindSmartBinding(stmt, idx, value)
        }
        for (idx, value) in intBindings {
            sqlite3_bind_int64(stmt, idx, Int64(value))
        }

        return readVariantRows(stmt: stmt!)
    }

    /// Region-filtered variant count for table display.
    public func queryCountInRegion(
        chromosome: String,
        start: Int,
        end: Int,
        nameFilter: String = "",
        types: Set<String> = [],
        infoFilters: [InfoFilter] = [],
        sampleNames: Set<String> = [],
        smartFilter: VariantSmartFilter? = nil,
        activeTokens: Set<String> = []
    ) -> Int {
        guard let db else { return 0 }

        var tokenJoins: [String] = []
        var supersededFilters = SupersededFilters()
        for token in activeTokens {
            if let join = tokenJoinSQL(for: token) {
                tokenJoins.append(join)
                supersededFilters.add(token)
            }
        }

        let useHighImpactJoin = tokenJoins.isEmpty && isHighImpactOnlyFilter(infoFilters)
        let effectiveInfoFilters = useHighImpactJoin ? [] : supersededFilters.filterInfoFilters(infoFilters, in: self)

        var sql = "SELECT COUNT(*) FROM variants"
        for join in tokenJoins { sql += " \(join)" }
        if useHighImpactJoin { sql += " \(highImpactJoinSQL())" }

        var conditions: [String] = ["variants.chromosome = ?1", "variants.position < ?2", "variants.end_pos > ?3"]
        var bindings: [(Int32, VariantSmartBinding)] = [(1, .text(chromosome))]
        let intBindings: [(Int32, Int)] = [(2, end), (3, start)]
        var paramIndex: Int32 = 4

        if !nameFilter.isEmpty {
            conditions.append("variants.variant_id LIKE ?\(paramIndex) ESCAPE '\\'")
            bindings.append((paramIndex, .text(SQLiteLikePattern.contains(nameFilter))))
            paramIndex += 1
        }

        if !types.isEmpty && !supersededFilters.typesSuperseded {
            let placeholders = types.enumerated().map { "?\(paramIndex + Int32($0.offset))" }.joined(separator: ",")
            conditions.append("variants.variant_type IN (\(placeholders))")
            for t in types.sorted() {
                bindings.append((paramIndex, .text(t)))
                paramIndex += 1
            }
        }

        if !sampleNames.isEmpty {
            let sortedNames = sampleNames.sorted()
            let placeholders = sortedNames.enumerated().map { "?\(paramIndex + Int32($0.offset))" }.joined(separator: ",")
            conditions.append("EXISTS (SELECT 1 FROM genotypes g WHERE g.variant_id = variants.id AND g.sample_name IN (\(placeholders)))")
            for sampleName in sortedNames {
                bindings.append((paramIndex, .text(sampleName)))
                paramIndex += 1
            }
        }

        for filter in effectiveInfoFilters {
            let (filterSQL, filterBindings) = filter.sqlCondition(paramIndex: &paramIndex)
            conditions.append(filterSQL)
            bindings.append(contentsOf: filterBindings.map { ($0.0, .text($0.1)) })
        }

        if let smartFilter {
            guard let compiledSmartFilter = try? smartFilter.compileSQLConditions() else { return 0 }
            conditions.append(contentsOf: compiledSmartFilter.conditions)
            for binding in compiledSmartFilter.bindings {
                bindings.append((paramIndex, binding))
                paramIndex += 1
            }
        }

        sql += " WHERE " + conditions.joined(separator: " AND ")

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }

        for (idx, value) in bindings {
            variantDBBindSmartBinding(stmt, idx, value)
        }
        for (idx, value) in intBindings {
            sqlite3_bind_int64(stmt, idx, Int64(value))
        }

        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    /// Searches variants by ID (e.g., rsID) with case-insensitive prefix/substring matching.
    public func searchByID(idFilter: String, limit: Int = 1000) -> [VariantDatabaseRecord] {
        guard let db, !idFilter.isEmpty else { return [] }

        let sql = "SELECT id, chromosome, position, end_pos, variant_id, ref, alt, variant_type, quality, filter, info, sample_count FROM variants WHERE variant_id LIKE ? ESCAPE '\\' ORDER BY variant_id COLLATE NOCASE LIMIT ?"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

        variantDBBindText(stmt, 1, SQLiteLikePattern.contains(idFilter))
        sqlite3_bind_int(stmt, 2, Int32(limit))

        return readVariantRows(stmt: stmt!)
    }

}
