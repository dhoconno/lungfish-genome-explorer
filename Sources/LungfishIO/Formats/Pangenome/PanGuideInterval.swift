// SPDX-License-Identifier: MIT

import Darwin
import Foundation

/// Approximate correspondence between a source interval and an external
/// coordinate system. A guide never acquires path or sample membership.
package struct PanGuideInterval: Sendable {
    package struct Location: Sendable {
        package let chromosome: String
        package let range: ClosedRange<Int>
        package let reverse: Bool
    }
    package let name: String
    package let location: Location?
}

extension PanGBZ {
    /// Per-track sidecar under Analyses, independent of the imported archive.
    /// All input ranges are zero-based and half-open. Return nil for no guide,
    /// or a guide with no location if the requested base lacks a placement.
    package func guideInterval(in project: URL, track: Track, position: Int) throws -> PanGuideInterval? {
        try Task.checkCancellation()
        guard project.isFileURL, project.pathExtension == "lungfish",
              byTrack[track] != nil, position >= track.first, position <= track.last else { return nil }
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
        var dir = Darwin.open(project.path, flags)
        guard dir >= 0 else { return nil }
        defer { Darwin.close(dir) }
        for component in ["Analyses", "Coordinate guides", index.digest] {
            let child = Darwin.openat(dir, component, flags)
            guard child >= 0 else { return nil }
            Darwin.close(dir)
            dir = child
        }
        let key = PanCohort.hash(Data((track.reference + "\t" + track.contig).utf8))
        let fd = Darwin.openat(dir, key + ".json", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw PanError("Cannot open the coordinate guide.") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var st = stat()
        let limit = 4 << 20
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size > 0,
              st.st_size <= limit, let data = try file.read(upToCount: limit + 1),
              data.count == st.st_size else { throw PanError("Invalid coordinate guide file.") }
        return try decodeGuide(data, track: track, position: position)
    }

    private struct Guide: Decodable {
        struct Slice: Decodable {
            let start, end: Int
            let chromosome: String
            let low, high: Int
            let reverse: Bool
        }
        let version: Int
        let name, graphSHA256, guideSHA256, reference, contig: String
        let intervals: [Slice]
    }

    private func decodeGuide(_ data: Data, track: Track, position: Int) throws -> PanGuideInterval {
        func valid(_ label: String) -> Bool {
            !label.isEmpty && label.utf8.count <= 128 && !label.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
            }
        }
        let doc = try JSONDecoder().decode(Guide.self, from: data)
        guard doc.version == 1, doc.graphSHA256 == index.digest,
              doc.guideSHA256.count == 64, doc.guideSHA256.allSatisfy(\.isHexDigit),
              doc.reference == track.reference, doc.contig == track.contig,
              valid(doc.name), doc.intervals.count <= 40_000,
              let parts = byTrack[track] else { throw PanError("Coordinate guide does not match this graph.") }
        var previous = track.first - 1
        var match: PanGuideInterval.Location?
        var fragment = 0
        for (i, row) in doc.intervals.enumerated() {
            if i & 255 == 0 { try Task.checkCancellation() }
            while fragment < parts.count && parts[fragment].end <= row.start { fragment += 1 }
            guard row.start >= previous, row.end > row.start, row.end <= track.last,
                  fragment < parts.count, graph.paths[parts[fragment].path].start <= row.start,
                  row.end <= parts[fragment].end, row.low >= 0, row.high > row.low, row.high < Int.max / 2,
                  valid(row.chromosome) else { throw PanError("Invalid or overlapping coordinate guide intervals.") }
            previous = row.end
            if position > row.start && position <= row.end {
                match = .init(chromosome: row.chromosome, range: (row.low + 1)...row.high, reverse: row.reverse)
            }
        }
        return PanGuideInterval(name: doc.name, location: match)
    }
}
