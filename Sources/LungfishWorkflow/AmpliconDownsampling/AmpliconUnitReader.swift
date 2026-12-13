// AmpliconUnitReader.swift - The unit pass: one read of the input that refuses bad input before any tool runs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishPortable

/// Input the run refuses (exit 65), naming the first bad record.
public struct AmpliconInputRefusal: Error, LocalizedError, Equatable, Sendable {
    public let message: String
    /// The 1-based record that showed the problem, counted in the file the message names.
    public let recordNumber: Int

    public init(_ message: String, recordNumber: Int) {
        self.message = message
        self.recordNumber = recordNumber
    }

    public var errorDescription: String? { message }
}

/// One FASTQ record with any carriage return removed.
struct AmpliconFASTQRecord {
    var header: [UInt8]
    var sequence: [UInt8]
    var quality: [UInt8]

    var headerString: String { String(decoding: header, as: UTF8.self) }
}

/// Reads FASTQ records from a plain or gzip file (multi-member gzip and CRLF read as plain does).
final class AmpliconFASTQRecordReader {
    private let reader: FASTQRawLineReader
    let url: URL
    private(set) var recordNumber = 0

    init(url: URL) throws {
        self.url = url
        do {
            reader = try FASTQRawLineReader(url: url, launcher: ToolProcessChildLauncher())
        } catch {
            throw AmpliconInputRefusal("\(url.lastPathComponent) cannot be read: \(error.localizedDescription)", recordNumber: 0)
        }
    }

    deinit { reader.close() }

    private func line() throws -> [UInt8]? {
        guard var line = try reader.nextLine() else { return nil }
        if line.last == 0x0D { line.removeLast() }
        return line
    }

    /// The next record, nil at the end. A record that is not FASTQ is refused with its number.
    func next() throws -> AmpliconFASTQRecord? {
        var header: [UInt8]?
        while let candidate = try line() {
            if candidate.isEmpty { continue }
            header = candidate
            break
        }
        guard let header else { return nil }
        recordNumber += 1
        guard header.first == UInt8(ascii: "@"), let sequence = try line(), let plus = try line(),
              plus.first == UInt8(ascii: "+"), let quality = try line(), quality.count == sequence.count else {
            throw AmpliconInputRefusal(
                "Record \(recordNumber) of \(url.lastPathComponent) is not a whole FASTQ record, so nothing was run.",
                recordNumber: recordNumber
            )
        }
        return AmpliconFASTQRecord(header: Array(header.dropFirst()), sequence: sequence, quality: quality)
    }
}

/// Writes FASTQ records with the unit index as the name, buffered.
final class AmpliconRelabelledWriter {
    private let handle: FileHandle
    private var buffer: [UInt8] = []

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(1 << 20)
    }

    func write(index: Int, _ record: AmpliconFASTQRecord) throws {
        buffer.append(UInt8(ascii: "@"))
        buffer.append(contentsOf: String(index).utf8)
        buffer.append(0x0A)
        buffer.append(contentsOf: record.sequence)
        buffer.append(contentsOf: [0x0A, UInt8(ascii: "+"), 0x0A])
        buffer.append(contentsOf: record.quality)
        buffer.append(0x0A)
        if buffer.count >= 1 << 20 { try flush() }
    }

    func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    func close() throws {
        try flush()
        try handle.close()
    }
}

/// What the unit pass found.
public struct AmpliconUnitScan: Sendable {
    public let table: AmpliconUnitTable
    /// FASTQ copies named by unit index: one file of single reads, or R1 and R2. Empty when no scratch was given.
    public let relabelledReads: [URL]
    /// The first headers. The platform comes from ``AmpliconPlatformDetector``, which reads the input before this pass.
    public let firstHeaders: [String]
    /// True when bases were read and every base of the first
    /// ``AmpliconDownsamplingDefaults/constantQualitySampleRecords`` records carries one score, the placeholder SRA
    /// Lite writes. Such scores measure nothing, so the quality floor is skipped.
    public var qualityScoresAreConstant = false
}

