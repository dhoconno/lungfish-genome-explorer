// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension PanCohort {
    package struct Site: Identifiable, Sendable {
        package let id: Int
        package let pos: Int
        package let name: String
        package let ref: String
        package let alt: String
        package let filter: String
        package let calls: [Call]
        package let info: String

        package init(line: String, ordinal: Int, sampleCount: Int) throws {
            func invalid(_ reason: String) -> PanError {
                PanError("VCF record \(ordinal). \(reason)")
            }
            let size = line.utf8.count
            guard size <= PanCohortStream.lineLimit else {
                throw invalid("This row exceeds 16 MiB. Select fewer samples or a smaller callset and import again.")
            }
            guard (1...20_000).contains(sampleCount), sampleCount <= size else {
                throw invalid("Supply a multisample VCF with 1 to 20,000 sample columns matching its header.")
            }
            var row = line[...]
            if row.last?.isNewline == true { row.removeLast() }
            let fields = row.split(separator: "\t", maxSplits: sampleCount + 9, omittingEmptySubsequences: false)
            guard fields.count == sampleCount + 9, fields.allSatisfy({ !$0.isEmpty }) else {
                throw invalid("Expected nine VCF columns followed by \(sampleCount) sample columns. Use tabs and . for missing values.")
            }
            guard fields[0] != ".", fields[0].first != "#", !fields[0].contains(where: \.isWhitespace),
                  !row.utf8.contains(where: { $0 < 32 && $0 != 9 }) else {
                throw invalid("Check the chromosome and remove unexpected control characters.")
            }
            guard fields[1].utf8.allSatisfy({ (48...57).contains($0) }),
                  let position = Int(fields[1]), (1...Int(Int32.max)).contains(position) else {
                throw invalid("Use one-based VCF positions from 1 through 2147483647.")
            }
            guard fields[3].utf8.allSatisfy({ "ACGTNacgtn".utf8.contains($0) }) else {
                throw invalid("REF must contain reference bases A, C, G, T or N.")
            }
            if fields[5] != ".", Double(fields[5])?.isFinite != true {
                throw invalid("Use a numeric QUAL value or .")
            }
            // GT indexes the complete ALT list, including symbolic, spanning-deletion
            // and breakend alleles. Per-sample LAA/LAD/LPL never change GT indexes.
            var alternateCount = 0
            if fields[4] != "." {
                var remainder = fields[4]
                while true {
                    let comma = remainder.firstIndex(of: ",") ?? remainder.endIndex
                    let allele = remainder[..<comma]
                    guard !allele.isEmpty, allele != ".", !allele.contains(where: \.isWhitespace) else {
                        throw invalid("Check the comma-separated ALT alleles. Use . alone for no alternate allele.")
                    }
                    alternateCount += 1
                    if comma == remainder.endIndex { break }
                    remainder = remainder[remainder.index(after: comma)...]
                }
            }
            let format = fields[8].split(separator: ":", maxSplits: 4096, omittingEmptySubsequences: false)
            guard format.count <= 4096, !format.contains(""), Set(format).count == format.count else {
                throw invalid("Use distinct, nonempty FORMAT keys, up to 4,096 per record.")
            }
            let gtIndex = format.firstIndex(of: "GT")
            let psIndex = format.firstIndex(of: "PS")
            let onlyGT = fields[8] == "GT"
            var result = [Call]()
            result.reserveCapacity(sampleCount)
            for (sample, column) in fields.dropFirst(9).enumerated() {
                if sample.isMultiple(of: 4096) { try Task.checkCancellation() }
                let raw: Substring
                var phaseSet: String?
                if onlyGT {
                    raw = column
                } else {
                    let values = column.split(separator: ":", maxSplits: format.count, omittingEmptySubsequences: false)
                    guard values.count <= format.count else {
                        throw invalid("Sample \(sample + 1) has more values than FORMAT declares.")
                    }
                    raw = gtIndex.flatMap { $0 < values.count ? values[$0] : nil } ?? "."
                    if let index = psIndex, index < values.count, values[index] != ".", !values[index].isEmpty {
                        phaseSet = String(values[index])
                    }
                }
                guard let call = Call(raw: raw, phaseSet: phaseSet, alternateCount: alternateCount) else {
                    throw invalid("Sample \(sample + 1) has an invalid GT. Use . or allele numbers from 0 to \(alternateCount) separated by / or |.")
                }
                result.append(call)
            }
            id = ordinal
            pos = position
            name = String(fields[2])
            ref = String(fields[3])
            alt = String(fields[4])
            filter = String(fields[6])
            info = String(fields[7])
            calls = result
        }
    }

    package struct Call: Sendable {
        package let gt: String
        package let phaseSet: String?
        package let isComplete: Bool
        /// True for any observed nonzero index, even in a partially called genotype.
        package let hasAlternate: Bool

        fileprivate init?(raw: Substring, phaseSet: String?, alternateCount: Int) {
            var complete = true
            var alternate = false
            var rest = raw.utf8
            // VCF 4.5 allows an explicit phase separator before the first allele.
            if rest.first == 47 || rest.first == 124 { rest.removeFirst() }
            while true {
                guard let first = rest.first else { return nil }
                if first == 46 {
                    complete = false
                    rest.removeFirst()
                } else {
                    guard (48...57).contains(first) else { return nil }
                    var allele = 0
                    while let byte = rest.first, (48...57).contains(byte) {
                        allele = allele * 10 + Int(byte - 48)
                        guard allele <= alternateCount else { return nil }
                        rest.removeFirst()
                    }
                    if allele != 0 { alternate = true }
                }
                guard let separator = rest.first else { break }
                guard separator == 47 || separator == 124 else { return nil }
                rest.removeFirst()
            }
            gt = String(raw)
            self.phaseSet = phaseSet
            isComplete = complete
            hasAlternate = alternate
        }
    }
}
