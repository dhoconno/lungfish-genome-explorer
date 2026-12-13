// AmpliconBinningStage.swift - The binner protocol, its state and the tool runner the stages share
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// Launches the tools of the binning stages. The production runner is ``NativeAmpliconToolRunner``, and a test passes
/// a stand-in.
public protocol AmpliconToolRunning: Sendable {
    func run(_ tool: NativeTool, arguments: [String], workingDirectory: URL) async throws -> NativeToolResult
    func version(of tool: NativeTool) async -> String?
}

/// The production runner: ``NativeToolRunner`` with the analysis launch time limit.
public struct NativeAmpliconToolRunner: AmpliconToolRunning {
    private let runner: NativeToolRunner

    public init(runner: NativeToolRunner = .shared) {
        self.runner = runner
    }

    public func run(_ tool: NativeTool, arguments: [String], workingDirectory: URL) async throws -> NativeToolResult {
        try await runner.run(tool, arguments: arguments, workingDirectory: workingDirectory,
                             timeout: AnalysisTimeLimit.launchTimeout)
    }

    public func version(of tool: NativeTool) async -> String? {
        await runner.getToolVersion(tool)
    }
}

/// One tool run, as the record lists it.
public struct AmpliconToolStep: Sendable, Equatable {
    /// The executable name: `vsearch`, or a tool outside ``NativeTool`` that a stage ran itself, such as `minimap2`.
    public let toolName: String
    /// The version the step ran with. Nil for a ``NativeTool`` step, which the record resolves from the runner.
    public let toolVersion: String?
    public let argv: [String]
    public let exitStatus: Int32
    public let stderr: String
    public let startedAt: Date
    public let completedAt: Date

    public init(toolName: String, toolVersion: String? = nil, argv: [String], exitStatus: Int32, stderr: String,
                startedAt: Date, completedAt: Date) {
        self.toolName = toolName
        self.toolVersion = toolVersion
        self.argv = argv
        self.exitStatus = exitStatus
        self.stderr = stderr
        self.startedAt = startedAt
        self.completedAt = completedAt
    }
}

/// What every stage sees: the scratch folder, the thread count and the runner.
public struct AmpliconStageContext: Sendable {
    public let scratch: URL
    public let threads: Int
    public let toolRunner: any AmpliconToolRunning

    public init(scratch: URL, threads: Int, toolRunner: any AmpliconToolRunning) {
        self.scratch = scratch
        self.threads = threads
        self.toolRunner = toolRunner
    }

    /// Runs a tool in the scratch folder and appends its step to `state`. A launch error or a non-zero exit throws
    /// ``AmpliconDownsampleError/failed(_:)`` with the tool's words.
    @discardableResult
    public func runTool(_ tool: NativeTool, _ arguments: [String], state: inout AmpliconBinningState) async throws -> NativeToolResult {
        try Task.checkCancellation()
        let started = Date()
        let result: NativeToolResult
        do {
            result = try await toolRunner.run(tool, arguments: arguments, workingDirectory: scratch)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            state.toolSteps.append(AmpliconToolStep(toolName: tool.executableName, argv: [tool.executableName] + arguments, exitStatus: -1,
                                                    stderr: error.localizedDescription, startedAt: started, completedAt: Date()))
            throw AmpliconDownsampleError.failed("\(tool.executableName) could not run: \(error.localizedDescription)")
        }
        let argv = result.arguments.isEmpty ? [tool.executableName] + arguments : result.arguments
        state.toolSteps.append(AmpliconToolStep(toolName: tool.executableName, argv: argv, exitStatus: result.exitCode, stderr: result.stderr,
                                                startedAt: started, completedAt: Date()))
        try Task.checkCancellation()
        guard result.isSuccess else {
            let tail = result.stderr.split(separator: "\n").suffix(3).joined(separator: " ")
            throw AmpliconDownsampleError.failed("\(tool.executableName) exited with status \(result.exitCode). \(tail)")
        }
        return result
    }
}

