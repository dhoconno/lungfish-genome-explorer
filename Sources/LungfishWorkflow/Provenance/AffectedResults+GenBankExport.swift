// AffectedResults+GenBankExport.swift - The affected row of a GenBank file exported from a circular record (lane AFF8)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation

extension AffectedResults.RecordName {
    /// `lungfish convert` (`ConvertCommand.swift:310`). The app's sequence export runs the command too
    /// (`SequenceExportRoute.swift:50`), so its record has this root.
    public static let convert = "lungfish convert"
}

extension AffectedResults {
    /// Lane AFF8 (review W3A-3, Affected judgement, and W3A-3-S1). Up to 15288, `lungfish convert` of a GenBank file to
    /// GenBank wrote every record as linear, and the app's GenBank export of an open file ran it on a copy its own writer
    /// staged as linear. A site across the origin, such as `20^1`, came out as the two bases `join(20,1)`. 9acade85b writes
    /// a span or site across the origin as read and c456bab93 keeps the topology, but files made before stay wrong
    /// (``convertedACircularGenBankRecordAsLinear(_:)``).
    static let genBankExportRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN", kinds: [.genBankExportCircularRecord], firstBuild: 8,
            lastBuild: 15288,
            sentence: "If this GenBank file came from a circular record, the version that wrote it marked it as linear and "
                + "wrote any site across the origin, such as 20^1, as the two bases join(20,1).",
            whatToDo: "Convert the original GenBank file again, or open it and export it again, with this version, which "
                + "keeps the record circular and writes each feature as it was read.",
            fixCommit: "c456bab93"
        ),
    ]

    /// The extensions by which `convert` reads a GenBank file (`ConvertCommand.swift:395`), and the formats by which it writes one.
    static let convertGenBankInputFormats: Set<String> = ["gb", "gbk", "genbank", "gbff"]
    static let convertGenBankOutputFormats: Set<String> = ["genbank", "gb"]

    /// The prefix of the folder in which the app's sequence export stages a copy of an open file for `convert`
    /// (`SequenceExportStaging.swift:87`).
    static let stagedSequenceExportFolderPrefix = "sequence-export-"

    /// Whether a `lungfish convert` record of a GenBank file to GenBank with annotations wrote a circular record as linear
    /// with a feature across its origin (review W3A-3, Affected judgement, items 1 and 2):
    /// 1. An input that still holds its recorded digest decides. It is affected when a record of it says circular in its
    ///    LOCUS line and holds a reversed span, such as `16..5`, or the site `L^1`, where L is that record's length.
    /// 2. Without such an input, the output decides. It is affected when it holds a location that is exactly `join(L,1)` or
    ///    `complement(join(L,1))`, the site's printed form. An input that is gone or edited, and the copy the app's export
    ///    staged from the open file, already linear, are not such an input.
    /// It reads each file whole, once, and a gzipped file reads as nothing.
    static func convertedACircularGenBankRecordAsLinear(_ envelope: ProvenanceEnvelope) -> Bool {
        func text(_ key: String) -> String? {
            guard case .string(let value)? = envelope.options.explicit[key] ?? envelope.options.resolvedDefaults[key] else {
                return nil
            }
            return value.lowercased()
        }
        let annotations = envelope.options.explicit["includeAnnotations"] ?? envelope.options.resolvedDefaults["includeAnnotations"]
        guard text("inputFormat").map(convertGenBankInputFormats.contains) == true,
              text("toFormat").map(convertGenBankOutputFormats.contains) == true,
              annotations == .boolean(true) else { return false }
        let inputs = envelope.files.filter { $0.role == .input }
        var withoutAnInput = inputs.isEmpty
        for input in inputs {
            let url = URL(fileURLWithPath: input.path)
            guard !url.deletingLastPathComponent().lastPathComponent.hasPrefix(stagedSequenceExportFolderPrefix),
                  let data = FileManager.default.contents(atPath: url.path),
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == input.checksumSHA256?.lowercased(),
                  let records = genBankRecords(data) else {
                withoutAnInput = true
                continue
            }
            let crossesTheOrigin = records.contains { record in
                guard record.circular, let length = record.length else { return false }
                return record.locations.contains { location in
                    numberPairs(in: location, around: "..").contains { $0.0 > $0.1 }
                        || numberPairs(in: location, around: "^").contains { $0.0 == length && $0.1 == 1 }
                }
            }
            if crossesTheOrigin { return true }
        }
        guard withoutAnInput else { return false }
        return envelope.files.contains { output in
            guard output.role == .output, let data = FileManager.default.contents(atPath: output.path),
                  let records = genBankRecords(data) else { return false }
            return records.contains { record in
                guard let length = record.length else { return false }
                return record.locations.contains { $0 == "join(\(length),1)" || $0 == "complement(join(\(length),1))" }
            }
        }
    }

    /// Each record of the GenBank file `data`: the length its LOCUS line gives, whether that line says circular, and the
    /// location of each feature, joined across its continuation lines. Nil for a gzipped file.
    static func genBankRecords(_ data: Data) -> [(length: Int?, circular: Bool, locations: [String])]? {
        guard !data.starts(with: [0x1F, 0x8B]) else { return nil }
        var records: [(length: Int?, circular: Bool, locations: [String])] = []
        var inFeatures = false
        var inLocation = false
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            if line.hasPrefix("LOCUS") {
                let words = line.split(separator: " ")
                let unit = words.firstIndex { $0 == "bp" || $0 == "aa" }
                records.append((unit.flatMap { $0 > 0 ? Int(words[$0 - 1]) : nil }, words.contains { $0.lowercased() == "circular" }, []))
                inFeatures = false
            } else if line.hasPrefix("FEATURES") {
                inFeatures = !records.isEmpty
            } else if !line.hasPrefix(" ") {
                inFeatures = false
            } else if inFeatures, line.hasPrefix("     ") {
                let body = line.dropFirst(5)
                let rest = body.trimmingCharacters(in: .whitespaces)
                if body.first != " " {
                    // A feature line: its key, then its location from column 22.
                    let location = rest.split(separator: " ", maxSplits: 1).dropFirst().first
                    records[records.count - 1].locations.append(location.map { $0.trimmingCharacters(in: .whitespaces) } ?? "")
                    inLocation = true
                } else if rest.hasPrefix("/") {
                    inLocation = false
                } else if inLocation {
                    records[records.count - 1].locations[records[records.count - 1].locations.count - 1] += rest
                }
            }
        }
        return records
    }

    /// The pairs of numbers on either side of `separator` in the location `location`, with no partial mark kept.
    static func numberPairs(in location: String, around separator: String) -> [(Int, Int)] {
        let pattern = "([0-9]+)" + NSRegularExpression.escapedPattern(for: separator) + "[<>]?([0-9]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let text = location as NSString
        return regex.matches(in: location, range: NSRange(location: 0, length: text.length)).compactMap { match in
            guard let first = Int(text.substring(with: match.range(at: 1))),
                  let second = Int(text.substring(with: match.range(at: 2))) else { return nil }
            return (first, second)
        }
    }
}
