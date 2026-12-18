// SPDX-License-Identifier: MIT
import Foundation

/// Edits on the aligned part of a GAF walk. Offsets are independent of
/// both the query strand and the direction of the displayed reference.
struct PanPileupEdits {
    enum Change {
        case substitution(UInt8)
        case deletion
        case insertion
    }
    struct Event {
        let offsets: Range<Int>
        let change: Change
    }
    let events: [Event]

    /// Missing cs gives alignment spans only. A malformed cs must not
    /// turn a known deletion into apparent coverage.
    init(_ cs: String?, span: Int) throws {
        guard let cs else {
            events = []
            return
        }
        let invalid = PanError("The alignment edits do not match the graph walk.")
        var bytes = cs.utf8[...]
        var changes = [Event]()
        var pos = 0
        func number() throws -> Int {
            let digits = bytes.prefix { (48...57).contains($0) }
            guard !digits.isEmpty, digits.count < 20,
                  let n = Int(String(decoding: digits, as: UTF8.self)), n <= span - pos else { throw invalid }
            bytes = bytes.dropFirst(digits.count)
            return n
        }
        func base() throws -> UInt8 {
            guard let byte = bytes.popFirst(), GFADNA.alphabet.contains(byte) else { throw invalid }
            return byte & 0xDF
        }
        while let operation = bytes.popFirst() {
            switch operation {
            case 58: // : short match
                let length = try number()
                pos += length
            case 42: // * reference, query
                guard pos < span else { throw invalid }
                _ = try base()
                changes.append(Event(offsets: pos..<(pos + 1), change: .substitution(try base())))
                pos += 1
            case 43, 45, 61: // + insertion, - deletion, = long match
                let length = bytes.prefix { GFADNA.alphabet.contains($0) }.count
                guard length > 0 else { throw invalid }
                bytes = bytes.dropFirst(length)
                if operation == 43 {
                    // Terminal insertions can represent clipping. Mark only
                    // internal ones, at the preceding base on the walk.
                    if pos > 0, pos < span {
                        changes.append(Event(offsets: (pos - 1)..<pos, change: .insertion))
                    }
                } else {
                    guard length <= span - pos else { throw invalid }
                    if operation == 45 {
                        changes.append(Event(offsets: pos..<(pos + length), change: .deletion))
                    }
                    pos += length
                }
            case 126: // ~ donor, skipped length, acceptor
                _ = try base()
                _ = try base()
                let length = try number()
                guard length > 0 else { throw invalid }
                _ = try base()
                _ = try base()
                changes.append(Event(offsets: pos..<(pos + length), change: .deletion))
                pos += length
            default: throw invalid
            }
            guard changes.count <= 250_000 else { throw PanError("Too many edits on a single read.") }
        }
        guard pos == span else { throw invalid }
        events = changes
    }

    func overlapping(_ range: Range<Int>) -> ArraySlice<Event> {
        var low = 0, high = events.count
        while low < high {
            let mid = (low + high) / 2
            if events[mid].offsets.upperBound <= range.lowerBound { low = mid + 1 }
            else { high = mid }
        }
        return events[low...].prefix { $0.offsets.lowerBound < range.upperBound }
    }
}
