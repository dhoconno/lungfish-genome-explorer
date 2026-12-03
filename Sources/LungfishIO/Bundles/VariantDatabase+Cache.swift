// VariantDatabase+Cache.swift - High-impact + SmartToken caches
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import SQLite3
import LungfishCore
import os.log

extension VariantDatabase {

    // MARK: - High-Impact Variant Cache

    /// Known INFO keys for the IMPACT field.
    static let impactInfoKeys = ["IMPACT", "impact", "ANN_IMPACT", "CSQ_IMPACT"]

    /// INFO keys that commonly encode VEP/SnpEff consequence terms.
    static let impactConsequenceInfoKeys = [
        "CSQ_Consequence", "ANN_Consequence", "Consequence", "consequence",
    ]

    /// Consequence terms treated as biologically high impact.
    static let biologicalHighImpactConsequenceTerms = [
        "transcript_ablation",
        "splice_acceptor_variant",
        "splice_donor_variant",
        "stop_gained",
        "stop_lost",
        "start_lost",
        "frameshift_variant",
        "exon_loss_variant",
        "rare_amino_acid_variant",
    ]

    static func sqliteStringLiteral(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "''"))'"
    }

    static func biologicalHighImpactTokenSQL(
        impactKeys: [String],
        consequenceKeys: [String]
    ) -> String {
        let impactKeyList = impactKeys.map { "'\($0)'" }.joined(separator: ",")
        let consequenceKeyList = consequenceKeys.map { "'\($0)'" }.joined(separator: ",")
        let consequenceMatch = biologicalHighImpactConsequenceTerms
            .map { "INSTR(LOWER(value), '\($0)') > 0" }
            .joined(separator: " OR ")
        return """
        SELECT DISTINCT variant_id FROM (
            SELECT variant_id FROM variant_info
            WHERE key COLLATE NOCASE IN (\(impactKeyList)) AND instr(',' || value || ',', ',HIGH,') > 0
            UNION
            SELECT variant_id FROM variant_info
            WHERE key COLLATE NOCASE IN (\(consequenceKeyList))
              AND (\(consequenceMatch))
        )
        """
    }

    static func biologicalHighImpactRawInfoSQL() -> String {
        let normalizedInfo = "';' || UPPER(info) || ';'"
        let highImpactMatches = Set(impactInfoKeys.map { $0.uppercased() })
            .sorted()
            .map { key in
                "INSTR(\(normalizedInfo), \(sqliteStringLiteral(";\(key)=HIGH;"))) > 0"
            }
            .joined(separator: " OR ")
        let severeConsequenceMatches = biologicalHighImpactConsequenceTerms
            .map { "INSTR(LOWER(info), \(sqliteStringLiteral($0))) > 0" }
            .joined(separator: " OR ")
        return """
        SELECT id AS variant_id FROM variants
        WHERE info IS NOT NULL AND info != ''
          AND (
            \(highImpactMatches)
            OR
            \(severeConsequenceMatches)
          )
        """
    }

    /// The impact keys of `infoKeys` that a typed `key` names, compared without case and in one fixed order, as the High
    /// Impact token orders them. The typed key `impact` stands for the impact of a variant whichever tool wrote it, so
    /// it names all of them. A key typed in full, such as `ANN_IMPACT`, reads that key alone and names none.
    public static func heldImpactKeys(typed key: String, among infoKeys: [String]) -> [String] {
        guard key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "impact" else { return [] }
        let names = Set(impactInfoKeys.map { $0.uppercased() })
        return infoKeys.filter { names.contains($0.uppercased()) }.sorted()
    }

    /// Whether `infoKeys` holds an impact key, compared without case as every filter compares keys. A file whose only
    /// impact key is `Impact` gets the High Impact tables.
    static func holdsImpactKey(in infoKeys: Set<String>) -> Bool {
        !heldImpactKeys(typed: "impact", among: Array(infoKeys)).isEmpty
    }

    /// The gene keys of `infoKeys` that a typed `key` names, compared without case and in one fixed order. The typed key
    /// `gene` stands for the gene of a variant whichever tool wrote it, so it names all of them, as the genes list reads
    /// them. A key typed in full, such as `CSQ_SYMBOL`, reads that key alone and names none. `ANN_Gene_Name` is left
    /// out, since `ANN_Gene` holds the same values.
    public static func heldGeneKeys(typed key: String, among infoKeys: [String]) -> [String] {
        guard key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "gene" else { return [] }
        let names: Set<String> = ["GENE", "GENEINFO", "SYMBOL", "ANN_GENE", "CSQ_SYMBOL"]
        return infoKeys.filter { names.contains($0.uppercased()) }.sorted()
    }

    /// The `db_metadata` row that marks `_high_impact` and `_tok_bio_hi` as built with the list-member match over keys
    /// compared without case, as the filters compare them. A database imported before holds both tables built with
    /// `value = 'HIGH'` and has no row, or built over exact-case keys and has the row `member`.
    static let highImpactMatchKey = "high_impact_match"
    static let highImpactMatchStamp = "member-nocase"
    static let highImpactTableNames: Set<String> = ["_high_impact", "_tok_bio_hi"]
    static let highImpactMatchStampSQL =
        "INSERT OR REPLACE INTO db_metadata VALUES ('\(highImpactMatchKey)', '\(highImpactMatchStamp)')"

    /// `indexSQL` and, for a High Impact table, the statement that writes the stamp right after the index.
    static func stampedIndexSQL(_ indexSQL: String, table: String) -> String {
        highImpactTableNames.contains(table) ? "\(indexSQL); \(highImpactMatchStampSQL)" : indexSQL
    }

    /// Whether the High Impact tables of this database were built with the list-member match.
    var highImpactTablesAreStamped: Bool {
        guard let db else { return false }
        return Self.readMetadataValue(db, key: Self.highImpactMatchKey) == Self.highImpactMatchStamp
    }

    /// Writes the stamp after a High Impact table was built on a writable handle.
    func stampHighImpactMatch() {
        guard let db, !isReadOnly else { return }
        Self.insertMetadataRow(db, key: Self.highImpactMatchKey, value: Self.highImpactMatchStamp, replace: true)
    }

    /// Drops both High Impact tables and marks them unready. Returns false when a drop fails, so that no builder stamps
    /// a table an earlier release built.
    @discardableResult
    func dropHighImpactTables() -> Bool {
        guard let db else { return false }
        let dropped = Self.highImpactTableNames.sorted().allSatisfy {
            sqlite3_exec(db, "DROP TABLE IF EXISTS \($0)", nil, nil, nil) == SQLITE_OK
        }
        cacheLock.withLock {
            _highImpactCacheReady = false
            _tokenCacheState["highImpact"] = nil
            _tokenCacheState["highImpactBiological"] = nil
        }
        return dropped
    }

    /// Creates a temp table of variant IDs with IMPACT=HIGH for instant filtering.
    /// Runs once per connection; protected by the progress handler timeout.
    /// Returns true if the cache was created successfully.
    ///
    /// With `persistent: false` (the viewer's open, X3-3 review B2) the table is a TEMP table of this connection. It writes
    /// nothing into the file, builds on a read-only handle too, and shadows a stale table of the same name.
    @discardableResult
    public func warmHighImpactCache(timeoutSeconds: TimeInterval = 30, persistent: Bool = true) -> Bool {
        let alreadyReady = cacheLock.withLock { _highImpactCacheReady }
        guard let db, !alreadyReady else { return alreadyReady }

        // An earlier release built these tables with `value = 'HIGH'` and wrote no stamp. A writable handle replaces them
        // and a read-only handle never writes, so its filters stay on `variant_info`.
        if persistent, !highImpactTablesAreStamped {
            guard !isReadOnly, dropHighImpactTables() else { return false }
        }

        // Install a timeout so the initial scan doesn't block forever.
        let ctx = QueryProgressContext(timeoutSeconds: timeoutSeconds)
        let savedCtx = progressContext
        progressContext = ctx
        let rawPtr = Unmanaged.passUnretained(ctx).toOpaque()
        sqlite3_progress_handler(db, 1000, { rawPtr in
            guard let rawPtr else { return 0 }
            let c = Unmanaged<QueryProgressContext>.fromOpaque(rawPtr).takeUnretainedValue()
            return c.isExpired || Task.isCancelled ? 1 : 0
        }, rawPtr)

        defer {
            // Restore previous progress handler state.
            if let savedCtx {
                progressContext = savedCtx
                let rawPtr = Unmanaged.passUnretained(savedCtx).toOpaque()
                sqlite3_progress_handler(db, 1000, { rawPtr in
                    guard let rawPtr else { return 0 }
                    let c = Unmanaged<QueryProgressContext>.fromOpaque(rawPtr).takeUnretainedValue()
                    if c.isExpired { return 1 }
                    if c.cancelCheck?() == true { return 1 }
                    return 0
                }, rawPtr)
            } else {
                sqlite3_progress_handler(db, 0, nil, nil)
                progressContext = nil
            }
        }

        let keyList = Self.impactInfoKeys.map { "'\($0)'" }.joined(separator: ",")
        let sql = """
        CREATE \(persistent ? "" : "TEMP ")TABLE IF NOT EXISTS _high_impact AS
        SELECT DISTINCT variant_id FROM variant_info
        WHERE key COLLATE NOCASE IN (\(keyList))
        AND instr(',' || value || ',', ',HIGH,') > 0
        """
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if let err {
            let msg = String(cString: err)
            sqlite3_free(err)
            if rc == SQLITE_INTERRUPT {
                variantDBLogger.info("warmHighImpactCache: timed out after \(timeoutSeconds)s")
            } else {
                variantDBLogger.warning("warmHighImpactCache: failed: \(msg)")
            }
            return false
        }
        // Create index on the temp table for fast JOINs.
        let indexSQL = persistent
            ? "CREATE INDEX IF NOT EXISTS _idx_hi ON _high_impact(variant_id)"
            : "CREATE INDEX IF NOT EXISTS temp._idx_tmp__high_impact ON _high_impact(variant_id)"
        sqlite3_exec(db, indexSQL, nil, nil, nil)
        if persistent { stampHighImpactMatch() }
        cacheLock.withLock { _highImpactCacheReady = true }

        var countStmt: OpaquePointer?
        defer { sqlite3_finalize(countStmt) }
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM _high_impact", -1, &countStmt, nil) == SQLITE_OK,
           sqlite3_step(countStmt) == SQLITE_ROW {
            let count = sqlite3_column_int64(countStmt, 0)
            variantDBLogger.info("warmHighImpactCache: cached \(count) high-impact variants")
        }
        return true
    }

    /// Whether the high-impact temp table is ready for fast queries.
    /// The allele-frequency keys in the order the Rare chip and its `_tok_rare` table take one: the first the file
    /// declares. The chip and the table thus hold the same key, and the table stands in only for the chip's own filter
    /// (X3-3 re-review B1). The import's list (`createSmartTokenTables`) is the first six, in this order.
    public static let rareTokenKeyOrder = ["AF", "af", "gnomAD_AF", "ExAC_AF", "1000G_AF", "MAX_AF", "gnomADe_AF", "gnomADg_AF"]
    /// The ClinVar keys in the order the ClinVar chip and its `_tok_clinvar` table take one, as for `rareTokenKeyOrder`.
    public static let clinvarTokenKeyOrder = ["CLNSIG", "ClinVar_SIG", "clinvar_sig", "CLNDN"]

    public var highImpactCacheReady: Bool { cacheLock.withLock { _highImpactCacheReady } }

    /// Returns the current SmartToken cache state (token rawValue → ready status and count). The viewer's open warms the
    /// tables on another thread (HIGH-IMPACT-NO-WARM-CALLER), so every read and write of the state holds `cacheLock`.
    public var tokenCacheState: [String: (ready: Bool, count: Int)] { cacheLock.withLock { _tokenCacheState } }

    // MARK: - SmartToken Pre-Materialization

    /// Token names used as keys for the cache state dictionary and temp table naming.
    struct TokenDef {
        let name: String
        let tableName: String
        let sql: String
        let idColumn: String  // "id" for variants-table queries, "variant_id" for EAV queries
        let requiresEAV: Bool
    }

    /// Builds the list of token definitions that can be pre-materialized.
    func tokenDefinitions(availableInfoKeys: Set<String>) -> [TokenDef] {
        var defs: [TokenDef] = []

        // Column-based tokens (always available)
        defs.append(TokenDef(
            name: "passOnly",
            tableName: "_tok_pass",
            sql: "SELECT id FROM variants WHERE filter = 'PASS'",
            idColumn: "id",
            requiresEAV: false
        ))
        defs.append(TokenDef(
            name: "snv",
            tableName: "_tok_snv",
            sql: "SELECT id FROM variants WHERE variant_type IN ('SNV','snv','SNP','snp')",
            idColumn: "id",
            requiresEAV: false
        ))
        defs.append(TokenDef(
            name: "indel",
            tableName: "_tok_indel",
            sql: "SELECT id FROM variants WHERE variant_type IN ('Indel','indel','INS','DEL','Insertion','Deletion')",
            idColumn: "id",
            requiresEAV: false
        ))
        defs.append(TokenDef(
            name: "qualityGE30",
            tableName: "_tok_qual30",
            sql: "SELECT id FROM variants WHERE quality >= 30",
            idColumn: "id",
            requiresEAV: false
        ))

        if variantInfoSkipped {
            defs.append(TokenDef(
                name: "highImpactBiological",
                tableName: "_tok_bio_hi",
                sql: Self.biologicalHighImpactRawInfoSQL(),
                idColumn: "variant_id",
                requiresEAV: false
            ))
        }

        // EAV-based tokens (only for databases with variant_info populated)
        if !variantInfoSkipped {
            if availableInfoKeys.contains("DP") {
                defs.append(TokenDef(
                    name: "depthGE10",
                    tableName: "_tok_dp10",
                    sql: "SELECT DISTINCT variant_id FROM variant_info WHERE key = 'DP' AND CAST(value AS REAL) >= 10",
                    idColumn: "variant_id",
                    requiresEAV: true
                ))
            }

            let afKey = Self.rareTokenKeyOrder.first { availableInfoKeys.contains($0) }
            if let afKey {
                defs.append(TokenDef(
                    name: "rareVariant",
                    tableName: "_tok_rare",
                    sql: "SELECT DISTINCT variant_id FROM variant_info WHERE key = '\(afKey)' AND CAST(value AS REAL) < 0.01",
                    idColumn: "variant_id",
                    requiresEAV: true
                ))
            }

            // High impact is handled separately by warmHighImpactCache()
            // but we track its state here too.
            let availableConsequenceKeys = Self.impactConsequenceInfoKeys
                .filter { availableInfoKeys.contains($0) }
            let hasImpactKey = Self.holdsImpactKey(in: availableInfoKeys)
            if hasImpactKey || !availableConsequenceKeys.isEmpty {
                let tokenSQL = Self.biologicalHighImpactTokenSQL(
                    impactKeys: Self.impactInfoKeys,
                    consequenceKeys: availableConsequenceKeys.isEmpty
                        ? Self.impactConsequenceInfoKeys
                        : availableConsequenceKeys
                )
                defs.append(TokenDef(
                    name: "highImpactBiological",
                    tableName: "_tok_bio_hi",
                    sql: tokenSQL,
                    idColumn: "variant_id",
                    requiresEAV: true
                ))
            }

            let clinvarKey = Self.clinvarTokenKeyOrder.first { availableInfoKeys.contains($0) }
            if let clinvarKey {
                defs.append(TokenDef(
                    name: "clinvarPathogenic",
                    tableName: "_tok_clinvar",
                    sql: "SELECT DISTINCT variant_id FROM variant_info WHERE key = '\(clinvarKey)' AND value LIKE '%athogenic%'",
                    idColumn: "variant_id",
                    requiresEAV: true
                ))
            }
        }

        return defs
    }

    /// Pre-materializes all applicable SmartToken filters as persistent indexed tables.
    ///
    /// Creates permanent `_tok_*` tables during import so that opening the database
    /// later only needs a fast `loadTokenCacheState()` call (row counts, no scans).
    ///
    /// - Parameters:
    ///   - availableInfoKeys: Set of INFO keys present in this database
    ///   - timeoutPerToken: Maximum seconds allowed per table creation
    ///   - persistent: False builds TEMP tables of this connection, as the viewer's open does (X3-3 review B2). They
    ///     write nothing into the file and each shadows a stale table of the same name, so no stale table is dropped.
    /// - Returns: Token cache state dictionary
    @discardableResult
    public func warmSmartTokenCaches(
        availableInfoKeys: Set<String>,
        timeoutPerToken: TimeInterval = 30,
        persistent: Bool = true
    ) -> [String: (ready: Bool, count: Int)] {
        guard let db else { return tokenCacheState }

        let defs = tokenDefinitions(availableInfoKeys: availableInfoKeys)
        // Tables an earlier release built carry no stamp and hold the strict match. A writable handle replaces both
        // before any is built. A read-only handle or a failed replacement leaves _tok_bio_hi unbuilt and unready.
        let highImpactTablesAreCurrent = !persistent || highImpactTablesAreStamped || (!isReadOnly && dropHighImpactTables())

        for def in defs {
            // A cancelled warm (a close or a reopen) builds no further table (X3-3 re-review SF1).
            if Task.isCancelled { return tokenCacheState }
            // Skip if already cached (e.g. loaded from persistent table)
            if tokenCacheState[def.name]?.ready == true { continue }
            if def.tableName == "_tok_bio_hi", !highImpactTablesAreCurrent { continue }

            // Install per-token timeout
            let ctx = QueryProgressContext(timeoutSeconds: timeoutPerToken)
            let savedCtx = progressContext
            progressContext = ctx
            let rawPtr = Unmanaged.passUnretained(ctx).toOpaque()
            sqlite3_progress_handler(db, 1000, { rawPtr in
                guard let rawPtr else { return 0 }
                let c = Unmanaged<QueryProgressContext>.fromOpaque(rawPtr).takeUnretainedValue()
                return c.isExpired || Task.isCancelled ? 1 : 0
            }, rawPtr)

            // Persistent table (not TEMP) — survives database close/reopen.
            let createSQL = "CREATE \(persistent ? "" : "TEMP ")TABLE IF NOT EXISTS \(def.tableName) AS \(def.sql)"
            var err: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(db, createSQL, nil, nil, &err)

            // Restore progress handler
            if let savedCtx {
                progressContext = savedCtx
                let rawPtr = Unmanaged.passUnretained(savedCtx).toOpaque()
                sqlite3_progress_handler(db, 1000, { rawPtr in
                    guard let rawPtr else { return 0 }
                    let c = Unmanaged<QueryProgressContext>.fromOpaque(rawPtr).takeUnretainedValue()
                    if c.isExpired { return 1 }
                    if c.cancelCheck?() == true { return 1 }
                    return 0
                }, rawPtr)
            } else {
                sqlite3_progress_handler(db, 0, nil, nil)
                progressContext = nil
            }

            if let err {
                let msg = String(cString: err)
                sqlite3_free(err)
                if rc == SQLITE_INTERRUPT {
                    variantDBLogger.info("warmSmartTokenCaches: \(def.name) timed out after \(timeoutPerToken)s")
                } else {
                    variantDBLogger.warning("warmSmartTokenCaches: \(def.name) failed: \(msg)")
                }
                cacheLock.withLock { _tokenCacheState[def.name] = (ready: false, count: 0) }
                continue
            }

            // Create index on the persistent table
            let indexSQL = "CREATE INDEX IF NOT EXISTS _idx_\(def.tableName) ON \(def.tableName)(\(def.idColumn))"
            let tempIndexSQL = "CREATE INDEX IF NOT EXISTS temp._idx_tmp_\(def.tableName) ON \(def.tableName)(\(def.idColumn))"
            sqlite3_exec(db, persistent ? Self.stampedIndexSQL(indexSQL, table: def.tableName) : tempIndexSQL, nil, nil, nil)

            // Count rows
            var count = 0
            var countStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(def.tableName)", -1, &countStmt, nil) == SQLITE_OK,
               sqlite3_step(countStmt!) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(countStmt!, 0))
            }
            sqlite3_finalize(countStmt)

            cacheLock.withLock { _tokenCacheState[def.name] = (ready: true, count: count) }
            variantDBLogger.info("warmSmartTokenCaches: \(def.name) cached \(count) variants in \(def.tableName)")
        }

        // Also create persistent high-impact table if not already done
        if !cacheLock.withLock({ _highImpactCacheReady }) && !variantInfoSkipped {
            let hasImpactKey = Self.holdsImpactKey(in: availableInfoKeys)
            if hasImpactKey {
                warmHighImpactCache(timeoutSeconds: timeoutPerToken, persistent: persistent)
                if cacheLock.withLock({ _highImpactCacheReady }) {
                    var countStmt: OpaquePointer?
                    var hiCount = 0
                    if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM _high_impact", -1, &countStmt, nil) == SQLITE_OK,
                       sqlite3_step(countStmt!) == SQLITE_ROW {
                        hiCount = Int(sqlite3_column_int64(countStmt!, 0))
                    }
                    sqlite3_finalize(countStmt)
                    cacheLock.withLock { _tokenCacheState["highImpact"] = (ready: true, count: hiCount) }
                }
            }
        }

        return tokenCacheState
    }

    /// Loads token cache state from pre-existing persistent `_tok_*` tables.
    ///
    /// This is fast (no full table scans — just checks table existence and reads row counts).
    /// Called during database open so SmartToken chips are available instantly.
    public func loadTokenCacheState() {
        guard let db else { return }

        // All known persistent token tables and their token names.
        let knownTables: [(name: String, tableName: String)] = [
            ("passOnly", "_tok_pass"),
            ("snv", "_tok_snv"),
            ("indel", "_tok_indel"),
            ("qualityGE30", "_tok_qual30"),
            ("depthGE10", "_tok_dp10"),
            ("rareVariant", "_tok_rare"),
            ("clinvarPathogenic", "_tok_clinvar"),
            ("highImpactBiological", "_tok_bio_hi"),
            ("highImpact", "_high_impact"),
        ]

        // Tables built before the stamp hold the strict `value = 'HIGH'` rows, so a database without the stamp keeps both
        // unready and its filters read `variant_info`. A _tok_bio_hi of a database whose INFO is skipped is built from
        // the raw INFO text, which never used the strict match, so it needs no stamp.
        let highImpactStamped = highImpactTablesAreStamped
        for (name, tableName) in knownTables {
            if Self.highImpactTableNames.contains(tableName), !highImpactStamped,
               !(tableName == "_tok_bio_hi" && variantInfoSkipped) { continue }
            // Check if the table exists.
            var checkStmt: OpaquePointer?
            let checkSQL = "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?"
            guard sqlite3_prepare_v2(db, checkSQL, -1, &checkStmt, nil) == SQLITE_OK else { continue }
            sqlite3_bind_text(checkStmt, 1, tableName, -1, sqliteTransientDestructor)
            let exists: Bool
            if sqlite3_step(checkStmt!) == SQLITE_ROW {
                exists = sqlite3_column_int64(checkStmt!, 0) > 0
            } else {
                exists = false
            }
            sqlite3_finalize(checkStmt)
            guard exists else { continue }

            // Read row count (instant — SQLite caches this).
            var countStmt: OpaquePointer?
            var count = 0
            if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(tableName)", -1, &countStmt, nil) == SQLITE_OK,
               sqlite3_step(countStmt!) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(countStmt!, 0))
            }
            sqlite3_finalize(countStmt)

            cacheLock.withLock {
                _tokenCacheState[name] = (ready: true, count: count)
                if name == "highImpact" { _highImpactCacheReady = true }
            }
        }

        let loadedCount = tokenCacheState.count
        if loadedCount > 0 {
            variantDBLogger.info("loadTokenCacheState: loaded \(loadedCount) pre-built token tables")
        }
    }

    /// Returns the temp table JOIN fragment for a SmartToken, or nil if not cached.
    ///
    /// The JOIN links `variants.id` to the temp table's id/variant_id column.
    /// Used by query methods to replace WHERE/EXISTS clauses with fast JOINs.
    func tokenJoinSQL(for tokenName: String) -> String? {
        guard tokenCacheState[tokenName]?.ready == true else { return nil }
        // Map token names to their table definitions
        let tableName: String
        let idColumn: String
        switch tokenName {
        case "passOnly": tableName = "_tok_pass"; idColumn = "id"
        case "snv": tableName = "_tok_snv"; idColumn = "id"
        case "indel": tableName = "_tok_indel"; idColumn = "id"
        case "qualityGE30": tableName = "_tok_qual30"; idColumn = "id"
        case "depthGE10": tableName = "_tok_dp10"; idColumn = "variant_id"
        case "rareVariant": tableName = "_tok_rare"; idColumn = "variant_id"
        case "clinvarPathogenic": tableName = "_tok_clinvar"; idColumn = "variant_id"
        case "highImpactBiological": tableName = "_tok_bio_hi"; idColumn = "variant_id"
        case "highImpact": tableName = "_high_impact"; idColumn = "variant_id"
        default: return nil
        }
        let targetColumn = "\(tableName).\(idColumn)"
        return "INNER JOIN \(tableName) ON variants.id = \(targetColumn)"
    }

    /// Detects whether a set of InfoFilters is a sole IMPACT=HIGH filter that the `_high_impact` table can serve.
    ///
    /// The table holds the variants of every impact key the file stores, so it serves a filter only when the filter's
    /// keys (key and `alsoKeys`, compared without case) are impact keys and cover every key stored. A lone
    /// `ANN_IMPACT` filter on a file that also stores `CSQ_IMPACT` reads `variant_info`, as it does cold.
    func isHighImpactOnlyFilter(_ infoFilters: [InfoFilter]) -> Bool {
        guard cacheLock.withLock({ _highImpactCacheReady }) else { return false }
        guard infoFilters.count == 1 else { return false }
        let f = infoFilters[0]
        guard f.op == .eq, f.value == "HIGH" else { return false }
        let impactKeys = Set(Self.impactInfoKeys.map { $0.uppercased() })
        let filterKeys = Set(([f.key] + f.alsoKeys).map { $0.uppercased() })
        return filterKeys.isSubset(of: impactKeys) && storedImpactKeys().isSubset(of: filterKeys)
    }

    /// The upper-cased impact keys that have rows in `variant_info`, and those that `variant_info_defs` lists in any case,
    /// which `_high_impact` is built from. Each probe costs one seek on `idx_variant_info_key`.
    func storedImpactKeys() -> Set<String> {
        guard let db else { return [] }
        var stored = Set<String>()
        for key in Self.impactInfoKeys {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, "SELECT 1 FROM variant_info WHERE key = ? LIMIT 1", -1, &stmt, nil) == SQLITE_OK
            else { continue }
            sqlite3_bind_text(stmt, 1, key, -1, sqliteTransientDestructor)
            if sqlite3_step(stmt) == SQLITE_ROW { stored.insert(key.uppercased()) }
        }
        // A spelling the probes above cannot find, such as `Impact`, is listed in `variant_info_defs`, the keys the
        // filters resolve against. `_high_impact` holds its variants too, so a filter must name it before the table
        // may serve the filter.
        let names = Set(Self.impactInfoKeys.map { $0.uppercased() })
        var defs: OpaquePointer?
        defer { sqlite3_finalize(defs) }
        if sqlite3_prepare_v2(db, "SELECT key FROM variant_info_defs", -1, &defs, nil) == SQLITE_OK {
            while sqlite3_step(defs) == SQLITE_ROW {
                guard let text = sqlite3_column_text(defs, 0) else { continue }
                let key = String(cString: text).uppercased()
                if names.contains(key) { stored.insert(key) }
            }
        }
        return stored
    }

    /// Replaces the EXISTS subquery for IMPACT=HIGH with a JOIN on the temp table.
    /// Returns the SQL fragment and whether it was substituted.
    func highImpactJoinSQL() -> String {
        "INNER JOIN _high_impact _hi ON variants.id = _hi.variant_id"
    }

}