/// The state the stages pass along (plan, Stages). A stage reads and writes scratch files, takes only its own
/// constants, and leaves the state as it found it when it is off.
public struct AmpliconBinningState: Sendable {
    /// The unit pass result. Unit `i` is the `i`th unit of the input.
    public let table: AmpliconUnitTable
    public let seed: UInt64
    public let platform: AmpliconPlatform
    /// FASTQ copies named by unit index: one file of single reads, or R1 and R2 (L2's minimap2 reads these).
    public let relabelledReads: [URL]
    /// The sequences clustered, named by unit index. Single reads start as their relabelled copy, and the merge stage
    /// writes it for pairs.
    public var clusteringCopy: URL?
    /// The group of each unit, -1 while unassigned.
    public var groupOfUnit: [Int32]
    /// The name of each group: a centroid label or a BED amplicon name.
    public var groupNames: [String]
    /// Centroids found so far, named by group name, for the next assignment.
    public var centroids: URL?
    /// Units the last assignment left, named by unit index.
    public var unassignedCopy: URL?
    /// The centroid files of each rescue round, in order, with the first group each round added.
    public var rescueRounds: [AmpliconRescueRound] = []
    /// Groups a later stage folded into another, by group index.
    public var foldedInto: [Int32: Int32] = [:]
    /// Every tool run, for the record.
    public var toolSteps: [AmpliconToolStep] = []
    /// Lines for the record, such as rescue counts.
    public var notes: [String: String] = [:]
    /// The share of its centroid each unit's best vsearch hit covered (`tcov`), -1 for a unit no hit placed (R-BIO-4
    /// item 4). Four bytes a unit.
    public var hitTargetCover: [Float]
    /// Units whose best `ids` tied on centroids of two or more groups, with those groups in hit order (R-BIO-4 item 5).
    /// Sparse: about one unit in a thousand on SRR42166022.
    public var tiedGroups: [Int: [Int32]] = [:]
    /// Groups the span pool sent to `unassigned`.
    public var pooledGroups: Set<Int32> = []
    /// Lines a stage asks the run to report as info events, such as the pool rescue's when its rounds did not settle.
    public var messages: [String] = []

    private let keys: [UInt64]

    public init(table: AmpliconUnitTable, seed: UInt64, platform: AmpliconPlatform, relabelledReads: [URL],
                clusteringCopy: URL?) {
        self.table = table
        self.seed = seed
        self.platform = platform
        self.relabelledReads = relabelledReads
        self.clusteringCopy = clusteringCopy
        self.groupOfUnit = Array(repeating: -1, count: table.count)
        self.hitTargetCover = Array(repeating: -1, count: table.count)
        self.groupNames = []
        self.keys = table.keys(seed: seed)
    }

    /// The `amplicon-unit-key-v1` key of a unit.
    public func key(ofUnit unit: Int) -> UInt64 { keys[unit] }

    /// Every key, by unit index.
    public var allKeys: [UInt64] { keys }

    /// Adds a group and returns its index.
    public mutating func addGroup(named name: String) -> Int32 {
        groupNames.append(name)
        return Int32(groupNames.count - 1)
    }

    /// Units with a group.
    public var assignedCount: Int { groupOfUnit.reduce(0) { $0 + ($1 >= 0 ? 1 : 0) } }
}

/// One rescue round's centroids.
public struct AmpliconRescueRound: Sendable, Equatable {
    public let round: Int
    public let centroids: URL
    public let firstGroup: Int32
    public let groupCount: Int
}

/// One stage of binning (plan, Stages): merge pairs, discover, assign, rescue, fold and centroid merge for the de novo
/// route, and L2's one primer BED stage in place of discover through centroid merge.
public protocol AmpliconBinningStage: Sendable {
    /// The name the progress and stage-end events show.
    var name: String { get }
    /// An off stage is skipped and leaves the state as it was.
    var isEnabled: Bool { get }
    func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws
}

/// Parses what vsearch writes.
public enum AmpliconVsearchOutput {
    /// A label without its `;size=N` annotation.
    public static func label<S: StringProtocol>(_ text: S) -> String {
        if let range = text.range(of: ";size=") { return String(text[..<range.lowerBound]) }
        return String(text)
    }

    /// `--userout` lines of `query+target`, the query a unit index.
    public static func parseHits(_ text: String) -> [(unit: Int, target: String)] {
        var hits: [(unit: Int, target: String)] = []
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            guard fields.count >= 2, let unit = Int(label(fields[0])) else { continue }
            hits.append((unit, label(fields[1])))
        }
        return hits
    }

    /// One `--userout` line of `query+target+ids+tcov`, the query a unit index. `ids` counts matching columns and vsearch
    /// writes `tcov` in percent, returned as a share.
    public static func parseScoredHit<S: StringProtocol>(_ line: S) -> (unit: Int, target: String, ids: Int, targetCover: Double)? {
        let fields = line.split(separator: "\t")
        guard fields.count >= 4, let unit = Int(label(fields[0])), let ids = Int(fields[2]),
              let cover = Double(fields[3]) else { return nil }
        return (unit, label(fields[1]), ids, cover / 100)
    }

    /// The best hits of one unit: the groups at its highest `ids`, in hit order without repeats, and the share of its
    /// centroid the first of them covered. Nil when no target has a group.
    public static func best(_ hits: [(target: String, ids: Int, targetCover: Double)],
                            groupIndex: [String: Int32]) -> (groups: [Int32], targetCover: Double)? {
        var top = Int.min, groups: [Int32] = [], cover = 0.0
        for hit in hits {
            guard let group = groupIndex[hit.target] else { continue }
            if hit.ids > top {
                top = hit.ids
                groups = [group]
                cover = hit.targetCover
            } else if hit.ids == top, !groups.contains(group) {
                groups.append(group)
            }
        }
        return groups.isEmpty ? nil : (groups, cover)
    }

    /// `--userout` lines of `query+target` where both are labels.
    public static func parsePairs(_ text: String) -> [(query: String, target: String)] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t")
            return fields.count >= 2 ? (label(fields[0]), label(fields[1])) : nil
        }
    }
}

