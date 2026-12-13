// FASTQAmpliconsTable.swift - What the Amplicons tab of a Downsample per Amplicon child shows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// One amplicon of a child's `amplicons.tsv`, in the tab's columns (plan GUI, Result).
struct FASTQAmpliconsTableRow: Equatable, Sendable {
    let amplicon: String
    let readsIn: Int
    let belowQualityFloor: Int
    let addedBack: Int
    let kept: Int
    let result: String

    var cells: [String] {
        [amplicon, Self.grouped(readsIn), Self.grouped(belowQualityFloor), Self.grouped(addedBack), Self.grouped(kept), result]
    }

    static func grouped(_ value: Int) -> String { FASTQAmpliconDownsampleParameters.grouped(value) }
}

/// The Amplicons tab's table, read from the `amplicons.tsv` that `lungfish-cli fastq amplicon-downsample` writes in
/// the child: one row per group, `unassigned` last. The tab shows only when the bundle holds the file.
struct FASTQAmpliconsTable: Equatable, Sendable {
    static let filename = "amplicons.tsv"
    static let columnTitles = ["Amplicon", "Reads In", "Below Quality Floor", "Added Back", "Kept", "Result"]
    /// The file's header, `AmpliconChildWriter.writeAmpliconsTable`.
    static let header = ["group", "unit", "name", "units_in", "dropped_by_quality", "dropped_by_length", "topped_up",
                         "kept", "result"]

    let unit: FASTQAmpliconDownsampleParameters.Unit
    let rows: [FASTQAmpliconsTableRow]

    /// The caption names the unit the counts are in (R2-UX OB1).
    var caption: String { unit == .pair ? "Counts are read pairs." : "Counts are reads." }

    /// Copy as TSV: the tab's column titles, then one line per row, as the tab shows them but with plain numbers.
    var tsv: String {
        let lines = rows.map { row in
            [row.amplicon, "\(row.readsIn)", "\(row.belowQualityFloor)", "\(row.addedBack)", "\(row.kept)", row.result]
                .joined(separator: "\t")
        }
        return ([Self.columnTitles.joined(separator: "\t")] + lines).joined(separator: "\n") + "\n"
    }

    enum ReadError: Error, Equatable {
        case notAnAmpliconsTable
        case badRow(line: Int)
    }

    /// Whether `bundle` holds an `amplicons.tsv`, the test that shows the tab. It reads one directory entry.
    static func isPresent(in bundle: URL) -> Bool {
        FileManager.default.fileExists(atPath: bundle.appendingPathComponent(filename).path)
    }

    /// Reads the table off the main actor. Nil when the bundle holds no `amplicons.tsv`.
    static func load(from bundle: URL) async throws -> FASTQAmpliconsTable? {
        let url = bundle.appendingPathComponent(filename)
        return try await Task.detached(priority: .userInitiated) {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try parse(String(contentsOf: url, encoding: .utf8))
        }.value
    }

    static func parse(_ text: String) throws -> FASTQAmpliconsTable {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.hasSuffix("\r") ? $0.dropLast() : $0 }
        guard let first = lines.first, first.split(separator: "\t").map(String.init) == header else {
            throw ReadError.notAnAmpliconsTable
        }
        lines.removeFirst()
        var unit = FASTQAmpliconDownsampleParameters.Unit.read
        var rows: [FASTQAmpliconsTableRow] = []
        for (index, line) in lines.enumerated() {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == header.count, let rowUnit = FASTQAmpliconDownsampleParameters.Unit(rawValue: fields[1]),
                  let readsIn = Int(fields[3]), let quality = Int(fields[4]), let addedBack = Int(fields[6]),
                  let kept = Int(fields[7]) else { throw ReadError.badRow(line: index + 2) }
            unit = rowUnit
            rows.append(FASTQAmpliconsTableRow(
                amplicon: fields[0] == "unassigned" ? "Unassigned" : fields[2], readsIn: readsIn,
                belowQualityFloor: quality, addedBack: addedBack, kept: kept, result: titleCased(fields[8])
            ))
        }
        return FASTQAmpliconsTable(unit: unit, rows: rows)
    }

    /// "All kept" reads "All Kept" in the tab (plan GUI, Result).
    private static func titleCased(_ text: String) -> String {
        text.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}
