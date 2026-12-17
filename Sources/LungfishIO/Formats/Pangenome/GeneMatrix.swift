// SPDX-License-Identifier: MIT
import Foundation

package struct GeneMatrix: Sendable {
    package let samples: [String]
    package let families: [String]
    // 0 absent, 1 present, 2 unknown. This profile never encodes copy number.
    private let cells: [UInt8]

    package init(data: Data) throws {
        guard data.count <= 128 << 20, !data.contains(0) else {
            throw PanError("Use a plain binary Rtab of at most 128 MB.")
        }
        var header = [String](), names = [String](), seen = Set<String>(), values = [UInt8]()
        var line = 0
        var start = data.startIndex
        while start < data.endIndex {
            try Task.checkCancellation()
            line += 1
            let end = data[start...].firstIndex(of: 10) ?? data.endIndex
            var row = data[start..<end]
            start = end + 1
            if row.last == 13 { row = row.dropLast() }
            guard row.count < 2 << 20 else { throw PanError("Rtab line \(line) exceeds 2 MB.") }
            let columns = row.split(separator: 9, maxSplits: 20_001, omittingEmptySubsequences: false)
            guard let raw = columns.first, let id = String(data: raw, encoding: .utf8),
                  !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  id.rangeOfCharacter(from: .controlCharacters) == nil, id.utf8.count <= 4096 else {
                throw PanError("Rtab line \(line) needs a valid family name.")
            }
            if line == 1 {
                guard id == "Gene", (2...20_001).contains(columns.count) else {
                    throw PanError("Start the Rtab with Gene and 1 to 20,000 tab-separated sample names.")
                }
                for bytes in columns.dropFirst() {
                    guard let sample = String(data: bytes, encoding: .utf8), !sample.trimmingCharacters(in: .whitespaces).isEmpty,
                          sample.rangeOfCharacter(from: .controlCharacters) == nil, sample.utf8.count <= 4096,
                          seen.insert(sample).inserted else { throw PanError("Check for empty or duplicate sample names on line 1.") }
                    header.append(sample)
                }
                seen.removeAll()
                continue
            }
            guard columns.count == header.count + 1, names.count < 1_000_000, seen.insert(id).inserted else {
                throw PanError("Rtab line \(line) has a repeated family, a different column count or exceeds one million families.")
            }
            names.append(id)
            for bytes in columns.dropFirst() {
                switch bytes.count {
                case 0: values.append(2)
                case 1 where bytes.first == 48: values.append(0)
                case 1 where bytes.first == 49: values.append(1)
                case 1 where bytes.first == 46: values.append(2)
                case 2 where bytes.first == 78 && bytes.last == 65: values.append(2)
                default: throw PanError("Rtab line \(line) requires 0 or 1. Use NA, a dot or a blank field for missing calls.")
                }
            }
        }
        guard !names.isEmpty else { throw PanError("No family rows found in the Rtab.") }
        samples = header
        families = names
        cells = values
    }

    package subscript(row: Int, column: Int) -> UInt8 { cells[row * samples.count + column] }

    package struct Row: Identifiable, Sendable {
        package let id: Int
        package let present: Int
        package let callable: Int
        package var frequency: Double { callable == 0 ? -1 : Double(present) / Double(callable) }
        package func core(at threshold: Int) -> Bool {
            callable > 0 && present * 100 >= threshold * callable
        }
    }

    package func summary(row: Int, columns: [Int]) -> Row {
        var present = 0, callable = 0
        for column in columns {
            let value = self[row, column]
            if value == 1 { present += 1 }
            if value != 2 { callable += 1 }
        }
        return Row(id: row, present: present, callable: callable)
    }

    package func export(rows: [Row], columns: [Int]) throws -> String {
        guard !rows.isEmpty, !columns.isEmpty else { throw PanError("Include at least one sample and one family.") }
        var text = "Gene\t" + columns.map { samples[$0] }.joined(separator: "\t") + "\n"
        for row in rows {
            try Task.checkCancellation()
            text += families[row.id]
            for column in columns {
                let value = self[row.id, column]
                text += value == 2 ? "\tNA" : value == 1 ? "\t1" : "\t0"
            }
            text += "\n"
        }
        return text
    }
}