/// Reads every record once (R2-SWIFT C6). It takes unit IDs by
/// ``LungfishPortable/FASTQReadLayoutClassifier/areMates(_:_:)`` and refuses mates out of step, a repeated unit ID and a
/// file that mixes pairs with single reads, all before any tool runs.
public struct AmpliconUnitReader: Sendable {
    public let reads: AmpliconDownsampleInput.Reads

    public init(reads: AmpliconDownsampleInput.Reads) {
        self.reads = reads
    }

    private final class Accumulator {
        var hashes: [UInt64] = []
        var lengths: [UInt32] = []
        var qualities: [Float] = []
        var headers: [String] = []
        /// The constant-score check on the first records: records looked at, the first score seen, and whether any
        /// later score differs from it.
        var sampledRecords = 0
        var firstScore: UInt8?
        var scoresVary = false

        /// How each unit's mean quality is taken (R-BIO-3 Q4).
        let qualityUnit: AmpliconQualityFloorUnit

        init(qualityUnit: AmpliconQualityFloorUnit) {
            self.qualityUnit = qualityUnit
        }

        /// True when a score was read and none of the sampled records holds a second one.
        var scoresAreConstant: Bool { firstScore != nil && !scoresVary }

        func add(id: String, records: [AmpliconFASTQRecord]) {
            hashes.append(AmpliconUnitKey.idHash(of: id))
            var bases = 0
            var sum = 0.0
            for record in records {
                bases += record.sequence.count
                switch qualityUnit {
                case .meanPhred:
                    var phred = 0
                    for byte in record.quality { phred += Int(byte) - 33 }
                    sum += Double(phred)
                case .meanErrorPhred:
                    for byte in record.quality { sum += qualityUnit.term(ofScore: byte) }
                }
                if !scoresVary, sampledRecords < AmpliconDownsamplingDefaults.constantQualitySampleRecords {
                    sampledRecords += 1
                    if firstScore == nil { firstScore = record.quality.first }
                    if let firstScore, record.quality.contains(where: { $0 != firstScore }) { scoresVary = true }
                }
            }
            lengths.append(UInt32(clamping: bases))
            qualities.append(Float(qualityUnit.mean(ofSum: sum, bases: bases)))
            if headers.count < 4 { headers.append(contentsOf: records.map(\.headerString)) }
        }
    }

