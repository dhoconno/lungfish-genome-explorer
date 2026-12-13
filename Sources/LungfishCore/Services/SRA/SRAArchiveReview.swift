import Foundation

/// An append-only human annotation. Never used as an archive value or as
/// a parameter for a downstream analysis.
package struct SRAArchiveReview: Codable, Sendable, Identifiable {
    package var id = UUID()
    package var date = Date()
    package let run: String
    package let experiment: String?
    package let snapshot: UUID
    package let author: String
    package let note: String
    package let correction: String

    package init(run: String, experiment: String?, snapshot: UUID, author: String, note: String, correction: String) {
        self.run = run
        self.experiment = experiment
        self.snapshot = snapshot
        self.author = author
        self.note = note
        self.correction = correction
    }

    package func save(in bundle: URL) throws {
        let folder = try SRAArchive.checked("Archive/reviews", in: bundle)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Publish a new immutable entry. A repeat save or an ID collision
        // must never turn into an edit to another review.
        let stage = ".review-\(UUID().uuidString)"
        let file = folder.appendingPathComponent(stage)
        _ = try DurableReplace.replace(JSONEncoder().encode(self), named: stage, in: folder)
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try PortableRename.exclusive(file, to: folder.appendingPathComponent(id.uuidString + ".json"))
    }

    package static func load(in bundle: URL, run: String, experiment: String?) throws -> [Self] {
        let folder = try SRAArchive.checked("Archive/reviews", in: bundle)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { !$0.hasPrefix(".") && $0.hasSuffix(".json") }
            .map { name in
                let url = try SRAArchive.checked("Archive/reviews/\(name)", in: bundle)
                let review = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
                guard name == review.id.uuidString + ".json" else { throw CocoaError(.fileReadCorruptFile) }
                return review
            }
            .filter { $0.run == run && $0.experiment == experiment }
            .sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
    }
}
