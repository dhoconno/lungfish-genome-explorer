// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

/// This profile accepts only ASCII DNA. Derive byte complements from the shared
/// translation engine once. An array of Swift Character for a long reverse
/// traversal would be much larger than the underlying sequence.
enum GFADNA {
    static let alphabet = Set("ACGTNRYKMSWBDHVacgtnrykmswbdhv".utf8)
    static let complement: [UInt8] = {
        var table = [UInt8](repeating: 0, count: 256)
        for base in alphabet {
            let letter = String(decoding: [base], as: UTF8.self)
            table[Int(base)] = TranslationEngine.reverseComplement(letter).utf8.first ?? 0
        }
        return table
    }()

    static func appendReverse(_ bases: String, trim: Int = 0, to output: inout [UInt8]) throws {
        let table = complement
        var remaining = bases.utf8.count - trim
        for base in bases.utf8.reversed().dropFirst(trim) {
            if remaining.isMultiple(of: 262_144) { try Task.checkCancellation() }
            output.append(table[Int(base)])
            remaining -= 1
        }
    }
}

package struct GFAStep: Codable, Hashable, Sendable {
    package let id: String
    package let reverse: Bool

    package init(id: String, reverse: Bool) {
        self.id = id
        self.reverse = reverse
    }

    package var label: String { id + (reverse ? "-" : "+") }
    var opposite: Self { Self(id: id, reverse: !reverse) }
}

package struct GFASegment: Sendable {
    package let id: String
    package let sequence: String?
    package let length: Int64?
    package let tags: [String]
}

package struct GFALink: Sendable {
    package let from: GFAStep
    package let to: GFAStep
    /// For a J record this holds the verbatim distance, including a possible "*".
    package let overlap: String
    package let isJump: Bool
    package let tags: [String]
    let line: Int
}

package struct GFAPath: Sendable {
    package let id: String
    package let sample: String?
    package let haplotype: String?
    package let contig: String?
    package let start: Int64?
    package let end: Int64?
    package let isWalk: Bool
    package let steps: [GFAStep]
    /// An entry at i means use a jump between i and i+1, never an observed link.
    package let jumpAfter: Set<Int>
    package let tags: [String]
    package let length: Int64?
    package let issue: String?
    /// Number of validated overlapping bases to omit from each oriented step.
    let trim: [Int]
    /// Exclusive local end for each step. Empty when coordinates are unavailable.
    let ends: [Int64]
    package internal(set) var gbzOrigin: GBZWalkOrigin? = nil
}

package struct GFAOccurrence: Sendable, Hashable {
    package let pathIndex: Int
    package let stepIndex: Int
    /// Position of the first base of this oriented visit, including shared overlap.
    /// Local to the P record or W fragment. Add W.start only if known.
    package let offset: Int64?
}

struct GFAError: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    init(_ message: String, line: Int? = nil) {
        self.message = (line.map { "GFA line \($0). " } ?? "") + message
    }
}

/// An immutable import. Indexes refer only to the arrays of this snapshot.
package struct GFAGraph: Sendable {
    package let segments: [GFASegment]
    package let paths: [GFAPath]
    package let links: [GFALink]
    package let warnings: [String]
    package let warningCount: Int
    package let jumpCount: Int
    package let headerTags: [String]
    let segmentIndex: [String: Int]
    let incidents: [[Int]]
    let visits: [[GFAOccurrence]]

    /// Call off the main thread. P names are opaque until a separator is confirmed.
    package static func read(_ url: URL, panSNDelimiter: String? = nil) throws -> Self {
        try GFAReader(delimiter: panSNDelimiter).read(url)
    }

    package func segment(_ id: String) -> GFASegment? {
        segmentIndex[id].map { segments[$0] }
    }

    package func occurrences(of id: String) -> [GFAOccurrence] {
        guard let index = segmentIndex[id] else { return [] }
        return visits[index]
    }

    /// Incident source records in input order. A self-link appears once.
    package func neighbors(of id: String, limit: Int = 50) -> [GFALink] {
        guard limit > 0, let index = segmentIndex[id] else { return [] }
        return incidents[index].prefix(limit).map { links[$0] }
    }

    package func sequence(for step: GFAStep) throws -> String {
        guard let bases = segment(step.id)?.sequence else {
            throw GFAError("No sequence for segment \(step.id). Supply a GFA containing its bases.")
        }
        guard step.reverse else { return bases }
        var result = [UInt8]()
        result.reserveCapacity(bases.utf8.count)
        try GFADNA.appendReverse(bases, to: &result)
        return String(decoding: result, as: UTF8.self)
    }

    package func sequence(for path: GFAPath) throws -> String {
        if let issue = path.issue { throw GFAError(issue) }
        guard let length = path.length, length <= GFAReader.maximumExportLength else {
            throw GFAError("Sequence exceeds the in-memory export limit.")
        }
        var result = [UInt8]()
        result.reserveCapacity(Int(length))
        for (i, step) in path.steps.enumerated() {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard let bases = segment(step.id)?.sequence else { throw GFAError("Missing path sequence.") }
            if step.reverse {
                try GFADNA.appendReverse(bases, trim: path.trim[i], to: &result)
            } else {
                result.append(contentsOf: bases.utf8.dropFirst(path.trim[i]))
            }
        }
        guard result.count == length else { throw GFAError("Path length changed during reconstruction.") }
        return String(decoding: result, as: UTF8.self)
    }
}
