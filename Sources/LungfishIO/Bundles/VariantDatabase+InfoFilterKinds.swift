// VariantDatabase+InfoFilterKinds.swift - An INFO filter on keys of both kinds compares each key by its own rule
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension VariantDatabase.InfoFilter {

    /// The condition of `=` or `!=` when the keys read are of both kinds, and nil when they are of one kind.
    ///
    /// A key that holds a comma-joined list (an `ANN_` or `CSQ_` part, an impact key or a plain `GENE` or `SYMBOL`) is
    /// compared by the members of its list, and any other key, such as `GENEINFO`, by its whole value. One plain key
    /// among the keys must not turn the member match off for the list keys, so each kind gets its own comparison and a
    /// variant counts when either holds. A value that holds a comma is a whole joined list and keeps the whole-value
    /// comparison, which `sqlCondition` builds for it.
    func mixedKindsCondition(
        _ allKeys: [String], paramIndex: inout Int32
    ) -> (sql: String, bindings: [(Int32, String)])? {
        guard op == .eq || op == .neq, !value.contains(",") else { return nil }
        let listKeys = allKeys.filter(Self.holdsValueList)
        guard !listKeys.isEmpty, listKeys.count < allKeys.count else { return nil }
        let plainKeys = allKeys.filter { !Self.holdsValueList($0) }
        var bindings: [(Int32, String)] = []
        func keyMatch(_ names: [String]) -> String {
            for name in names {
                bindings.append((paramIndex, name))
                paramIndex += 1
            }
            return "vi.key COLLATE NOCASE IN (\(names.map { _ in "?" }.joined(separator: ", ")))"
        }
        func bindValue() {
            bindings.append((paramIndex, value))
            paramIndex += 1
        }
        // The bindings follow the order of the placeholders in the statement, the list keys, their value, the plain
        // keys and theirs.
        let lists = keyMatch(listKeys)
        bindValue()
        let plains = keyMatch(plainKeys)
        bindValue()
        let member = "instr(',' || vi.value || ',', ',' || ? || ',')"
        let listCmp = op == .eq ? "\(member) > 0" : "\(member) = 0"
        let plainCmp = op == .eq ? wholeValueEquals(paramIndex: &paramIndex, bindings: &bindings) : "vi.value != ?"
        let sql = "EXISTS (SELECT 1 FROM variant_info vi WHERE vi.variant_id = variants.id AND "
            + "((\(lists) AND \(listCmp)) OR (\(plains) AND \(plainCmp))))"
        return (sql: sql, bindings: bindings)
    }

    /// The condition of `!=` over an alias, and nil for a key typed in full. Over an alias `!=` is the complement of `=`
    /// on the same keys, among the variants that hold one of them. A variant is kept when it holds one of the keys and
    /// no key's value, list member or GENEINFO entry is the value. A variant that holds none of the keys, such as one
    /// with no gene field, is listed by neither `=` nor `!=`, where bcftools `-e` would keep it.
    func aliasComplementCondition(
        _ allKeys: [String], paramIndex: inout Int32
    ) -> (sql: String, bindings: [(Int32, String)])? {
        guard op == .neq, !alsoKeys.isEmpty || isGeneAlias else { return nil }
        var bindings: [(Int32, String)] = []
        for name in allKeys {
            bindings.append((paramIndex, name))
            paramIndex += 1
        }
        let held = "EXISTS (SELECT 1 FROM variant_info vi WHERE vi.variant_id = variants.id AND "
            + "vi.key COLLATE NOCASE IN (\(allKeys.map { _ in "?" }.joined(separator: ", "))))"
        let equal = Self(key: key, op: .eq, value: value, alsoKeys: alsoKeys, isGeneAlias: isGeneAlias)
            .sqlCondition(paramIndex: &paramIndex)
        return (sql: "(\(held) AND NOT \(equal.sql))", bindings: bindings + equal.bindings)
    }

    /// The condition of `=` on a key compared by its whole value, whose value the caller has bound once. Over the gene
    /// alias a GENEINFO value is a `|`-joined list of `SYMBOL:GeneID` entries, as ClinVar writes it, so it also matches
    /// when one entry, or the symbol of one, is the value. That needs the value bound once more, which this does. A
    /// value that holds `|` would span two entries, so it is compared by the whole value alone. The entry keeps its
    /// case, as a list member and a whole value do across the gene alias, since symbols that differ only by case are
    /// different genes.
    func wholeValueEquals(paramIndex: inout Int32, bindings: inout [(Int32, String)]) -> String {
        guard isGeneAlias, !value.contains("|") else { return "vi.value = ?" }
        bindings.append((paramIndex, value))
        paramIndex += 1
        // `BRCA1:672|NBR2:10230` reads `|BRCA1:672:|NBR2:10230:`, so `|BRCA1:` and `|BRCA1:672:` are found and `|672:`
        // is not. An entry with no gene ID, such as `BRCA1`, reads `|BRCA1:` and is found too.
        let entries = "'|' || replace(vi.value, '|', ':|') || ':'"
        return "(vi.value = ? OR (vi.key COLLATE NOCASE = 'GENEINFO' AND instr(\(entries), '|' || ? || ':') > 0))"
    }
}
