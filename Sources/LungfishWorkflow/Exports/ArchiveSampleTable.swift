import CryptoKit
import Foundation
import LungfishCore
import LungfishIO

/// Latest evidence for each import, with a separately labeled prior snapshot
/// when a partial refresh has no description.
/// Each submitted description and each human review has its own row.
/// Never open the sequence payload or materialize a virtual FASTQ here.
package struct ArchiveSampleTable: Sendable {
    package let table: ReportTable
    package let digest: String
    package let inputs: [URL]
    package let bundleCount: Int

    package static func load(imports: URL) throws -> Self {
        guard imports.lastPathComponent == "Imports" else { throw CocoaError(.fileReadNoPermission) }
        return try load(project: imports)
    }

    /// Shared by the offline export and the sample picker. Never descend
    /// into a FASTQ package, follow aliases or inspect a hidden staging area.
    package static func bundles(in project: URL) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let info = try project.resourceValues(forKeys: keys)
        guard info.isDirectory == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
        var folders = [project.standardizedFileURL]
        var result = [URL]()
        while let folder = folders.popLast() {
            try Task.checkCancellation()
            let contents = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
            )
            for url in contents {
                try Task.checkCancellation()
                let values = try url.resourceValues(forKeys: keys)
                guard values.isSymbolicLink != true, values.isDirectory == true else { continue }
                if FASTQBundle.isBundleURL(url) { result.append(url) }
                else { folders.append(url) }
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    package static func load(project: URL) throws -> Self {
        let directory = project.standardizedFileURL
        let files = try bundles(in: directory)
        let headers = ["Bundle", "Run", "Experiment", "Sample", "Study", "BioProject", "BioSample",
                       "Snapshot", "Completeness", "Source", "Owner", "Design", "Review status",
                       "Reviewer", "Review date", "Note", "Correction", "Reviewed snapshot", "Field", "Other submitted text"]
        var rows = [[String]]()
        var inputs = [URL]()
        let date = ISO8601DateFormatter()
        for bundle in files {
            try Task.checkCancellation()
            guard let name = PhysicalPathContainment.relativePath(of: bundle, within: directory) else {
                throw CocoaError(.fileReadNoPermission)
            }
            func unavailable(_ problem: String) {
                var row = Array(repeating: "", count: headers.count)
                row[0] = name
                row[8] = "Unreadable"
                row[12] = problem
                rows.append(row)
            }
            var seenReviews = Set<UUID>()
            let start = inputs.count
            let firstRow = rows.count
            do {
                let catalog = try SRAArchive.catalog(in: bundle)
                for issue in catalog.unavailable { unavailable(issue) }
                let history = catalog.entries
                guard let latest = history.first else {
                    if catalog.unavailable.isEmpty {
                        var row = Array(repeating: "", count: headers.count)
                        row[0] = name
                        row[8] = "No archive records"
                        row[12] = "Unknown"
                        rows.append(row)
                    }
                    continue
                }
                func appendRows(_ snapshot: SRAArchive, historical: Bool) throws -> Bool {
                    inputs.append(try snapshot.manifestURL(in: bundle))
                    func id(_ kind: SRAArchive.Kind) -> String? {
                        snapshot.records.first { $0.kind == kind && $0.accession != nil }?.accession
                    }
                    let experiment = snapshot.experimentID
                    let prefix = [name, snapshot.run, experiment ?? "", id(.sample) ?? "",
                                  id(.study) ?? "", id(.bioProject) ?? "", id(.bioSample) ?? "", snapshot.id.uuidString,
                                  snapshot.partial ? "Partial" : "Complete"]
                    var descriptions = [(source: String, owner: String, field: SRAArchive.Field)]()
                    var paths = Set<String>()
                    for record in snapshot.records where [.experiment, .sample, .bioSample].contains(record.kind) {
                        guard let path = record.path else { continue }
                        if paths.insert(path).inserted { inputs.append(try SRAArchive.checked(path, in: bundle)) }
                        for field in try record.fields(in: bundle) where !field.text.isEmpty {
                            descriptions.append((record.provider.rawValue.uppercased(), record.accession ?? "", field))
                        }
                    }
                    if descriptions.isEmpty {
                        rows.append(prefix + ["", "", "", "Unknown", "", "", "", "", "", "", ""])
                    } else {
                        let conflicts = SRAArchive.Field.conflicts(descriptions.map(\.field))
                        for item in descriptions {
                            let current = conflicts.contains(item.field.label) ? "Multiple descriptions" : "Unverified"
                            let status = historical ? "Historical description" : current
                            let isDesign = item.field.label == "Design"
                            rows.append(prefix + [item.source, item.owner, isDesign ? item.field.text : "", status,
                                                  "", "", "", "", "", item.field.label, isDesign ? "" : item.field.text])
                        }
                    }
                    // A review belongs to the run and experiment. Do not repeat
                    // reviews already included alongside the current snapshot.
                    if historical && experiment == latest.experimentID { return !descriptions.isEmpty }
                    let reviews = try SRAArchiveReview.catalog(in: bundle, run: snapshot.run, experiment: experiment)
                    if !historical { for issue in reviews.unavailable { unavailable(issue) } }
                    for review in reviews.entries where seenReviews.insert(review.id).inserted {
                        inputs.append(try SRAArchive.checked("Archive/reviews/\(review.id.uuidString).json", in: bundle))
                        let status = review.snapshot == latest.id ? "Current review" : "Prior review"
                        var reviewPrefix = prefix
                        reviewPrefix[2] = review.experiment ?? ""
                        rows.append(reviewPrefix + ["Reviewer", "", "", status, review.author, date.string(from: review.date),
                                              review.note, review.correction, review.snapshot.uuidString, "", ""])
                    }
                    return !descriptions.isEmpty
                }
                let hasDescription = try appendRows(latest, historical: false)
                if !hasDescription, let earlier = try latest.earlierDescriptions(in: history, bundle: bundle) {
                    _ = try appendRows(earlier, historical: true)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                inputs.removeSubrange(start...)
                rows.removeSubrange(firstRow...)
                unavailable(error.localizedDescription)
            }
        }
        guard !rows.isEmpty else { throw Issue.noBundles }
        var seen = Set<URL>()
        inputs = inputs.filter { seen.insert($0).inserted }
        let table = try ReportTable(headers: headers, rows: rows)
        // Stable across project relocation. Include source bytes so even a
        // change outside the displayed columns invalidates a row selection.
        var hash = SHA256()
        let encoder = JSONEncoder()
        hash.update(data: try encoder.encode(headers))
        for row in rows { hash.update(data: try encoder.encode(row)) }
        for url in inputs {
            let sha = try ProvenanceFileHasher.sha256(of: url, cancellationCheck: { try Task.checkCancellation() })
            hash.update(data: Data(sha.utf8))
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return Self(table: table, digest: digest, inputs: inputs, bundleCount: files.count)
    }

    private enum Issue: LocalizedError {
        case noBundles
        var errorDescription: String? { "No FASTQ bundles found in this folder." }
    }
}