    /// Reads the input, writing the relabelled copies into `scratch` when it is given. Each unit's mean quality is
    /// taken in `qualityUnit`, the floor's unit of the run's platform (R-BIO-3 Q4).
    public func scan(copiesTo scratch: URL?, qualityUnit: AmpliconQualityFloorUnit = .meanPhred) throws -> AmpliconUnitScan {
        let unit = Accumulator(qualityUnit: qualityUnit)
        var copies: [URL] = []
        let layout: AmpliconReadLayout
        switch reads {
        case .paired(let r1URL, let r2URL):
            layout = .splitPaired
            let r1 = try AmpliconFASTQRecordReader(url: r1URL)
            let r2 = try AmpliconFASTQRecordReader(url: r2URL)
            let writers = try scratch.map { folder -> [AmpliconRelabelledWriter] in
                copies = [folder.appendingPathComponent("units_R1.fastq"), folder.appendingPathComponent("units_R2.fastq")]
                return try copies.map(AmpliconRelabelledWriter.init(url:))
            }
            while true {
                try Self.checkCancelled(every: unit.hashes.count)
                let first = try r1.next()
                let second = try r2.next()
                guard let first, let second else {
                    if first == nil, second == nil { break }
                    let (longer, shorter, number) = first != nil
                        ? (r1URL, r2URL, r1.recordNumber) : (r2URL, r1URL, r2.recordNumber)
                    throw AmpliconInputRefusal(
                        "\(longer.lastPathComponent) holds more reads than \(shorter.lastPathComponent): record \(number) "
                            + "has no mate, so the mates are out of step and nothing was run.",
                        recordNumber: number
                    )
                }
                guard let id = AmpliconUnitID.pairUnitID(first.headerString, second.headerString) else {
                    throw AmpliconInputRefusal(
                        "Record \(r2.recordNumber) of \(r2URL.lastPathComponent) (\(AmpliconUnitID.readID(of: second.headerString))) "
                            + "is not the mate of record \(r1.recordNumber) of \(r1URL.lastPathComponent) "
                            + "(\(AmpliconUnitID.readID(of: first.headerString))), so the mates are out of step and nothing was run.",
                        recordNumber: r2.recordNumber
                    )
                }
                if let writers {
                    try writers[0].write(index: unit.hashes.count, first)
                    try writers[1].write(index: unit.hashes.count, second)
                }
                unit.add(id: id, records: [first, second])
            }
            try writers?.forEach { try $0.close() }
        case .single(let url):
            let reader = try AmpliconFASTQRecordReader(url: url)
            let writer = try scratch.map { folder -> AmpliconRelabelledWriter in
                copies = [folder.appendingPathComponent("units.fastq")]
                return try AmpliconRelabelledWriter(url: copies[0])
            }
            let first = try reader.next()
            let second = first == nil ? nil : try reader.next()
            if let first, let second, let id = AmpliconUnitID.pairUnitID(first.headerString, second.headerString) {
                layout = .interleaved
                var mates = (first, second)
                var pairID = id
                // Two byte-identical first headers read as a shared-name pair. When the file then stops being pairs, the
                // ID repeats in single reads (an ONT run, say), and the words say so. The mates of a real pair differ in
                // `/1` and `/2` or in the `1:N:` and `2:N:` of the comment, even where `readID` is the same, so an
                // interleaved Illumina or SRA file with a missing mate keeps the mate words (review L1b, SF1).
                let sharedID = AmpliconUnitID.readID(of: first.headerString)
                let firstTwoShareTheID = first.header == second.header
                func repeatedID(_ record: Int) -> AmpliconInputRefusal {
                    AmpliconInputRefusal(
                        "The read ID \(sharedID) is used more than once (records 1 and 2 of \(url.lastPathComponent)), and "
                            + "record \(record) is not a mate, so these are single reads with a repeated ID. A kept read "
                            + "could not be told from its copy, so nothing was run. Give each read its own ID.",
                        recordNumber: 2
                    )
                }
                while true {
                    try Self.checkCancelled(every: unit.hashes.count)
                    try writer?.write(index: unit.hashes.count, mates.0)
                    try writer?.write(index: unit.hashes.count, mates.1)
                    unit.add(id: pairID, records: [mates.0, mates.1])
                    guard let next = try reader.next() else { break }
                    guard let mate = try reader.next() else {
                        if firstTwoShareTheID { throw repeatedID(reader.recordNumber) }
                        throw AmpliconInputRefusal(
                            "Record \(reader.recordNumber) of \(url.lastPathComponent) has no mate after it, so the "
                                + "interleaved pairs are out of step and nothing was run.",
                            recordNumber: reader.recordNumber
                        )
                    }
                    guard let nextID = AmpliconUnitID.pairUnitID(next.headerString, mate.headerString) else {
                        if firstTwoShareTheID { throw repeatedID(reader.recordNumber) }
                        throw AmpliconInputRefusal(
                            "Record \(reader.recordNumber) of \(url.lastPathComponent) is not the mate of the record before it, "
                                + "so the file mixes pairs and single reads and nothing was run.",
                            recordNumber: reader.recordNumber
                        )
                    }
                    mates = (next, mate)
                    pairID = nextID
                }
            } else {
                layout = .single
                var previous: AmpliconFASTQRecord?
                var pending = [first, second].compactMap { $0 }
                while true {
                    try Self.checkCancelled(every: unit.hashes.count)
                    let record: AmpliconFASTQRecord
                    if !pending.isEmpty {
                        record = pending.removeFirst()
                    } else if let next = try reader.next() {
                        record = next
                    } else {
                        break
                    }
                    let number = unit.hashes.count + 1
                    if let previous {
                        let before = previous.headerString, current = record.headerString
                        if AmpliconUnitID.readID(of: before) != AmpliconUnitID.readID(of: current),
                           AmpliconUnitID.pairUnitID(before, current) != nil {
                            throw AmpliconInputRefusal(
                                "Records \(number - 1) and \(number) of \(url.lastPathComponent) are the two reads of a pair, "
                                    + "but the file starts with single reads, so it mixes pairs and single reads and nothing was run.",
                                recordNumber: number
                            )
                        }
                    }
                    try writer?.write(index: unit.hashes.count, record)
                    unit.add(id: AmpliconUnitID.singleUnitID(record.headerString), records: [record])
                    previous = record
                }
            }
            try writer?.close()
        }
        try refuseRepeatedIDs(unit.hashes, layout: layout)
        let table = AmpliconUnitTable(
            layout: layout, idHashes: unit.hashes, lengths: unit.lengths, meanQualities: unit.qualities,
            qualityUnit: qualityUnit, inputIsGzip: Self.isGzip(reads.files[0])
        )
        return AmpliconUnitScan(table: table, relabelledReads: copies, firstHeaders: unit.headers,
                                qualityScoresAreConstant: unit.scoresAreConstant)
    }

