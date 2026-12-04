// SalmonIndexCache+Uses.swift - Uses, removal, the stage sweep and the stage hold (Phase 5.1 lane RS-INDEX)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import Foundation
import LungfishCore
import Synchronization

extension SalmonIndexCache {
    public static let usesFolderName = "uses"
    static let resultRecordName = ProvenanceRecorder.provenanceFilename

    /// One use of an index: the result folder that names it and the sha256 of that folder's record when the use was made.
    public struct Use: Codable, Sendable, Equatable {
        public var schemaVersion: Int
        public var resultPath: String
        public var recordSHA256: String
    }

    /// Records that `resultFolder` used the index, as `uses/<sha256 of the result path>.json`. The file is written once
    /// and never rewritten, so a later call for the same result returns it as it is.
    @discardableResult
    public func recordUse(of outcome: SalmonIndexOutcome, resultFolder: URL) throws -> URL {
        let uses = outcome.url.appendingPathComponent(Self.usesFolderName, isDirectory: true)
        let path = resultFolder.standardizedFileURL.path
        let name = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined() + ".json"
        let url = uses.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        try FileManager.default.createDirectory(at: uses, withIntermediateDirectories: true)
        let record = try ProvenanceFileHasher.sha256(of: resultFolder.appendingPathComponent(Self.resultRecordName))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try DurableReplace.replace(
            try encoder.encode(Use(schemaVersion: 1, resultPath: path, recordSHA256: record)), named: name, in: uses)
        return url
    }

    /// The warning of a result that is written when only its use of the index could not be recorded. The use holds the sha256
    /// of the result's written record, so it can only come after the result (SALMON-INDEX-USE-WRITE-THROWS-AFTER-RESULT).
    static func unrecordedUseWords(of indexURL: URL, error: Error) -> String {
        "The result was written, but Lungfish could not record its use of the salmon index in \(indexURL.path) "
            + "(\(error.localizedDescription)). An index cleanup may not see this result, so keep that index while the result needs it."
    }

    /// The result paths of the uses that hold the index: the result folder is there and its record names every hash. Each use
    /// file that cannot be read or decoded follows, by its own path, since the result it names may still need the index.
    public func liveUses(of url: URL, hashes: SalmonIndexHashes) -> [String] {
        let uses = classifiedUses(of: url, hashes: hashes)
        return uses.live + uses.damaged
    }

    /// Each use of the index by what its result path holds. `live` is a use whose record names every hash, and a use whose
    /// record names other hashes is dead and listed in neither. `unseen` is a use whose record is not at its path, since
    /// the result was moved, renamed or deleted: it is not found, which is not the same as dead (RNASEQ-USES-KEYED-BY-PATH).
    /// `damaged` is a use file that cannot be read or decoded, listed by its own path: the result it names is not known, so
    /// it holds the index as a live use does (SALMON-INDEX-DAMAGED-USE-FILE-COUNTS-DEAD).
    func classifiedUses(of url: URL, hashes: SalmonIndexHashes) -> (live: [String], unseen: [String], damaged: [String]) {
        let uses = url.appendingPathComponent(Self.usesFolderName, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: uses.path)) ?? []
        var live: [String] = []
        var unseen: [String] = []
        var damaged: [String] = []
        for name in names.sorted() where name.hasSuffix(".json") {
            let file = uses.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: file), let use = try? JSONDecoder().decode(Use.self, from: data) else {
                damaged.append(file.path)
                continue
            }
            let record = URL(fileURLWithPath: use.resultPath).appendingPathComponent(Self.resultRecordName)
            guard let text = try? String(contentsOf: record, encoding: .utf8) else {
                unseen.append(use.resultPath)
                continue
            }
            // A key with no decoy pair is an older no-decoys index. A result made through it names no pair and keeps naming none,
            // so a record that names one is a result of another index of the set, which shares the first two hashes. Comparing
            // the pair of `info.json` instead would drop the older results from the live uses (SALMON-INDEX-OLD-NODECOY-TWO-HASHES).
            let namesPair = hashes.decoySeqHash == nil
                && ["\"index_decoy_seq_hash\"", "\"indexDecoySeqHash\""].contains(where: text.contains)
            if hashes.all.allSatisfy(text.contains), !namesPair { live.append(use.resultPath) }
        }
        return (live, unseen, damaged)
    }

    /// Removes the index of `key`, then its set's folder when nothing else is in it. A use that holds the index refuses the
    /// removal in words that name each result, and so does a use file that cannot be read, in words that name each file, and
    /// a confirmation does not lift either. A use whose result is not at its path refuses it in words that name each path,
    /// unless `unseenUsesConfirmed` says that the person has confirmed that the index may go.
    public func remove(_ key: SalmonIndexKey, unseenUsesConfirmed: Bool = false) throws {
        let url = folder(for: key)
        guard FileManager.default.fileExists(atPath: url.path) else { throw SalmonIndexError.notFound(path: url.path) }
        let outcome = try settled(url, key: key)
        let (live, unseen, damaged) = classifiedUses(of: url, hashes: outcome.hashes)
        guard live.isEmpty else { throw SalmonIndexError.inUse(index: url.path, results: live) }
        guard damaged.isEmpty else { throw SalmonIndexError.invalidRequest(Self.damagedUsesWords(index: url.path, files: damaged)) }
        guard unseen.isEmpty || unseenUsesConfirmed else {
            throw SalmonIndexError.invalidRequest(Self.unseenUsesWords(index: url.path, results: unseen))
        }
        try FileManager.default.removeItem(at: url)
        rmdir(url.deletingLastPathComponent().path)
    }

    static func damagedUsesWords(index: String, files: [String]) -> String {
        let count = files.count == 1 ? "a use file in it could not be read" : "\(files.count) use files in it could not be read"
        return "The index at \(index) stays, because \(count): \(files.joined(separator: ", ")). A result that used the index may "
            + "still need it, and Lungfish cannot tell which. Delete \(files.count == 1 ? "that file" : "those files") once you "
            + "know that no result needs the index, then remove it again."
    }

    static func unseenUsesWords(index: String, results: [String]) -> String {
        let count = results.count == 1 ? "a result that used it is not at its path" : "\(results.count) results that used it are not at their paths"
        return "The index at \(index) stays, because \(count): \(results.joined(separator: ", ")). A result that is not there was "
            + "moved, renamed or deleted, and a moved project is not seen, so the index may still be in use. Put each result "
            + "back at its path, or confirm that the index may go."
    }

    /// Removes each `.salmon-*.creating-<UUID>` folder under every set's folder whose flock no running build holds, and
    /// nothing else.
    func removeAbandonedStages() {
        let sets = (try? FileManager.default.contentsOfDirectory(atPath: cacheFolder.path)) ?? []
        for set in sets where !set.hasPrefix(".") {
            let folder = cacheFolder.appendingPathComponent(set, isDirectory: true)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasPrefix(".salmon-") && name.contains(".creating-") {
                let stage = folder.appendingPathComponent(name, isDirectory: true)
                let descriptor = open(stage.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
                guard descriptor >= 0 else { continue }
                defer { close(descriptor) }
                guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { continue }
                try? FileManager.default.removeItem(at: stage)
            }
        }
    }
}

