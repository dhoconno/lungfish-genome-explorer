// AffectedResults+RNASeqExport.swift - The narrower kinds of an RNA-seq export folder (lanes AFF4 and AFF9)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

// MARK: - The RNA-seq export folder (lane AFF4)

extension AffectedResults {
    /// The narrower kinds of an `RNA-seq export` folder, read from the comparison its record names in its resolved options
    /// (`RNASeqExportFolder.swift:95-109`) and from `samples.tsv` and `counts.tsv` in `recordFolder`, the files the scripts
    /// read, so a moved folder or an edited sheet reads as a new run of them would. With no folder only ComBat-seq, which
    /// the record alone tells, is named. The batch texts are the literals the builds up to 15288 wrote.
    static func narrowerKindsOfAnRNASeqExport(_ envelope: ProvenanceEnvelope, recordFolder: URL?) -> Set<AffectedResultKind> {
        func value(_ key: String) -> ParameterValue? { envelope.options.resolvedDefaults[key] ?? envelope.options.explicit[key] }
        func texts(_ key: String) -> [String] {
            switch value(key) {
            case .string(let text)?: return [text]
            case .array(let items)?: return items.compactMap { if case .string(let text) = $0 { return text } else { return nil } }
            default: return []
            }
        }
        let correction = texts("batchCorrection").first
        var kinds: Set<AffectedResultKind> = correction == "combat-seq" ? [.rnaSeqExportComBatSeq] : []
        guard let folder = recordFolder, let sheet = exportTable(folder.appendingPathComponent("samples.tsv")) else { return kinds }
        let design = texts("design")
        let contrasts = texts("contrasts").map { $0.components(separatedBy: ":") }.filter { $0.count == 3 }
        let column = { (name: String) in sheet.columns[name] ?? [] }
        // An animal, not blank, that gives two or more rows to a level a contrast compares (BIO-A row A and row D).
        let animalTwice = contrasts.contains { contrast in
            [contrast[1], contrast[2]].contains { level in
                var seen: Set<String> = []
                return zip(column(contrast[0]), column("animal")).contains { cell, animal in
                    cell == level && !animal.isEmpty && !seen.insert(animal).inserted
                }
            }
        }
        if animalTwice, value("minimumAnimals") != nil { kinds.insert(.rnaSeqPseudobulkExportAnimalTwice) }
        if animalTwice, value("minimumAnimals") == nil, !design.contains("animal") { kinds.insert(.rnaSeqBulkExportAnimalTwice) }
        // Lane AFF9 item 3: where neither of those is, an animal, not blank, that gives two or more rows to a level of a
        // contrast's factor that no contrast compares, whose columns the scripts let into the noise estimate. A bulk record
        // names it only when the design holds no animal, so no export shows two of the three sentences.
        let otherLevelTwice = Set(contrasts.map { $0[0] }).contains { factor in
            let compared = Set(contrasts.filter { $0[0] == factor }.flatMap { [$0[1], $0[2]] })
            var seen: Set<[String]> = []
            return zip(column(factor), column("animal")).contains { cell, animal in
                !compared.contains(cell) && !animal.isEmpty && !seen.insert([cell, animal]).inserted
            }
        }
        if !animalTwice, otherLevelTwice, value("minimumAnimals") != nil || !design.contains("animal") {
            kinds.insert(.rnaSeqExportAnimalTwiceOtherLevel)
        }
        // Lane ANIMAL (RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN): a bulk sheet whose animal column names no animal, read from the
        // first of donor, subject and individual that names one, as 50596be36 reads it. With neither animal nor that column in
        // the design, one animal that gives two or more rows to a level of a contrasted factor, compared or not, shows the row.
        let trimmed = { (name: String) in column(name).map { $0.trimmingCharacters(in: .whitespaces) } }
        if value("minimumAnimals") == nil, !design.contains("animal"), !trimmed("animal").contains(where: { !$0.isEmpty }),
           let other = RNASeqExportDesignCheck.bulkAnimalColumns.dropFirst().first(where: { trimmed($0).contains { !$0.isEmpty } }),
           !design.contains(other) {
            let animals = trimmed(other)
            let repeated = Set(contrasts.map { $0[0] }).contains { factor in
                var seen: Set<[String]> = []
                return zip(column(factor), animals).contains { cell, animal in !animal.isEmpty && !seen.insert([cell, animal]).inserted }
            }
            if repeated { kinds.insert(.rnaSeqBulkExportAnimalInOtherColumn) }
        }
        // edgeR's filter took the last design term as its group, so a tested factor with a smaller group lost genes (BIO-C row 2).
        func smallestGroup(_ term: String) -> Int? { Dictionary(grouping: column(term), by: { $0 }).values.map(\.count).min() }
        if let last = design.last, let floor = smallestGroup(last),
           contrasts.contains(where: { $0[0] != last && (smallestGroup($0[0]) ?? floor) < floor }) {
            kinds.insert(.rnaSeqExportFilterOnLastTerm)
        }
        // BIO-C row 3: a term and level that join into another's name, contrasts whose names fold together, an SV column under
        // sva, or gene ids R reads as other numbers.
        let terms = design + (correction == "sva" ? texts("batch").filter { $0 != "none" } : [])
        var termsOfName: [String: Set<String>] = [:]
        for term in Set(terms) { for level in Set(column(term)) { termsOfName[term + level, default: []].insert(term) } }
        let names = Set(contrasts.map { $0.joined(separator: "_") })
        if termsOfName.values.contains(where: { $0.count > 1 }) || Set(names.map { $0.lowercased() }).count < names.count
            || (correction == "sva" && sheet.header.contains { $0.range(of: "^SV[0-9]+$", options: .regularExpression) != nil })
            || countsIDsReadAsOtherNumbers(folder.appendingPathComponent("counts.tsv")) {
            kinds.insert(.rnaSeqExportNameEdges)
        }
        return kinds
    }

