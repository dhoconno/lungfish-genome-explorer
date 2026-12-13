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

    package static func load(imports: URL) throws -> Self {
        let directory = imports.standardizedFileURL
        guard directory.lastPathComponent == "Imports",
              try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw CocoaError(.fileReadNoPermission)
        }
        let files = try FileManager.default.contentsOfDirectory(
            at: directory.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
        )
        let headers = ["Bundle", "Run", "Experiment", "Sample", "Study", "BioProject", "BioSample",
                       "Snapshot", "Completeness", "Source", "Owner", "Design", "Review status",
                       "Reviewer", "Review date", "Note", "Correction", "Reviewed snapshot", "Field", "Other submitted text"]
        var rows = [[String]]()
        var inputs = [URL]()
        let date = ISO8601DateFormatter()
        for bundle in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try Task.checkCancellation()
            let info = try bundle.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isSymbolicLink != true, info.isDirectory == true, FASTQBundle.isBundleURL(bundle) else { continue }
            func unavailable(_ problem: String) {
                var row = Array(repeating: "", count: headers.count)
                row[0] = bundle.lastPathComponent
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
                guard let latest = history.first else { continue }
                func appendRows(_ snapshot: SRAArchive, historical: Bool) throws -> Bool {
                    inputs.append(try snapshot.manifestURL(in: bundle))
                    func id(_ kind: SRAArchive.Kind) -> String? {
                        snapshot.records.first { $0.kind == kind && $0.accession != nil }?.accession
                    }
                    let experiment = snapshot.experimentID
                    let prefix = [bundle.lastPathComponent, snapshot.run, experiment ?? "", id(.sample) ?? "",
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
        guard !rows.isEmpty else { throw Issue.noSnapshots }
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
        return Self(table: table, digest: digest, inputs: inputs)
    }

    private enum Issue: LocalizedError {
        case noSnapshots
        var errorDescription: String? { "No archived samples found in Imports. Refresh archive metadata for a bundle first." }
    }
}