    /// Refuses a unit ID that names two units. Equal hashes are checked against the IDs in a second pass, so only a
    /// true repeat is refused.
    private func refuseRepeatedIDs(_ hashes: [UInt64], layout: AmpliconReadLayout) throws {
        var sorted = hashes
        sorted.sort()
        var repeated = Set<UInt64>()
        if sorted.count > 1 {
            for index in 1..<sorted.count where sorted[index] == sorted[index - 1] { repeated.insert(sorted[index]) }
        }
        guard !repeated.isEmpty else { return }
        var seen: [UInt64: Set<String>] = [:]
        var unitIndex = 0
        try forEachUnitID(layout: layout) { id in
            unitIndex += 1
            let hash = AmpliconUnitKey.idHash(of: id)
            guard repeated.contains(hash) else { return }
            if seen[hash, default: []].contains(id) {
                let record = layout.isPaired ? unitIndex * 2 : unitIndex
                throw AmpliconInputRefusal(
                    "The read ID \(id) is used more than once for different \(layout.isPaired ? "pairs" : "reads") (first repeated at record "
                        + "\(record) of \(reads.files[0].lastPathComponent)), so a kept read could not be told from its copy and "
                        + "nothing was run.",
                    recordNumber: record
                )
            }
            seen[hash, default: []].insert(id)
        }
    }

    /// Calls `body` with each unit ID in input order, on input the scan already accepted.
    func forEachUnitID(layout: AmpliconReadLayout, _ body: (String) throws -> Void) throws {
        switch reads {
        case .paired(let r1URL, let r2URL):
            let r1 = try AmpliconFASTQRecordReader(url: r1URL)
            let r2 = try AmpliconFASTQRecordReader(url: r2URL)
            while let first = try r1.next(), let second = try r2.next() {
                try body(AmpliconUnitID.pairUnitID(first.headerString, second.headerString) ?? "")
            }
        case .single(let url):
            let reader = try AmpliconFASTQRecordReader(url: url)
            while let first = try reader.next() {
                if layout == .interleaved, let second = try reader.next() {
                    try body(AmpliconUnitID.pairUnitID(first.headerString, second.headerString) ?? "")
                } else {
                    try body(AmpliconUnitID.singleUnitID(first.headerString))
                }
            }
        }
    }

    /// Throws `CancellationError` once in every 65,536 records when the task is cancelled, so a cancel in a loop that
    /// reads gigabytes is seen in seconds, not after the last record (review L1, SF2). `count` is the number of the
    /// record or unit about to be read.
    static func checkCancelled(every count: Int) throws {
        if count & 0xFFFF == 0 { try Task.checkCancellation() }
    }

    /// Whether a file starts with the gzip magic.
    static func isGzip(_ url: URL) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: url.path) else { return false }
        defer { try? handle.close() }
        let magic = (try? handle.read(upToCount: 2)) ?? Data()
        return magic.count == 2 && magic[magic.startIndex] == 0x1F && magic[magic.startIndex + 1] == 0x8B
    }
}
