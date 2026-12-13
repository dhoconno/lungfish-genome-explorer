import AppKit
import Observation

/// Keep edits in memory across inspector replacement and review sheet dismissal.
/// Only Save Review writes reviewer information to the project.
@MainActor @Observable
final class SRAArchiveReviewDraftStore {
    struct Key: Hashable {
        let bundle: URL
        let snapshot: UUID

        init(bundle: URL, snapshot: UUID) {
            self.bundle = bundle.standardizedFileURL
            self.snapshot = snapshot
        }
    }

    struct Draft: Equatable {
        var author = NSFullUserName()
        var note = ""
        var correction = ""
    }

    private struct SaveFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let shared = SRAArchiveReviewDraftStore { message in
        _ = NSApp.presentError(SaveFailure(message: message))
    }

    private let report: (String) -> Void
    private var drafts: [Key: Draft] = [:]
    private(set) var saving: Set<Key> = []

    init(report: @escaping (String) -> Void) { self.report = report }

    subscript(_ key: Key) -> Draft {
        get { drafts[key] ?? Draft() }
        set { drafts[key] = newValue }
    }

    func save(_ key: Key, write: @MainActor (Draft) async throws -> Void) async -> Bool {
        guard saving.insert(key).inserted else { return false }
        defer { saving.remove(key) }
        let pending = self[key]
        do {
            try await write(pending)
            if drafts[key] == pending { drafts[key] = nil }
            return true
        } catch {
            report("Could not save the review for \(key.bundle.lastPathComponent). Your draft is still available. \(error.localizedDescription)")
            return false
        }
    }
}
