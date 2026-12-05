import Foundation
import LungfishCore
import LungfishGenotypeUI
import os.log

private let terminationLogger = Logger(subsystem: LogSubsystem.app, category: "ProjectTaskTerminationRegistry")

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
    ///
    /// The wait ends at ``projectTaskDrainTimeout``, so a task that ignores its cancel cannot hold Quit until the
    /// person uses Force Quit (QUIT-ANYWAY-NO-DEADLINE). Quit then goes on, and the app log says how many tasks still
    /// ran. Ending is safe, because writes go through DurableReplace or PortableRename. The drain and the deadline
    /// race through a stream, not a task group, because a group waits for every child before it returns, and a child
    /// waiting on a task that ignores its cancel never ends.
    static func cancelTasksAndWait() async {
        guard !tasks.isEmpty else { return }
        let timeout = projectTaskDrainTimeout
        let (outcome, finished) = AsyncStream.makeStream(of: Bool.self)
        // Work may enqueue another project operation before observing its
        // cancellation. Drain that work too before allowing process teardown.
        let drain = Task { @MainActor in
            while !tasks.isEmpty, !Task.isCancelled {
                let pending = Array(tasks.values)
                pending.forEach { $0.cancel() }
                for task in pending { await task.value }
            }
            finished.yield(true)
        }
        let deadline = Task {
            try? await Task.sleep(for: timeout)
            finished.yield(false)
        }
        var first = outcome.makeAsyncIterator()
        let drained = await first.next() ?? true
        finished.finish()
        deadline.cancel()
        if !drained {
            // The drain stops once the task it waits on ends, so it cancels no later work.
            drain.cancel()
            let stillRunning = tasks.count
            let waited = String(describing: timeout)
            terminationLogger.warning(
                "Quit went on after \(waited, privacy: .public) with \(stillRunning, privacy: .public) project task(s) still running"
            )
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
