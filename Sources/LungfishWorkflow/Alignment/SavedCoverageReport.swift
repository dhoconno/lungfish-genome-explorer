import CryptoKit
import Foundation
import LungfishCore
import LungfishIO

/// A small index for browsing registered generations without decoding all intervals.
package struct SavedCoverageReport: Codable, Sendable {
    package let name: String
    package let source: String
    package let digest: String

    /// Preserve the requested scope, even for a one-contig mapping where the
    /// original resolved spans alone cannot distinguish all three choices.
    package struct Settings: Codable, Sendable, Equatable {
        package let criteria: CoverageCriteria
        package let reference: String?
        package let start: Int?
        package let end: Int?

        package init(criteria: CoverageCriteria, reference: String?, start: Int?, end: Int?) throws {
            guard reference?.trimmingCharacters(in: .whitespacesAndNewlines) != "",
                  (start == nil) == (end == nil) else { throw CoverageError.invalidSpan }
            if let start, let end {
                guard reference != nil, start > 0, end >= start else { throw CoverageError.invalidSpan }
            }
            self.criteria = criteria
            self.reference = reference
            self.start = start
            self.end = end
        }

        package init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let c = try values.decode(CoverageCriteria.self, forKey: .criteria)
            try self.init(
                criteria: CoverageCriteria(low: c.low, high: c.high, separateZero: c.separateZero,
                                           lowLength: c.lowLength, highLength: c.highLength, zeroLength: c.zeroLength),
                reference: values.decodeIfPresent(String.self, forKey: .reference),
                start: values.decodeIfPresent(Int.self, forKey: .start),
                end: values.decodeIfPresent(Int.self, forKey: .end)
            )
        }

        package var scope: String {
            guard let reference else { return "All references" }
            guard let start, let end else { return "Entire reference \(reference)" }
            return "\(reference):\(start)-\(end)"
        }
    }

    package let settings: Settings?

    package init(name: String, source: String, digest: String, settings: Settings? = nil) {
        self.name = name
        self.source = source
        self.digest = digest
        self.settings = settings
    }

    package struct Entry: Sendable, Identifiable {
        package let id: String
        package let source: String
        package let title: String
        package let reusable: SavedCoverageReport?
        package let criteria: String
        package let intervals: URL
        package let breadth: URL
        package let isCurrent: Bool
        package let alignment: AlignmentEvidenceFileIdentity?
        package let intervalSHA256: String?
        package let breadthSHA256: String?

        package func stillCurrent() -> Bool {
            guard isCurrent, let alignment else { return false }
            return (try? AlignmentEvidenceFileIdentity.current(of: URL(fileURLWithPath: alignment.path))) == alignment
        }
    }

    private static func member(_ name: String, generation: String, in bundle: URL) throws -> URL {
        guard generation.hasPrefix("coverage-"), UUID(uuidString: String(generation.dropFirst(9))) != nil else {
            throw CoverageError.invalidSpan
        }
        let path = "annotations/\(generation)/\(name)"
        let url = try BundleManifest.validatedBundleMemberURL(for: path, in: bundle)
        guard url.resolvingSymlinksInPath().path == bundle.resolvingSymlinksInPath().appendingPathComponent(path).path else {
            throw CocoaError(.fileReadNoPermission)
        }
        return url
    }

    package static func open(generation: String, in bundle: URL, expectedDigest: String? = nil) throws -> Self {
        let url = try member("summary.json", generation: generation, in: bundle)
        let bytes = try Data(contentsOf: url)
        if let expectedDigest {
            let actual = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard actual == expectedDigest else { throw CocoaError(.fileReadCorruptFile) }
        }
        return try JSONDecoder().decode(Self.self, from: bytes)
    }

    package func matches(track: String, alignment: URL) throws -> Bool {
        guard track == source else { return false }
        return try ProvenanceFileHasher.sha256(of: alignment, cancellationCheck: { try Task.checkCancellation() }) == digest
    }

    package struct Catalog: Sendable {
        package var entries = [Entry]()
        package var unavailable = [String]()
    }

    @concurrent package static func browse(in bundle: URL) async throws -> Catalog {
        let manifest = try BundleManifest.load(from: bundle)
        let reference = try await ReferenceBundle(url: bundle)
        let groups = Dictionary(grouping: manifest.annotations) { ($0.path as NSString).deletingLastPathComponent }
        var result = Catalog()
        var hashes = [String: String]()
        var identities = [String: AlignmentEvidenceFileIdentity]()
        for key in groups.keys.sorted() where key.hasPrefix("annotations/coverage-") {
            try Task.checkCancellation()
            let generation = String(key.dropFirst("annotations/".count))
            do {
                let directory = try member("summary.json", generation: generation, in: bundle).deletingLastPathComponent()
                let provenance = ProvenanceRecorder.loadEnvelope(from: directory)
                func recordedDigest(_ name: String) -> String? {
                    provenance?.outputs.first { ($0.path as NSString).lastPathComponent == name }?.checksumSHA256
                }
                let checksum = recordedDigest("summary.json")
                let info = try open(generation: generation, in: bundle, expectedDigest: checksum)
                let verified = checksum != nil && groups[key, default: []].allSatisfy { $0.source == info.source }
                if verified, hashes[info.source] == nil, let track = reference.alignmentTrack(id: info.source),
                   let path = try? reference.resolveAlignmentPath(track) {
                    let file = URL(fileURLWithPath: path)
                    if let before = try? AlignmentEvidenceFileIdentity.current(of: file),
                       let hash = try? ProvenanceFileHasher.sha256(of: file, cancellationCheck: { try Task.checkCancellation() }),
                       (try? AlignmentEvidenceFileIdentity.current(of: file)) == before {
                        hashes[info.source] = hash
                        identities[info.source] = before
                    }
                }
                try Task.checkCancellation()
                var descriptions = groups[key, default: []].compactMap(\.description)
                if verified, let settings = info.settings { descriptions.insert(settings.scope, at: 0) }
                result.entries.append(Entry(
                    id: generation, source: info.source, title: info.name + " · " + info.source,
                    reusable: verified && info.settings != nil ? info : nil,
                    criteria: descriptions.joined(separator: "\n"),
                    intervals: try member("intervals.tsv", generation: generation, in: bundle),
                    breadth: try member("breadth.tsv", generation: generation, in: bundle),
                    isCurrent: verified && hashes[info.source] == info.digest && recordedDigest("intervals.tsv") != nil,
                    alignment: identities[info.source], intervalSHA256: recordedDigest("intervals.tsv"),
                    breadthSHA256: recordedDigest("breadth.tsv")
                ))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let title = groups[key]?.first?.name ?? generation
                result.unavailable.append("\(title) — \(error.localizedDescription)")
            }
        }
        return result
    }
}

extension ReportTable {
    /// Only used for a registered coverage interval table. Columns may have
    /// been renamed or reordered for display but the source never changes.
    package func coveragePosition(row: Int) -> AlignmentCoordinateSelection? {
        guard rows.indices.contains(row), headers.starts(with: ["Reference", "Start", "End"]),
              !rows[row][0].isEmpty, let start = Int(rows[row][1]), start > 0,
              let end = Int(rows[row][2]), end >= start else { return nil }
        return AlignmentCoordinateSelection(contig: rows[row][0], start: start - 1, end: end)
    }

    package func overlappingRow(_ position: AlignmentCoordinateSelection, visible: [Int]) -> Int? {
        visible.first { row in
            guard let interval = coveragePosition(row: row) else { return false }
            return interval.contig == position.contig && interval.start < position.end && interval.end > position.start
        }
    }
}