    /// The header of a tab-separated table and each column by name in row order, or nil when it cannot be read.
    static func exportTable(_ url: URL) -> (header: [String], columns: [String: [String]])? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n").map { line in
            (line.hasSuffix("\r") ? line.dropLast() : line).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        }
        guard let header = lines.first else { return nil }
        var columns: [String: [String]] = [:]
        for (index, name) in header.enumerated() where columns[name] == nil {
            columns[name] = lines.dropFirst().map { index < $0.count ? $0[index] : "" }
        }
        return (header, columns)
    }

    /// Whether every gene id in the first column of `counts.tsv` reads as a number in R and one or more is not written as R
    /// prints it, such as 007, which the scripts read as 7 (BIO-C row 3 (d)). It reads a block at a time and stops at the
    /// first id that is no number, which is the first line of a table of gene names.
    static func countsIDsReadAsOtherNumbers(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var pending = Data(), header = true, numbers = 0, changed = false
        func take(_ line: Data) -> Bool {
            if header { header = false; return true }
            var id = String(decoding: line.prefix { $0 != 0x09 }, as: UTF8.self)
            if id.hasSuffix("\r") { id.removeLast() }
            guard id.range(of: #"^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil,
                  let number = Double(id) else { return false }
            numbers += 1
            if id != (number == number.rounded() && abs(number) < 1e15 ? String(Int64(number)) : "\(number)") { changed = true }
            return true
        }
        while let block = try? handle.read(upToCount: 1 << 16), !block.isEmpty {
            pending.append(block)
            while let end = pending.firstIndex(of: 0x0A) {
                guard take(pending[pending.startIndex..<end]) else { return false }
                pending = Data(pending[(end + 1)...])
            }
        }
        if !pending.isEmpty, !take(pending) { return false }
        return numbers > 0 && changed
    }
}
