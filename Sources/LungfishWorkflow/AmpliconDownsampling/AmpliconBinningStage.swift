// AmpliconBinningStage.swift - The binner protocol and the state the primer BED stage fills
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// One tool run, as the record lists it.
public struct AmpliconToolStep: Sendable, Equatable {
    /// The executable name, such as `minimap2`.
    public let toolName: String
    /// The version the step ran with, nil when the tool did not say.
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

/// What every stage sees: the scratch folder and the thread count.
public struct AmpliconStageContext: Sendable {
    public let scratch: URL
    public let threads: Int

    public init(scratch: URL, threads: Int) {
        self.scratch = scratch
        self.threads = threads
    }
}

/// The state a stage fills (plan, Stages): the group of each unit, the group names and the tool steps.
public struct AmpliconBinningState: Sendable {
    /// The unit pass result. Unit `i` is the `i`th unit of the input.
    public let table: AmpliconUnitTable
    public let seed: UInt64
    public let platform: AmpliconPlatform
    /// FASTQ copies named by unit index: one file of single reads, or R1 and R2, which minimap2 reads.
    public let relabelledReads: [URL]
    /// The group of each unit, -1 while unassigned.
    public var groupOfUnit: [Int32]
    /// The name of each group, a BED amplicon name.
    public var groupNames: [String]
    /// Every tool run, for the record.
    public var toolSteps: [AmpliconToolStep] = []
    /// Lines for the record, such as the fragment class counts.
    public var notes: [String: String] = [:]

    private let keys: [UInt64]

    public init(table: AmpliconUnitTable, seed: UInt64, platform: AmpliconPlatform, relabelledReads: [URL]) {
        self.table = table
        self.seed = seed
        self.platform = platform
        self.relabelledReads = relabelledReads
        self.groupOfUnit = Array(repeating: -1, count: table.count)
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

/// One stage of binning. The product has one, ``AmpliconPrimerBEDStage``, and a test passes a stand-in.
public protocol AmpliconBinningStage: Sendable {
    /// The name the progress and stage-end events show.
    var name: String { get }
    /// An off stage is skipped and leaves the state as it was.
    var isEnabled: Bool { get }
    func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws
}

/// A buffered byte writer, for the `--assignments-out` table.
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
