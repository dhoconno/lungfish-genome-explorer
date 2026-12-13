import Foundation
import LungfishWorkflow

/// The explicit file view takes precedence over a project's preferred layout.
/// Preferences carry no search, sort, row identities or analysis parameters.
package struct ReportTableMemory: Sendable {
    private struct Saved: ViewMemoryState {
        static let kind = "reportTable"
        static let schemaVersion = 1
        var layout: ReportPreset?
        var query = ""
        var order: [ReportTable.Sort] = []
        var filters: ReportTable.Filters?
    }

    package struct Restored: Sendable {
        package var layout: ReportPreset = .original
        package var query = ""
        package var order: [ReportTable.Sort] = []
        package var filters = ReportTable.Filters()
        package var notice: String?
    }

    private let store: ViewMemoryStore
    private let folder: ViewMemoryFolderIdentity?
    private let fileKey: ViewMemoryKey?
    private let projectKey: ViewMemoryKey?
    package var canPrefer: Bool { projectKey != nil }
    package var canSave: Bool { fileKey != nil && folder != nil }

    /// Construct off the main actor during the table read. A separate namespace
    /// keeps a preview from replacing the main viewer's record for this item.
    package init(url: URL, store: ViewMemoryStore = .shared) {
        let item = ViewMemoryItem.read(at: url)
        self.store = store
        folder = item.folder
        if let root = item.projectRoot {
            store.loadProject(at: root)
            projectKey = store.key(for: ViewMemoryItem(
                url: root, projectRoot: root, path: "\0report.default.v1", folder: nil
            ))
        } else {
            store.loadLoose()
            projectKey = nil
        }
        fileKey = store.key(for: ViewMemoryItem(
            url: url, projectRoot: item.projectRoot, path: "\0report.view.v1|" + item.path, folder: item.folder
        ))
    }

    package func prefer(_ layout: ReportPreset) {
        guard let projectKey else { return }
        if layout == .original {
            store.reset(projectKey, kind: Saved.kind, folder: nil)
        } else {
            store.keep(Saved(layout: layout), startingView: Saved(), for: projectKey, dataKey: nil, folder: nil)
        }
    }

    package func save(layout: ReportPreset, query: String, order: [ReportTable.Sort], digest: String,
                      filters: ReportTable.Filters = .init()) {
        guard let fileKey, let folder else { return }
        store.keep(Saved(layout: layout, query: query, order: order, filters: filters), startingView: Saved(),
                   for: fileKey, dataKey: digest, folder: folder)
    }

    package func reset() {
        guard let fileKey else { return }
        store.reset(fileKey, kind: Saved.kind, folder: folder)
    }

    package func restore(table: ReportTable, digest: String) -> Restored {
        var result = Restored()
        if let fileKey, let folder,
           case let .view(view, savedDigest, _) = store.restorable(Saved.self, for: fileKey, folder: folder) {
            let filters = view.filters ?? ReportTable.Filters()
            if savedDigest == digest, let layout = view.layout,
               (try? filters.validate(headers: table.headers)) != nil,
               view.order.allSatisfy({ table.headers.contains($0.column) }),
               (try? layout.resolved(for: table)) != nil {
                return Restored(layout: layout, query: view.query, order: view.order, filters: filters, notice: "Saved view applied.")
            }
            result.notice = "The source changed. The saved view was skipped."
        }
        if let projectKey, case let .view(view, _, _) = store.restorable(Saved.self, for: projectKey, folder: nil),
           let preferred = view.layout {
            do {
                _ = try preferred.resolved(for: table)
                result.layout = preferred
            } catch {
                result.notice = "Showing Original. \(error.localizedDescription)"
            }
        }
        return result
    }
}
