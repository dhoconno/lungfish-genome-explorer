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

    /// The SQLite function the raw High Impact table calls on `variants.info`. `registerRawInfoHighImpactFunction` adds
    /// it to a connection.
    static let rawInfoHighImpactFunctionName = "lungfish_raw_info_high_impact"

    /// The High Impact table of a database whose INFO is skipped. It reads the raw INFO text by key, splitting `ANN` and
    /// `CSQ` by the part names the import stored, and keeps a variant by the rule of `biologicalHighImpactTokenSQL`
    /// (VARIANT-CALLED-HIGH-IMPACT-RAW-INFO). An earlier release matched `;IMPACT=HIGH;` and nine terms anywhere in the
    /// text, so it missed `IMPACT=HIGH,LOW` and counted `OLD_CONSEQUENCE=stop_gained`. The connection must first run
    /// `registerRawInfoHighImpactFunction`.
    static func biologicalHighImpactRawInfoSQL() -> String {
        """
        SELECT id AS variant_id FROM variants
        WHERE info IS NOT NULL AND info != '' AND \(rawInfoHighImpactFunctionName)(info) = 1
        """
    }

    /// Whether raw INFO text `info` is high impact by key, over the rows `forEachINFORow` gives it under `names`: HIGH in
    /// the comma list of an impact key compared without case (`instr(',' || value || ',', ',HIGH,')`), or a severe term
    /// in the value of a consequence key, as `biologicalHighImpactTokenSQL` reads `variant_info`.
    static func rawInfoIsHighImpact(_ info: String, names: StructuredINFOFieldNames) -> Bool {
        let impactKeys = Set(impactInfoKeys.map { $0.uppercased() })
        let consequenceKeys = Set(impactConsequenceInfoKeys)
        var high = false
        for field in info.split(separator: ";") where !high {
            forEachINFORow(field: field, names: names) { key, value in
                guard !high else { return }
                if impactKeys.contains(key.uppercased()) {
                    high = value.split(separator: ",", omittingEmptySubsequences: false).contains("HIGH")
                } else if consequenceKeys.contains(key) {
                    let lowered = value.lowercased()
                    high = biologicalHighImpactConsequenceTerms.contains { lowered.contains($0) }
                }
            }
        }
        return high
    }

    /// The part names one connection's raw High Impact function splits `ANN` and `CSQ` by.
    private final class RawInfoHighImpactNames {
        let names: StructuredINFOFieldNames
        init(_ names: StructuredINFOFieldNames) { self.names = names }
    }

    /// Adds `rawInfoHighImpactFunctionName` to `db`, splitting by the part names its import stored. Returns false when
    /// SQLite refuses it, and then the table's build fails and its chip stays unready.
    @discardableResult
    static func registerRawInfoHighImpactFunction(_ db: OpaquePointer) -> Bool {
        let box = Unmanaged.passRetained(RawInfoHighImpactNames(StructuredINFOFieldNames.stored(in: db))).toOpaque()
        let rc = sqlite3_create_function_v2(
            db, rawInfoHighImpactFunctionName, 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC, box,
            { context, count, values in
                guard let context else { return }
                guard count == 1, let values, let user = sqlite3_user_data(context),
                      let text = sqlite3_value_text(values[0]) else {
                    sqlite3_result_int(context, 0)
                    return
                }
                let names = Unmanaged<RawInfoHighImpactNames>.fromOpaque(user).takeUnretainedValue().names
                sqlite3_result_int(context, VariantDatabase.rawInfoIsHighImpact(String(cString: text), names: names) ? 1 : 0)
            },
            nil, nil,
            { user in
                if let user { Unmanaged<RawInfoHighImpactNames>.fromOpaque(user).release() }
            }
        )
        return rc == SQLITE_OK
    }

    /// The `db_metadata` row that marks `_tok_bio_hi` as built by key. Every builder writes it with the table's index. An
    /// ultra-low-memory import of an earlier release built the table from the raw-text pattern, and the INFO
    /// materialization kept it, so a database with a `skip_variant_info` row (`true`, or `false` once materialized) and
    /// no stamp may hold that table.
    static let bioHighImpactRawMatchKey = "bio_high_impact_raw_match"
    static let bioHighImpactRawMatchStamp = "by-key"

    /// Whether `_tok_bio_hi` of `db` may be the raw-text table an earlier ultra-low-memory import built.
    static func bioHighImpactTableMayBeRawPattern(_ db: OpaquePointer) -> Bool {
        readMetadataValue(db, key: "skip_variant_info") != nil
            && readMetadataValue(db, key: bioHighImpactRawMatchKey) != bioHighImpactRawMatchStamp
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
    /// out, since `ANN_Gene` holds the same values. A `GENE` typed in that exact case names a real `GENE` key alone when
    /// `infoKeys` holds one, so a file with `GENE` beside `CSQ_SYMBOL` can name it (TYPED-GENE-UPPER-KEY).
    public static func heldGeneKeys(typed key: String, among infoKeys: [String]) -> [String] {
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.lowercased() == "gene", !(typed == "GENE" && infoKeys.contains("GENE")) else { return [] }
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

    /// `indexSQL` and, for a High Impact table or `_tok_clinvar`, the statement that writes its stamp right after the index.
    static func stampedIndexSQL(_ indexSQL: String, table: String) -> String {
        if table == "_tok_clinvar" {
            return "\(indexSQL); INSERT OR REPLACE INTO db_metadata VALUES ('\(clinvarMatchKey)', '\(clinvarMatchStamp)')"
        }
        if table == "_tok_bio_hi" {
            return "\(indexSQL); \(highImpactMatchStampSQL); "
                + "INSERT OR REPLACE INTO db_metadata VALUES ('\(bioHighImpactRawMatchKey)', '\(bioHighImpactRawMatchStamp)')"
        }
        return highImpactTableNames.contains(table) ? "\(indexSQL); \(highImpactMatchStampSQL)" : indexSQL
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
        cacheLock.withLock { _highImpactCacheReady = false }
        _tokenCacheState["highImpact"] = nil
        _tokenCacheState["highImpactBiological"] = nil
        return dropped
    }

    /// Creates a temp table of variant IDs with IMPACT=HIGH for instant filtering.
    /// Runs once per connection; protected by the progress handler timeout.
    /// Returns true if the cache was created successfully.
    @discardableResult
    public func warmHighImpactCache(timeoutSeconds: TimeInterval = 30) -> Bool {
        let alreadyReady = cacheLock.withLock { _highImpactCacheReady }
        guard let db, !alreadyReady else { return alreadyReady }

        // An earlier release built these tables with `value = 'HIGH'` and wrote no stamp. A writable handle replaces them
        // and a read-only handle never writes, so its filters stay on `variant_info`.
        if !highImpactTablesAreStamped {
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
            return c.isExpired ? 1 : 0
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
        CREATE TABLE IF NOT EXISTS _high_impact AS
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
        sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS _idx_hi ON _high_impact(variant_id)", nil, nil, nil)
        stampHighImpactMatch()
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

    /// The allele-frequency keys in the order the Rare chip and its `_tok_rare` table take one: the first the file
    /// declares. The chip and the table thus hold the same key, and the table stands in only for the chip's own filter
    /// (X3-3 re-review B1). The import's list (`createSmartTokenTables`) is the first six, in this order.
    public static let rareTokenKeyOrder = ["AF", "af", "gnomAD_AF", "ExAC_AF", "1000G_AF", "MAX_AF", "gnomADe_AF", "gnomADg_AF"]
    /// The ClinVar significance keys in the order the ClinVar chip and its `_tok_clinvar` table take one, as for
    /// `rareTokenKeyOrder`. The import, the drawer's `clinvar` alias and the chip's availability read this list too.
    /// `CLNDN`, the disease name, says nothing of significance and is left out, so a file with `CLNDN` alone has no ClinVar
    /// chip, table or count (VARIANT-CLINVAR-CLNDN-MATCH).
    public static let clinvarTokenKeyOrder = ["CLNSIG", "ClinVar_SIG", "clinvar_sig"]
    /// The ClinVar chip's value, `~athogenic` on a ClinVar key.
    public static let clinvarPathogenicValue = "athogenic"

    /// The two Conflicting terms ClinVar writes, the older `Conflicting_interpretations_of_pathogenicity` and the 2023
    /// `Conflicting_classifications_of_pathogenicity`, lower-cased.
    static let clinvarConflictingTerms = [
        "conflicting_interpretations_of_pathogenicity", "conflicting_classifications_of_pathogenicity",
    ]

    /// The ClinVar chip's match on `column`, term by term. A value an annotator joined from co-located records with `&`,
    /// `|` or `,` is kept when any of its terms holds `athogenic` and is not a Conflicting term, so `Pathogenic`,
    /// `Likely_pathogenic` and `Pathogenic/Likely_pathogenic` are kept with any term joined to them, before or after
    /// (VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT). A value whose only such term is Conflicting is never kept, whose
    /// submitters may disagree only between uncertain and benign (BIO-probes-2 item 3). `pattern`, the chip's bound
    /// value, is matched on the whole value first. The chip's filter and its `_tok_clinvar` table both read it.
    static func clinvarPathogenicSQL(_ column: String, pattern: String = "'%athogenic%'") -> String {
        "(\(column) LIKE \(pattern) ESCAPE '\\' AND \(clinvarTermsWithoutConflictingSQL(column)) LIKE '%athogenic%')"
    }

    /// `column` lower-cased without spaces, each term between its own pair of `&`, with the Conflicting terms taken out.
    static func clinvarTermsWithoutConflictingSQL(_ column: String) -> String {
        let lowered = "REPLACE(LOWER(\(column)), ' ', '')"
        var sql = "('&' || REPLACE(REPLACE(REPLACE(\(lowered), '|', '&'), ',', '&'), '&', '&&') || '&')"
        for term in clinvarConflictingTerms {
            sql = "REPLACE(\(sql), '&\(term)&', '')"
        }
        return sql
    }

    /// The `db_metadata` row that marks `_tok_clinvar` as built with `clinvarPathogenicSQL`. A database an earlier release
    /// imported holds the table built with `LIKE '%athogenic%'`, which keeps `Conflicting_*`, and has no row, or built
    /// with the whole-value `NOT LIKE '%conflicting%'`, which leaves out a joined value, and has the row `no-conflicting`.
    static let clinvarMatchKey = "clinvar_match"
    static let clinvarMatchStamp = "per-term"

    /// Whether `_tok_clinvar` of this database was built with `clinvarPathogenicSQL` from a key of `clinvarTokenKeyOrder`.
    /// An earlier release also built and stamped it from `CLNDN`, the disease name, when the file declared no significance
    /// key (VARIANT-CLINVAR-CLNDN-MATCH). Every builder took the first key of its list that `variant_info_defs` holds, and
    /// `CLNDN` came last, so a stamped table was read from a significance key exactly when the database declares one.
    var clinvarTableIsCurrent: Bool {
        guard let db, Self.readMetadataValue(db, key: Self.clinvarMatchKey) == Self.clinvarMatchStamp else { return false }
        return Self.declaresClinvarSignificanceKey(db)
    }

    /// Whether `variant_info_defs` lists a key of `clinvarTokenKeyOrder` in its exact case, as the builders compare keys.
    static func declaresClinvarSignificanceKey(_ db: OpaquePointer) -> Bool {
        let keys = clinvarTokenKeyOrder.map(sqliteStringLiteral).joined(separator: ",")
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT 1 FROM variant_info_defs WHERE key IN (\(keys)) LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    /// Whether the high-impact temp table is ready for fast queries.
    public var highImpactCacheReady: Bool { cacheLock.withLock { _highImpactCacheReady } }

    /// Returns the current SmartToken cache state (token rawValue → ready status and count).
    public var tokenCacheState: [String: (ready: Bool, count: Int)] { _tokenCacheState }

    /// The token names whose table this database holds but `loadTokenCacheState` does not read, since an earlier release
    /// built the table with a rule this release corrected. Importing the variant file again builds each with the current
    /// rule, so the drawer names this cause and that remedy (lane VARS2). A `_tok_clinvar` an earlier release read from
    /// `CLNDN` is left out, since a file that declares no significance key gets no ClinVar table on a new import.
    public var tokenTablesFromAnEarlierRelease: Set<String> {
        guard let db else { return [] }
        var names: Set<String> = []
        if Self.tableExists(db: db, name: "_tok_clinvar"), !clinvarTableIsCurrent, Self.declaresClinvarSignificanceKey(db) {
            names.insert("clinvarPathogenic")
        }
        let highImpactStamped = highImpactTablesAreStamped
        if Self.tableExists(db: db, name: "_high_impact"), !highImpactStamped {
            names.insert("highImpact")
        }
        if Self.tableExists(db: db, name: "_tok_bio_hi"),
           (!highImpactStamped && !variantInfoSkipped) || Self.bioHighImpactTableMayBeRawPattern(db) {
            names.insert("highImpactBiological")
        }
        return names
    }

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
                    sql: "SELECT DISTINCT variant_id FROM variant_info WHERE key = '\(clinvarKey)' AND \(Self.clinvarPathogenicSQL("value"))",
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
    /// - Returns: Token cache state dictionary
    @discardableResult
    public func warmSmartTokenCaches(
        availableInfoKeys: Set<String>,
        timeoutPerToken: TimeInterval = 30
    ) -> [String: (ready: Bool, count: Int)] {
        guard let db else { return _tokenCacheState }

        let defs = tokenDefinitions(availableInfoKeys: availableInfoKeys)
        // Tables an earlier release built carry no stamp and hold the strict match. A writable handle replaces both
        // before any is built. A read-only handle or a failed replacement leaves _tok_bio_hi unbuilt and unready.
        let highImpactTablesAreCurrent = highImpactTablesAreStamped || (!isReadOnly && dropHighImpactTables())
        // An earlier release built _tok_clinvar from CLNDN, the disease name, for a file with no significance key. No def
        // builds it now, so a writable handle drops it. An open never reads it (`clinvarTableIsCurrent`).
        if !isReadOnly, !defs.contains(where: { $0.tableName == "_tok_clinvar" }), !clinvarTableIsCurrent,
           Self.tableExists(db: db, name: "_tok_clinvar") {
            sqlite3_exec(db, "DROP TABLE IF EXISTS _tok_clinvar", nil, nil, nil)
            _tokenCacheState["clinvarPathogenic"] = nil
        }

        for def in defs {
            // Skip if already cached (e.g. loaded from persistent table)
            if _tokenCacheState[def.name]?.ready == true { continue }
            if def.tableName == "_tok_bio_hi", !highImpactTablesAreCurrent { continue }
            // An earlier ultra-low-memory import built _tok_bio_hi from the raw-text pattern. A writable handle drops it
            // so the build below counts by key. A read-only handle leaves the chip unready.
            if def.tableName == "_tok_bio_hi", Self.bioHighImpactTableMayBeRawPattern(db),
               isReadOnly || sqlite3_exec(db, "DROP TABLE IF EXISTS _tok_bio_hi", nil, nil, nil) != SQLITE_OK { continue }
            if def.tableName == "_tok_bio_hi", variantInfoSkipped, !Self.registerRawInfoHighImpactFunction(db) { continue }
            // An earlier release built _tok_clinvar with `LIKE '%athogenic%'` and wrote no stamp. A writable handle drops it
            // so the build below takes the current match. A read-only handle leaves the chip on `variant_info`.
            if def.tableName == "_tok_clinvar", !clinvarTableIsCurrent,
               isReadOnly || sqlite3_exec(db, "DROP TABLE IF EXISTS _tok_clinvar", nil, nil, nil) != SQLITE_OK { continue }

            // Install per-token timeout
            let ctx = QueryProgressContext(timeoutSeconds: timeoutPerToken)
            let savedCtx = progressContext
            progressContext = ctx
            let rawPtr = Unmanaged.passUnretained(ctx).toOpaque()
            sqlite3_progress_handler(db, 1000, { rawPtr in
                guard let rawPtr else { return 0 }
                let c = Unmanaged<QueryProgressContext>.fromOpaque(rawPtr).takeUnretainedValue()
                return c.isExpired ? 1 : 0
            }, rawPtr)

            // Persistent table (not TEMP) — survives database close/reopen.
            let createSQL = "CREATE TABLE IF NOT EXISTS \(def.tableName) AS \(def.sql)"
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
                _tokenCacheState[def.name] = (ready: false, count: 0)
                continue
            }

            // Create index on the persistent table
            let indexSQL = "CREATE INDEX IF NOT EXISTS _idx_\(def.tableName) ON \(def.tableName)(\(def.idColumn))"
            sqlite3_exec(db, Self.stampedIndexSQL(indexSQL, table: def.tableName), nil, nil, nil)

            // Count rows
            var count = 0
            var countStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(def.tableName)", -1, &countStmt, nil) == SQLITE_OK,
               sqlite3_step(countStmt!) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(countStmt!, 0))
            }
            sqlite3_finalize(countStmt)

            _tokenCacheState[def.name] = (ready: true, count: count)
            variantDBLogger.info("warmSmartTokenCaches: \(def.name) cached \(count) variants in \(def.tableName)")
        }

        // Also create persistent high-impact table if not already done
        if !cacheLock.withLock({ _highImpactCacheReady }) && !variantInfoSkipped {
            let hasImpactKey = Self.holdsImpactKey(in: availableInfoKeys)
            if hasImpactKey {
                warmHighImpactCache(timeoutSeconds: timeoutPerToken)
                if cacheLock.withLock({ _highImpactCacheReady }) {
                    var countStmt: OpaquePointer?
                    var hiCount = 0
                    if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM _high_impact", -1, &countStmt, nil) == SQLITE_OK,
                       sqlite3_step(countStmt!) == SQLITE_ROW {
                        hiCount = Int(sqlite3_column_int64(countStmt!, 0))
                    }
                    sqlite3_finalize(countStmt)
                    _tokenCacheState["highImpact"] = (ready: true, count: hiCount)
                }
            }
        }

        return _tokenCacheState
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
        // the raw INFO text, which never used the strict match, so it needs no such stamp. It needs the by-key stamp
        // instead, since an earlier release built it from a pattern over the text (VARIANT-CALLED-HIGH-IMPACT-RAW-INFO).
        let highImpactStamped = highImpactTablesAreStamped
        let clinvarCurrent = clinvarTableIsCurrent
        let bioHighImpactMayBeRawPattern = Self.bioHighImpactTableMayBeRawPattern(db)
        for (name, tableName) in knownTables {
            if Self.highImpactTableNames.contains(tableName), !highImpactStamped,
               !(tableName == "_tok_bio_hi" && variantInfoSkipped) { continue }
            if tableName == "_tok_bio_hi", bioHighImpactMayBeRawPattern { continue }
            // A _tok_clinvar without the stamp keeps `Conflicting_*`, and a stamped one in a database that declares no
            // significance key was read from CLNDN. Neither is read, so the chip's filter reads `variant_info` until a
            // warm replaces or drops the table.
            if tableName == "_tok_clinvar", !clinvarCurrent { continue }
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

            _tokenCacheState[name] = (ready: true, count: count)
            if name == "highImpact" {
                cacheLock.withLock { _highImpactCacheReady = true }
            }
        }

        if !_tokenCacheState.isEmpty {
            let loadedCount = _tokenCacheState.count
            variantDBLogger.info("loadTokenCacheState: loaded \(loadedCount) pre-built token tables")
        }
    }

    /// Returns the temp table JOIN fragment for a SmartToken, or nil if not cached.
    ///
    /// The JOIN links `variants.id` to the temp table's id/variant_id column.
    /// Used by query methods to replace WHERE/EXISTS clauses with fast JOINs.
    func tokenJoinSQL(for tokenName: String) -> String? {
        guard _tokenCacheState[tokenName]?.ready == true else { return nil }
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

extension VariantDatabase.InfoFilter {
    /// The `~` comparison on `vi.value`. The ClinVar chip's filter, `~athogenic` on ClinVar keys as the chip, the Clinical
    /// profile and the "Rare Pathogenic" preset write it, takes the chip's match, so it leaves out `Conflicting_*` as
    /// `_tok_clinvar` does. Any other `~` filter compares the text as typed.
    var likeCondition: String {
        let clinvarKeys = Set(VariantDatabase.clinvarTokenKeyOrder.map { $0.uppercased() })
        let isClinvarChip = value.caseInsensitiveCompare(VariantDatabase.clinvarPathogenicValue) == .orderedSame
            && ([key] + alsoKeys).allSatisfy { clinvarKeys.contains($0.uppercased()) }
        return isClinvarChip ? VariantDatabase.clinvarPathogenicSQL("vi.value", pattern: "?") : "vi.value LIKE ? ESCAPE '\\'"
    }
}
