// SPDX-License-Identifier: MIT
import CryptoKit
import Darwin
import Foundation
import Synchronization

/// Retain the compressed graph. Checkpoints map absolute reference coordinates
/// to GBWT visits without expanding the complete collection of haplotypes.
package final class PanGBZ: Sendable {
    package struct Track: Hashable, Sendable {
        package let reference: String
        package let contig: String
        package let first: Int
        package let last: Int
    }

    package struct Window: Sendable {
        package let graph: GFAGraph
        package let pathIndex: Int
        package let first: Int
        package let scope: String
    }

    /// Each checkpoint stores a 0-based absolute base, oriented handle and offset.
    struct Fragment: Codable, Sendable {
        let path: Int
        let end: Int
        let markers: Data
        var count: Int { markers.count / 24 }

        func marker(_ i: Int) throws -> (base: Int, visit: GBZPosition) {
            guard i >= 0, i < count else { throw PanError("Invalid GBZ checkpoint.") }
            return try markers.withUnsafeBytes { data in
                func word(_ j: Int) throws -> Int {
                    let x = data.loadUnaligned(fromByteOffset: i * 24 + j * 8, as: UInt64.self).littleEndian
                    guard x <= UInt64(Int.max / 2) else { throw PanError("Invalid GBZ checkpoint field.") }
                    return Int(x)
                }
                return try (word(0), GBZPosition(handle: word(1), offset: word(2)))
            }
        }

        func lookup(_ base: Int) throws -> (base: Int, visit: GBZPosition) {
            var low = 0, high = count
            while low + 1 < high {
                let mid = (low + high) / 2
                if try marker(mid).base <= base { low = mid } else { high = mid }
            }
            return try marker(low)
        }
    }

    struct Index: Codable, Sendable {
        let size: Int
        let digest: String
        let pages: [Data]
        let fragments: [Fragment]
    }

    let file: FileHandle
    let index: Index
    package let graph: GBZGraph
    package let tracks: [Track]
    package let suggestedTrack: Track
    package let suggestedPosition: Int
    let byTrack: [Track: [Fragment]]

    init(file: FileHandle, index: Index, opened: GBZGraph? = nil) throws {
        var st = stat()
        guard fstat(file.fileDescriptor, &st) == 0, st.st_size == index.size, index.size > 0,
              index.size <= 256 << 30, index.pages.count == 1 + (index.size - 1) / (1 << 20),
              index.pages.allSatisfy({ $0.count == 32 }), index.digest.count == 64,
              index.digest.allSatisfy(\.isHexDigit), !index.fragments.isEmpty else {
            throw PanError("The GBZ index does not match the file. Reimport the archive.")
        }
        let graph = try opened ?? GBZGraph(file: file, pages: index.pages)
        guard graph.hasSamples else { throw PanError("This GBZ needs a supported GBWT document sample index.") }
        self.graph = graph
        self.file = file
        self.index = index
        struct Key: Hashable {
            let sample: String
            let phase: Int
            let contig: String
        }
        var groups = [Key: [Fragment]]()
        var phases = [String: Set<Int>]()
        var seen = Set<Int>()
        for fragment in index.fragments {
            try Task.checkCancellation()
            guard graph.paths.indices.contains(fragment.path), seen.insert(fragment.path).inserted,
                  fragment.count > 0, fragment.markers.count % 24 == 0 else { throw PanError("Invalid GBZ path index.") }
            let path = graph.paths[fragment.path]
            guard path.start >= 0, fragment.end > path.start, fragment.end < Int.max / 2 else {
                throw PanError("Invalid GBZ reference coordinates.")
            }
            var previous = path.start - 1
            for i in 0..<fragment.count {
                let (base, visit) = try fragment.marker(i)
                guard base > previous, base < fragment.end, i > 0 || base == path.start,
                      visit.handle >> 1 >= graph.minNodeID, visit.handle >> 1 <= graph.maxNodeID,
                      visit.offset < graph.visitCount else { throw PanError("Invalid GBZ reference checkpoint.") }
                previous = base
            }
            phases[path.sample, default: []].insert(path.phase)
            groups[Key(sample: path.sample, phase: path.phase, contig: path.contig), default: []].append(fragment)
        }
        var map = [Track: [Fragment]]()
        for (key, values) in groups {
            let parts = values.sorted { graph.paths[$0.path].start < graph.paths[$1.path].start }
            guard let first = parts.first, let last = parts.last else { continue }
            let name = phases[key.sample]?.count == 1 ? key.sample : key.sample + "#" + String(key.phase)
            let track = Track(reference: name, contig: key.contig, first: graph.paths[first.path].start + 1, last: last.end)
            guard map[track] == nil else { throw PanError("Ambiguous GBZ reference path name.") }
            for (a, b) in zip(parts, parts.dropFirst()) where a.end > graph.paths[b.path].start {
                throw PanError("Overlapping fragments on \(name) \(key.contig) need distinct haplotype labels.")
            }
            map[track] = parts
        }
        let names = graph.references
        let sorted = map.keys.sorted {
            if $0.reference != $1.reference {
                let a = names.firstIndex(of: $0.reference) ?? Int.max
                let b = names.firstIndex(of: $1.reference) ?? Int.max
                return a == b ? $0.reference < $1.reference : a < b
            }
            return $0.contig.localizedStandardCompare($1.contig) == .orderedAscending
        }
        guard let track = sorted.first, let parts = map[track],
              let longest = parts.max(by: {
                  $0.end - graph.paths[$0.path].start < $1.end - graph.paths[$1.path].start
              }) else { throw PanError("No readable coordinate paths in this GBZ.") }
        self.tracks = sorted
        self.byTrack = map
        suggestedTrack = track
        let start = graph.paths[longest.path].start
        suggestedPosition = start + min(1_000_000, (longest.end - start) / 2 + 1)
    }

    /// Scan named reference and generic paths. Without reference tags use the
    /// first sample as a coordinate anchor without declaring it a reference.
    static func build(_ graph: GBZGraph) throws -> [Fragment] {
        guard graph.hasSamples else { throw PanError("This GBZ needs a supported GBWT document sample index.") }
        let names = Set(graph.references + ["_gbwt_ref"])
        var ids = graph.paths.indices.filter { names.contains(graph.paths[$0].sample) }
        if ids.isEmpty, let sample = graph.paths.first?.sample {
            ids = graph.paths.indices.filter { graph.paths[$0].sample == sample }
        }
        guard !ids.isEmpty else { throw PanError("No named paths in this GBZ.") }
        let paths = ids
        struct Work {
            var result = [Fragment]()
            var error: Error?
            var bytes = 0
            var next = 0
        }
        let queue = Mutex(Work())
        let workers = graph.nodeCount < 500_000 ? 1 : min(4, paths.count)
        let group = DispatchGroup()
        for worker in 0..<workers {
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                do {
                    let reader = try worker == 0 ? graph : graph.cursor()
                    while let id = queue.withLock({ state -> Int? in
                        guard state.next < paths.count, state.error == nil else { return nil }
                        defer { state.next += 1 }
                        return paths[state.next]
                    }) {
                        let fragment = try scan(reader, id) { queue.withLock { $0.error != nil } }
                        try queue.withLock { state in
                            state.bytes += fragment.markers.count
                            guard state.bytes <= 60 << 20 else { throw PanError("This GBZ needs a larger reference index.") }
                            state.result.append(fragment)
                        }
                    }
                } catch { queue.withLock { $0.error = $0.error ?? error } }
            }
        }
        // Keep the owning task alive until all positional readers have stopped.
        while group.wait(timeout: .now() + .milliseconds(40)) == .timedOut {
            if Task.isCancelled { queue.withLock { $0.error = CancellationError() } }
        }
        try Task.checkCancellation()
        return try queue.withLock { state in
            if let error = state.error { throw error }
            return state.result.sorted { $0.path < $1.path }
        }
    }

    static func scan(_ graph: GBZGraph, _ path: Int, cancelled: () -> Bool) throws -> Fragment {
        var current = try graph.start(of: path)
        var base = graph.paths[path].start
        var steps = 0
        var markers = Data()
        while let position = current {
            if steps.isMultiple(of: 512) {
                try Task.checkCancellation()
                if cancelled() { throw CancellationError() }
                guard markers.count < 60 << 20 else { throw PanError("Excessive GBZ path length.") }
                for field in [base, position.handle, position.offset] {
                    withUnsafeBytes(of: UInt64(field).littleEndian) { markers.append(contentsOf: $0) }
                }
            }
            let result = try graph.advance(position)
            guard result.length > 0, result.length < Int.max / 2 - base,
                  steps < min(500_000_000, graph.visitCount) else { throw PanError("Invalid or cyclic GBZ path.") }
            base += result.length
            current = result.next
            steps += 1
        }
        guard steps > 0 else { throw PanError("Empty GBZ reference path.") }
        return Fragment(path: path, end: base, markers: markers)
    }
}
