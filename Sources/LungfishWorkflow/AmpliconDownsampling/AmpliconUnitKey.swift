// AmpliconUnitKey.swift - The seeded key and the unit ID of a read or a read pair
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishPortable

/// `amplicon-unit-key-v1`: FNV-1a 64 of the unit ID, then the SplitMix64 finalizer of that hash mixed with the seed
/// (Q-S3). The key depends only on the seed and the ID, so neither the kept set nor the discovery sample depends on
/// the input order or a tool's thread count.
public enum AmpliconUnitKey {
    /// The name the record holds. Any change to ``idHash(of:)`` or ``key(idHash:seed:)`` needs a new name.
    public static let name = "amplicon-unit-key-v1"

    private static let offsetBasis: UInt64 = 0xCBF2_9CE4_8422_2325
    private static let prime: UInt64 = 0x0000_0100_0000_01B3
    private static let golden: UInt64 = 0x9E37_79B9_7F4A_7C15

    /// FNV-1a 64 of the bytes.
    @inline(__always)
    public static func idHash<Bytes: Sequence>(bytes: Bytes) -> UInt64 where Bytes.Element == UInt8 {
        var hash = offsetBasis
        for byte in bytes {
            hash = (hash ^ UInt64(byte)) &* prime
        }
        return hash
    }

    /// FNV-1a 64 of the UTF-8 of a unit ID.
    public static func idHash(of id: String) -> UInt64 {
        idHash(bytes: id.utf8)
    }

    /// The seeded key of a unit from its ID hash.
    @inline(__always)
    public static func key(idHash: UInt64, seed: UInt64) -> UInt64 {
        var z = idHash ^ (seed &* golden)
        z = z &+ golden
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// The seeded key of a unit ID.
    public static func key(of id: String, seed: UInt64) -> UInt64 {
        key(idHash: idHash(of: id), seed: seed)
    }
}

/// The unit ID of a read or a pair (Q-A6): the read ID, less a mate suffix only where
/// ``FASTQReadLayoutClassifier/areMates(_:_:)`` calls two records mates. A lone `SRR.N` names a spot and stays whole.
public enum AmpliconUnitID {

    /// The read ID of a header line: no `@`, up to the first space or tab.
    public static func readID(of header: String) -> Substring {
        let trimmed = header.drop(while: { $0 == "@" })
        if let end = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) {
            return trimmed[..<end]
        }
        return trimmed
    }

    /// The unit ID of a single read: its read ID.
    public static func singleUnitID(_ header: String) -> String {
        String(readID(of: header))
    }

    /// The unit ID two mates share, nil when the classifier does not call them mates (read 1 then read 2).
    public static func pairUnitID(_ first: String, _ second: String) -> String? {
        let first = first.hasPrefix("@") ? String(first.dropFirst()) : first
        let second = second.hasPrefix("@") ? String(second.dropFirst()) : second
        guard FASTQReadLayoutClassifier.areMates(first, second) else { return nil }
        let id = readID(of: first)
        if let pair = ReadPair.parse(from: String(id)) ?? ReadPair.parse(from: first) {
            return pair.pairId
        }
        if id == readID(of: second) { return String(id) }
        // The dotted form `SRR1.7.1` and `SRR1.7.2`: the stem names the spot.
        return String(id.dropLast(2))
    }
}

/// How the reads of a run are laid out.
public enum AmpliconReadLayout: String, Sendable, Codable {
    /// One file of single reads.
    case single
    /// One file of mates in turn.
    case interleaved
    /// R1 and R2 files.
    case splitPaired

    /// Whether a unit is a pair.
    public var isPaired: Bool { self != .single }
}

/// The unit pass result (20 bytes a unit, R2-SWIFT C6): the ID hash, the bases of the unit's records, and the mean
/// quality over every base of them in ``qualityUnit``. Unit `i` is the `i`th unit in input order.
public struct AmpliconUnitTable: Sendable, Equatable {
    public let layout: AmpliconReadLayout
    public let idHashes: [UInt64]
    public let lengths: [UInt32]
    public let meanQualities: [Float]
    /// How ``meanQualities`` were taken (R-BIO-3 Q4).
    public let qualityUnit: AmpliconQualityFloorUnit
    public let inputIsGzip: Bool

    public init(layout: AmpliconReadLayout, idHashes: [UInt64], lengths: [UInt32], meanQualities: [Float],
                qualityUnit: AmpliconQualityFloorUnit = .meanPhred, inputIsGzip: Bool) {
        precondition(idHashes.count == lengths.count && lengths.count == meanQualities.count)
        self.layout = layout
        self.idHashes = idHashes
        self.lengths = lengths
        self.meanQualities = meanQualities
        self.qualityUnit = qualityUnit
        self.inputIsGzip = inputIsGzip
    }

    /// The units.
    public var count: Int { idHashes.count }

    /// The FASTQ records the units hold.
    public var recordCount: Int { layout.isPaired ? count * 2 : count }

    /// The seeded key of each unit.
    public func keys(seed: UInt64) -> [UInt64] {
        idHashes.map { AmpliconUnitKey.key(idHash: $0, seed: seed) }
    }
}