/// A build's stage `.<key folder>.creating-<UUID>` and the exclusive flock that marks it as held while the build runs, on
/// the pattern of ``ReferenceSetStageHold``.
final class SalmonIndexStageHold: Sendable {
    let url: URL
    private let descriptor: Mutex<Int32>

    private init(url: URL, descriptor: Int32) {
        self.url = url
        self.descriptor = Mutex(descriptor)
    }

    /// `lock` takes the exclusive flock on a stage's descriptor and answers 0 when it holds it. A test passes one that fails.
    static func make(
        in folder: URL, name: String, lock: (Int32) -> Int32 = { flock($0, LOCK_EX | LOCK_NB) }
    ) throws -> SalmonIndexStageHold {
        // A sweep of another build can take a stage between its mkdir and its flock, so a lost stage is made again.
        var cause: Int32 = 0
        for _ in 0..<3 {
            let url = folder.appendingPathComponent(".\(name).creating-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            if descriptor >= 0, lock(descriptor) == 0 {
                return SalmonIndexStageHold(url: url, descriptor: descriptor)
            }
            cause = errno
            if descriptor >= 0 { close(descriptor) }
            // A lock that fails for any reason leaves a stage that nothing sweeps, since the sweep takes the same lock.
            try? FileManager.default.removeItem(at: url)
        }
        throw SalmonIndexError.invalidRequest(ReferenceSetStageHold.lockFailedWords(in: folder, errno: cause))
    }

    func release() {
        descriptor.withLock { descriptor in
            guard descriptor >= 0 else { return }
            close(descriptor)
            descriptor = -1
        }
    }

    deinit { release() }
}

/// The names of a FASTA's records, each header up to its first space, tab or carriage return, read chunk by chunk.
struct FASTAHeaderNames {
    private var header: [UInt8]?
    private var atLineStart = true
    private var names: [String] = []

    mutating func feed(_ chunk: Data) {
        chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var index = 0
            while index < raw.count {
                let end = memchr(base + index, 0x0A, raw.count - index).map { base.distance(to: UnsafeRawPointer($0)) }
                if header != nil {
                    header?.append(contentsOf: raw[index..<(end ?? raw.count)])
                    if let end {
                        finishHeader()
                        index = end + 1
                        atLineStart = true
                    } else {
                        index = raw.count
                    }
                } else if atLineStart, raw[index] == 0x3E {
                    header = []
                    atLineStart = false
                    index += 1
                } else if let end {
                    index = end + 1
                    atLineStart = true
                } else {
                    index = raw.count
                    atLineStart = false
                }
            }
        }
    }

    mutating func finish() -> [String] {
        finishHeader()
        return names
    }

    private mutating func finishHeader() {
        guard let bytes = header else { return }
        header = nil
        let name = bytes.prefix { $0 != 0x20 && $0 != 0x09 && $0 != 0x0D }
        if !name.isEmpty { names.append(String(decoding: name, as: UTF8.self)) }
    }
}
