import Foundation
import LungfishCore
import LungfishIO

package enum CoverageTrackWriter {
    /// Build the same BED and SQLite pair as sequence annotations. The
    /// caller publishes the generation before making the tracks visible.
    package static func stage(
        intervals: [CoverageInterval], criteria: CoverageCriteria, source: String,
        name: String, id: UUID, in directory: URL
    ) throws -> [AnnotationTrackInfo] {
        var tracks = [AnnotationTrackInfo]()
        let generation = "coverage-\(id.uuidString)"
        for kind in [CoverageInterval.Kind.low, .high, .zero] {
            try Task.checkCancellation()
            let rows = intervals.filter { $0.kind == kind }
            guard !rows.isEmpty else { continue }
            let condition: String
            switch kind {
            case .low:
                condition = "Depth < \(criteria.low ?? 0), minimum \(criteria.lowLength) bp" +
                    (criteria.separateZero ? ", excluding zero" : "")
            case .high: condition = "Depth > \(criteria.high ?? 0), minimum \(criteria.highLength) bp"
            case .zero: condition = "Depth = 0, minimum \(criteria.zeroLength) bp"
            }
            let key = generation + "-" + kind.rawValue
            let bed = directory.appendingPathComponent(key + ".bed")
            let database = directory.appendingPathComponent(key + ".db")
            // The bundle importer treats plain BED4 as a gene. Use LGE's
            // extended BED columns to keep the region type and statistics.
            let text = rows.map { row in
                let stats = "minimum=\(row.minimum);mean=\(row.mean);median=\(row.median);maximum=\(row.maximum)"
                return row.bed + "\t0\t.\t\(row.start)\t\(row.end)\t0,0,0\t1\t\(row.length),\t0,\tcoverage_region\t" + stats
            }.joined(separator: "\n") + "\n"
            _ = try DurableReplace.replace(Data(text.utf8), named: bed.lastPathComponent, in: directory)
            let count = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)
            guard count == rows.count else { throw CoverageError.badDepth }
            tracks.append(AnnotationTrackInfo(
                id: key, name: "\(name) · \(kind.rawValue)", description: condition,
                path: "annotations/\(generation)/\(bed.lastPathComponent)",
                databasePath: "annotations/\(generation)/\(database.lastPathComponent)",
                annotationType: .custom, featureCount: count, source: source, version: LungfishAppVersion.short
            ))
        }
        return tracks
    }
}
