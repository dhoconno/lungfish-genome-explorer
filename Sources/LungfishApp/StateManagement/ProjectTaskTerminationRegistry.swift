import Foundation
import LungfishGenotypeUI

/// Keeps project work reachable until it finishes, including cancelled loads
/// whose originating selection or window has already gone away.
@MainActor
enum ProjectTaskTerminationRegistry {
    private static var tasks: [UUID: Task<Void, Never>] = [:]

    /// How long Quit waits for the annotation edits that are saving or waiting for their workbook (2.11 S35). A test
    /// shortens it, since the wait ends on this deadline when an edit stays unsaved.
    static var annotationSaveTimeout: Duration = .seconds(15)

    /// How long Quit waits for the cancelled project tasks to end (QUIT-ANYWAY-NO-DEADLINE). A test shortens it.
    static var projectTaskDrainTimeout: Duration = .seconds(15)

    static var hasPendingTasks: Bool { !tasks.isEmpty || GenotypeResultViewController.isSavingAnnotationEdits }

    static func start(
        _ operation: @escaping @MainActor @Sendable () async -> Void
    ) -> Task<Void, Never> {
        let id = UUID()
        let task = Task { @MainActor in
            defer { tasks.removeValue(forKey: id) }
            await operation()
        }
        tasks[id] = task
        return task
    }

    /// Quit calls this only after the person has agreed to quit, so Don't Quit leaves the opens and loads going
    /// (QUIT-GENOTYPE-SHEET-CANCELS-OPENS-FIRST).
    static func cancelTasksAndWait() async {
        // Work may enqueue another project operation before observing its
        // cancellation. Drain that work too before allowing process teardown.
        while !tasks.isEmpty {
            let pending = Array(tasks.values)
            pending.forEach { $0.cancel() }
            for task in pending { await task.value }
        }
    }

    static func waitForAnnotationEdits() async {
        // An annotation edit renames its pair of files away from the main thread, so Quit
        // waits for the edits that are saving, up to a deadline (2.11 S35).
        await GenotypeResultViewController.waitForAnnotationEditsToSave(timeout: annotationSaveTimeout)
    }

    static func cancelAndWait() async {
        await cancelTasksAndWait()
        await waitForAnnotationEdits()
    }
}
