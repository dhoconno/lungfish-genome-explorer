// SPDX-License-Identifier: MIT
import Foundation

/// Small immutable summary for the viewer. Opening it never parses the GAF or changes the project.
package struct PanReadMappingRecord: Codable, Sendable, Equatable {
    package let schemaVersion: Int
    package let graphSHA256: String
    package let sample: String
    package let preset: String
    package let createdAt: Date
    package let vgVersion: String
    /// Older results do not record whether pairing was requested or usable.
    package enum Pairing: String, Codable, Sendable {
        case singleEnd, pairedInput, singleEndFallback
    }
    package let pairing: Pairing?
    /// When present, alignments.gaf and evidence.tsv contain mapped rows only.
    /// The summary includes this many primary unmapped ends counted during mapping.
    package let omittedUnmapped: Int?
    /// A false value means the complete result exceeded the display index
    /// limits. Older results rely on their saved receipt to identify an index.
    package let pileupIndexed: Bool?
    package let summary: PanReadEvidence.Summary

    package init(schemaVersion: Int = 1, graphSHA256: String, sample: String, preset: String,
                 createdAt: Date, vgVersion: String, summary: PanReadEvidence.Summary, pairing: Pairing? = nil,
                 omittedUnmapped: Int? = nil, pileupIndexed: Bool? = nil) {
        self.schemaVersion = schemaVersion
        self.graphSHA256 = graphSHA256
        self.sample = sample
        self.preset = preset
        self.createdAt = createdAt
        self.vgVersion = vgVersion
        self.summary = summary
        self.pairing = pairing
        self.omittedUnmapped = omittedUnmapped
        self.pileupIndexed = pileupIndexed
    }

    package static func load(from directory: URL) throws -> Self {
        let dir = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard dir.isDirectory == true, dir.isSymbolicLink != true else { throw PanError("Invalid mapping directory.") }
        let file = directory.appendingPathComponent("mapping.json")
        let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              let size = attributes.fileSize, (1...32 << 20).contains(size) else {
            throw PanError("The mapping summary is unreadable or too large.")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(Self.self, from: Data(contentsOf: file))
        let counts = record.summary
        let all = [counts.alignments, counts.secondary, counts.mapped, counts.unmapped, counts.singleAssembly,
                   counts.multipleAssemblies, counts.partial, counts.unresolved, counts.clipped]
        guard record.schemaVersion == 1, ["short", "hifi", "ont"].contains(record.preset),
              record.graphSHA256.utf8.count == 64, record.graphSHA256.allSatisfy(\.isHexDigit),
              !record.sample.isEmpty, !record.vgVersion.isEmpty,
              all.allSatisfy({ (0...Int.max / 8).contains($0) }),
              record.omittedUnmapped == nil || record.omittedUnmapped == counts.unmapped,
              counts.alignments == counts.secondary + counts.mapped + counts.unmapped,
              counts.mapped == counts.singleAssembly + counts.multipleAssemblies + counts.partial + counts.unresolved,
              counts.clipped <= counts.mapped else { throw PanError("Unsupported or inconsistent mapping summary.") }
        var seen: [String: Set<Int>] = [:]
        var remaining = counts.singleAssembly
        for a in counts.assemblies {
            guard !a.sample.isEmpty, (0...Int(UInt32.max)).contains(a.phase),
                  seen[a.sample, default: []].insert(a.phase).inserted,
                  (0...remaining).contains(a.exclusive), (0...counts.multipleAssemblies).contains(a.shared)
            else { throw PanError("Inconsistent counts for an assembly in this result.") }
            remaining -= a.exclusive
        }
        guard remaining == 0 else { throw PanError("Incomplete assembly counts.") }
        return record
    }
}
