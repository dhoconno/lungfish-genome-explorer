import Foundation

package enum CoverageError: LocalizedError {
    case invalidCriteria, badDepth, invalidSpan, missingIndex, unsupportedFormat, unavailableTool
    package var errorDescription: String? {
        switch self {
        case .invalidCriteria: "Set a nonnegative cutoff or separate zero track, low no higher than high, and positive lengths."
        case .badDepth: "Depth output is incomplete, malformed or out of order. No missing positions were counted as zero."
        case .invalidSpan: "Select a nonempty span within one named reference."
        case .missingIndex: "An alignment and its index are required."
        case .unsupportedFormat: "Choose indexed BAM or CRAM with its reference FASTA. SAM has no indexed span access."
        case .unavailableTool: "The samtools version could not be verified."
        }
    }
}

package struct CoverageCriteria: Codable, Sendable, Equatable {
    package let low: Int?
    package let high: Int?
    package let separateZero: Bool
    package let lowLength: Int
    package let highLength: Int
    package let zeroLength: Int

    package init(low: Int?, high: Int?, separateZero: Bool = false,
                 lowLength: Int = 1, highLength: Int = 1, zeroLength: Int = 1) throws {
        guard low != nil || high != nil || separateZero,
              (low ?? 0) >= 0, (high ?? 0) >= 0, (low ?? 0) <= (high ?? Int.max),
              min(lowLength, highLength, zeroLength) > 0 else { throw CoverageError.invalidCriteria }
        self.low = low
        self.high = high
        self.separateZero = separateZero
        self.lowLength = lowLength
        self.highLength = highLength
        self.zeroLength = zeroLength
    }

    func classify(_ depth: Int) -> CoverageInterval.Kind? {
        if separateZero && depth == 0 { return .zero }
        if let low, depth < low { return .low }
        if let high, depth > high { return .high }
        return nil
    }
}

package struct CoverageInterval: Codable, Sendable, Equatable {
    package enum Kind: String, Codable, Sendable { case low, high, zero }
    package let reference: String
    package let start: Int
    package let end: Int
    package let kind: Kind
    package let minimum: Int
    package let maximum: Int
    package let mean: Double
    package let median: Double
    package var length: Int { end - start }
    package var display: String { "\(reference):\(start + 1)-\(end)" }
    package var bed: String { "\(reference)\t\(start)\t\(end)\t\(kind.rawValue)" }
}

/// Accepts contiguous, zero-based chunks. End each selected span explicitly,
/// even when another selection starts at the next base of the same contig.
package struct CoverageScan: Sendable {
    package let criteria: CoverageCriteria
    package private(set) var intervals = [CoverageInterval]()
    package private(set) var bases = 0
    package private(set) var histogram = [Int: Int]()
    private var reference: String?
    private var position = 0
    private var open: CoverageInterval.Kind?
    private var start = 0
    private var counts = [Int: Int]()
    private var sum = 0.0

    package init(criteria: CoverageCriteria) { self.criteria = criteria }

    package func atLeast(_ cutoff: Int) -> Int {
        histogram.reduce(0) { $0 + ($1.key >= cutoff ? $1.value : 0) }
    }

    package mutating func consume<C: Collection>(_ name: String, start offset: Int, depths: C) throws where C.Element == Int {
        guard !name.isEmpty, offset >= 0, !depths.isEmpty, offset <= Int.max - depths.count,
              reference == nil || (reference == name && position == offset),
              depths.allSatisfy({ $0 >= 0 }) else { throw CoverageError.badDepth }
        reference = name
        position = offset
        for depth in depths {
            if position.isMultiple(of: 4096) { try Task.checkCancellation() }
            histogram[depth, default: 0] += 1
            bases += 1
            let kind = criteria.classify(depth)
            if kind != open {
                finish()
                open = kind
                start = position
            }
            if kind != nil {
                counts[depth, default: 0] += 1
                sum += Double(depth)
            }
            position += 1
        }
    }

    package mutating func endSpan() {
        finish()
        reference = nil
    }

    private mutating func finish() {
        guard let open, let reference else { return }
        defer {
            self.open = nil
            counts.removeAll(keepingCapacity: true)
            sum = 0
        }
        let limit = switch open {
        case .zero: criteria.zeroLength
        case .low: criteria.lowLength
        case .high: criteria.highLength
        }
        let length = position - start
        guard length >= limit else { return }
        let ordered = counts.keys.sorted()
        func depth(at rank: Int) -> Double {
            var remaining = rank
            for depth in ordered {
                remaining -= counts[depth, default: 0]
                if remaining < 0 { return Double(depth) }
            }
            preconditionFailure("Depth histogram does not cover the open interval")
        }
        let median = (depth(at: (length - 1) / 2) + depth(at: length / 2)) / 2
        intervals.append(CoverageInterval(
            reference: reference, start: start, end: position, kind: open,
            minimum: ordered[0], maximum: ordered[ordered.count - 1], mean: sum / Double(length), median: median
        ))
    }

    /// Require dense -aa output. A skipped row, duplicate or wrong reference
    /// is a failed read, including an entirely missing chunk.
    package static func parse(_ text: String, reference: String, range: Range<Int>) throws -> [Int] {
        var depths = [Int]()
        depths.reserveCapacity(range.count)
        for line in text.split(whereSeparator: \.isNewline) {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count == 3, columns[0] == reference,
                  Int(columns[1]) == range.lowerBound + depths.count + 1,
                  let value = Int(columns[2]), value >= 0 else { throw CoverageError.badDepth }
            depths.append(value)
        }
        guard depths.count == range.count else { throw CoverageError.badDepth }
        return depths
    }
}