/// Reads and writes the FASTA and FASTQ scratch files of the stages.
enum AmpliconSequenceFile {
    /// Calls `body` with the label and sequence of each record of a FASTA or FASTQ file.
    static func forEach(_ url: URL, _ body: (String, [UInt8]) throws -> Void) throws {
        let reader = try FASTQLineSource(url: url)
        var label: String?
        var sequence: [UInt8] = []
        var lines = 0
        while let line = try reader.next() {
            // Once in every 262,144 lines, so a cancel is seen in seconds in a file of gigabytes (review L1, SF2).
            lines &+= 1
            if lines & 0x3FFFF == 0 { try Task.checkCancellation() }
            guard let first = line.first else { continue }
            if first == UInt8(ascii: ">") {
                if let label { try body(label, sequence) }
                label = String(decoding: line.dropFirst(), as: UTF8.self)
                sequence = []
            } else if first == UInt8(ascii: "@"), label == nil || !sequence.isEmpty {
                if let label { try body(label, sequence) }
                label = String(decoding: line.dropFirst(), as: UTF8.self)
                sequence = try reader.next() ?? []
                _ = try reader.next()
                _ = try reader.next()
                try body(label ?? "", sequence)
                label = nil
                sequence = []
            } else {
                sequence.append(contentsOf: line)
            }
        }
        if let label { try body(label, sequence) }
    }

    /// Records of a small file, label and sequence.
    static func read(_ url: URL) throws -> [(label: String, sequence: [UInt8])] {
        var records: [(label: String, sequence: [UInt8])] = []
        try forEach(url) { records.append(($0, $1)) }
        return records
    }

    /// Writes FASTA records.
    static func writeFASTA(_ records: [(label: String, sequence: [UInt8])], to url: URL) throws {
        let writer = try AmpliconByteWriter(url: url)
        for record in records { try writer.fasta(record.label, record.sequence) }
        try writer.close()
    }

    /// The number of records of a FASTA file, 0 when it is missing.
    static func count(_ url: URL) -> Int {
        var count = 0
        try? forEach(url) { _, _ in count += 1 }
        return count
    }
}

/// A buffered byte writer.
final class AmpliconByteWriter {
    private let handle: FileHandle
    private var buffer: [UInt8] = []

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    func append(_ bytes: [UInt8]) throws {
        buffer.append(contentsOf: bytes)
        if buffer.count >= 1 << 20 { try flush() }
    }

    func fasta(_ label: String, _ sequence: [UInt8]) throws {
        buffer.append(UInt8(ascii: ">"))
        buffer.append(contentsOf: label.utf8)
        buffer.append(0x0A)
        buffer.append(contentsOf: sequence)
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

/// Plain-file line reader for the scratch files, which the stages write plain. It holds one chunk and the line it is
/// in, never the file (AmpliconReaderMemoryConformanceTests).
final class FASTQLineSource {
    private let handle: FileHandle
    private var buffer: [UInt8] = []
    private var position = 0
    private var atEnd = false

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
    }

    deinit { try? handle.close() }

    func next() throws -> [UInt8]? {
        while true {
            if let newline = buffer[position...].firstIndex(of: 0x0A) {
                var line = Array(buffer[position..<newline])
                position = newline + 1
                if line.last == 0x0D { line.removeLast() }
                return line
            }
            if atEnd {
                guard position < buffer.count else { return nil }
                let line = Array(buffer[position...])
                position = buffer.count
                return line
            }
            buffer.removeFirst(position)
            position = 0
            // The chunk's Data goes to an autorelease pool, which nothing drains until a stage returns, so without this
            // pool every chunk of the file stayed in memory (8.6 GB at 7 M pairs, SCR D1 section 2).
            let read = try autoreleasepool { () throws -> Int in
                let chunk = try handle.read(upToCount: Self.chunkBytes) ?? Data()
                buffer.append(contentsOf: chunk)
                return chunk.count
            }
            if read == 0 { atEnd = true }
        }
    }

    /// The bytes of one read of the file.
    static let chunkBytes = 1 << 20
}

/// The peak resident memory of this process and of the tools it ran, for the stage-end events only.
enum AmpliconResourceUsage {
    static func peakRSSBytes() -> Int64 {
        var own = rusage()
        var children = rusage()
        getrusage(RUSAGE_SELF, &own)
        getrusage(RUSAGE_CHILDREN, &children)
        // macOS reports bytes.
        return max(Int64(own.ru_maxrss), Int64(children.ru_maxrss))
    }
}
