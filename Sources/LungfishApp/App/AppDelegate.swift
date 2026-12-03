// AppDelegate.swift - Application lifecycle management
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import LungfishCore
import LungfishIO
import LungfishOperations
import LungfishWorkflow
import SQLite3
import os
import LungfishKit

private final class AppDelegateNotificationObserver: @unchecked Sendable {
    private let notificationCenter: NotificationCenter
    private let token: NSObjectProtocol

    init(notificationCenter: NotificationCenter = .default, token: NSObjectProtocol) {
        self.notificationCenter = notificationCenter
        self.token = token
    }

    deinit {
        notificationCenter.removeObserver(token)
    }
}

/// Main application delegate handling app lifecycle and global state.
@MainActor
public class AppDelegate: NSObject, NSApplicationDelegate,
    FileMenuActions, ViewMenuActions, SequenceMenuActions, ToolsMenuActions, OperationsMenuActions, HelpMenuActions,
    NSMenuItemValidation {

    /// The shared application delegate instance
    public static var shared: AppDelegate? {
        NSApp.delegate as? AppDelegate
    }

    /// Main window controller for the application
    public var mainWindowController: MainWindowController?

    /// All open main windows (strong references for multi-project workflows).
    private var mainWindowControllers: [MainWindowController] = []
    /// Projects whose open is still being prepared, by window. A project's
    /// session URL is set only when the open completes, so this is what tells
    /// a second open of the same project (for example a launch-time Finder
    /// open followed by window restoration) that a window already has it.
    private var projectOpensInFlight: [ObjectIdentifier: String] = [:]

    private let projectSessionRegistry = ProjectSessionRegistry()
    internal let projectOpenCoordinator = ProjectOpenCoordinator()
    /// Production retains its existing location; lifecycle tests inject a temp store.
    var projectWindowStateStore = ProjectWindowStateStore()
    private var projectStorageCoordinators:
        [ObjectIdentifier: ProjectStorageCoordinator] = [:]
    private var projectStorageBindingGenerations:
        [ObjectIdentifier: UInt64] = [:]

    /// Welcome window controller for project selection
    internal var welcomeWindowController: WelcomeWindowController?

    /// Settings window controller (lazy singleton)
    internal var settingsWindowController: SettingsWindowController?
    internal var aboutWindowController: AboutWindowController?
    /// Retains the detached informational alert until its explicit dismissal.
    internal var persistenceInformationAlert: NSAlert?

    /// App-executable updater hooks. Sparkle is linked by the graphical target,
    /// not by LungfishApp, so the shared app module exposes only these closures.
    public var checkForUpdatesHandler: ((Any?) -> Void)?
    public var canCheckForUpdatesHandler: (() -> Bool)?
    /// Which optional workflow features are enabled. Menu validation reads it to disable Haplotype Definitions, never to hide it. Tests replace it.
    var workflowFeatureAvailabilityProvider: @MainActor () -> WorkflowFeatureAvailability = { .current() }

#if DEBUG
    /// Deterministic input seam for exercising the real Go to Location menu
    /// action without presenting an AppKit sheet in tests.
    var goToPositionInputForTesting: String?
#endif

    /// AI assistant service (lazy singleton), hosted inside Inspector.
    internal var aiAssistantService: AIAssistantService?
    internal var helpWindowController: HelpWindowController?
    private var windowSizeDialogController: WindowSizeDialogController?
    internal var contentTextSizeAnnouncementPoster: any AccessibilityAnnouncementPosting =
        AccessibilityAnnouncementPoster()

    /// AI tool registry for the assistant
    internal var aiToolRegistry: AIToolRegistry?

    /// Current working directory for downloads when no project is active
    internal var workingDirectoryURL: URL?

    /// Last applied temp retention setting in hours.
    private var lastAppliedTempRetentionHours: Int = 24

    /// Last applied experimental feature visibility.

    private var workflowLibraryEnablementObserver: AppDelegateNotificationObserver?
    private var workflowLibraryPackagesObserver: AppDelegateNotificationObserver?
    /// Coalesces Tools menu rebuilds requested by linked-package changes, since a
    /// validation pass inside one rebuild can itself post another change.
    private var isToolsMenuRebuildScheduled = false

    /// Repeating timer that requests conservative project storage cleanup.
    private var projectTempCleanupTimers: [URL: Timer] = [:]
    private var projectStorageAutomaticCleanupTasks:
        [URL: Task<Void, Never>] = [:]
    private var projectStorageAutomaticCleanupGenerations:
        [URL: UUID] = [:]
    internal var projectStorageAutomaticCleanupRunner:
        @Sendable (URL) async -> ProjectStorageAutomaticCleanupResult = {
            await ProjectStorageAutomaticCleanupService().run(
                projectURL: $0
            )
        }
    internal var projectStorageAutomaticCleanupDidProcessCompletion:
        (@MainActor @Sendable (URL, Bool) -> Void)?
#if DEBUG
    /// Repeating debug-only scan for temp directories that escaped project-local storage.
    private var debugTempEscapeScanTimer: Timer?
#endif
    private var isTerminating = false
    private var manualHaplotypeTerminationTask: Task<Void, Never>?
    /// The gate's one-use pass: the next Quit goes on at once, as the Quit the person just approved.
    private var isReenteringManualHaplotypeTermination = false
    /// A Quit's sheets are up, and every other Quit is cancelled until they are answered (lane F2 finding 5).
    private var isAskingBeforeQuit = false
    /// Set once the user has confirmed "Cancel Operations and Quit", for the re-run of that one Quit only: each pass
    /// of the gate sets it back, so after a Quit that did not go on the next Quit asks (QUIT-CONFIRM-FLAG-NEVER-RESET).
    private var hasConfirmedQuitWithRunningOperations = false
    /// What the Quit sheets add while a Quit that is a log out, a restart or a shutdown waits on them (QUIT-LOGOUT-SENTENCE-ON-FOUR-SHEETS).
    private var quitStoppedSentence: String?
    /// The runs the person agreed to end with Cancel Operations and Quit in this Quit. Its fresh Quit asks only about a run
    /// outside this set, since a run with no cancel stays running after `cancelAll()` (X7-5 review B1).
    private var runIDsAgreedToEndByThisQuit: Set<UUID> = []
    #if DEBUG
    /// Test seam: answers the quit-with-running-operations alert without UI.
    var testingQuitWithRunningOperationsAnswer: (@MainActor ([OperationCenter.Item]) async -> Bool)?
    /// Test seam: stands in for that sheet on the window chosen to hold it, and is handed that window.
    var testingQuitWithRunningOperationsSheet: (@MainActor (NSWindow) async -> Bool)?
    #endif
    private var quitOperationsWarningTask: Task<Void, Never>?

    /// Temporary storage for download URL while sheet is dismissing
    /// (relocated from the Direct-Launch Classification section; extensions cannot hold stored properties).
    private var pendingDownloadTempURL: URL?

    /// Temporary storage for multiple download URLs while sheet is dismissing
    /// (relocated from the Direct-Launch Classification section; extensions cannot hold stored properties).
    private var pendingDownloadTempURLs: [URL]?

    /// Backing controller for the Operations panel
    /// (relocated from the OperationsMenuActions section; extensions cannot hold stored properties).
    internal var operationsPanelController: OperationsPanelController?

    /// Public accessor for working directory URL
    public func getWorkingDirectoryURL() -> URL? {
        return workingDirectoryURL
    }

    // MARK: - Application Lifecycle

    public func applicationWillFinishLaunching(_ notification: Notification) {
        AppSettings.load()

        // Install the main menu before app finishes launching
        NSApp.mainMenu = MainMenu.createMainMenu()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Load persisted settings
        AppSettings.load()
        lastAppliedTempRetentionHours = AppSettings.shared.tempFileRetentionHours

        // Register for system notifications
        registerNotifications()

        // Bring managed tools and databases in line with the bundled manifest, a no-op when this machine matches it.
        scheduleDependencyReconciliation()
        startLaunchMonitors()

        // Clean up stale temp files from previous sessions, and sweep scratch whose creator is gone
        cleanUpTemporaryFiles(retentionHours: AppSettings.shared.tempFileRetentionHours, atLaunch: true)

        // Wire up DownloadCenter to handle bundle import when downloads complete.
        // This is the primary mechanism for getting built bundles into the sidebar
        // after background downloads finish. It replaces the fragile callback chain
        // through sheet controllers that get deallocated on dismissal.
        DownloadCenter.shared.onBundleReady = { [weak self] bundleURLs in
            debugLog("DownloadCenter.onBundleReady: Received \(bundleURLs.count) bundle(s)")
            self?.handleMultipleDownloadsSync(bundleURLs)
        }
        DownloadCenter.shared.onBundleReadyWithContext = { [weak self] bundleURLs, routeContext in
            debugLog("DownloadCenter.onBundleReadyWithContext: Received \(bundleURLs.count) bundle(s)")
            self?.handleMultipleDownloadsSync(bundleURLs, routeContext: routeContext)
        }

        // Check for command-line arguments
        let args = ProcessInfo.processInfo.arguments

        // Check for --test-folder argument for automated testing
        if let folderIndex = args.firstIndex(of: "--test-folder"),
           folderIndex + 1 < args.count {
            let folderPath = args[folderIndex + 1]

            // Skip welcome window for automated testing
            showMainWindowWithProject(URL(fileURLWithPath: folderPath))
            return
        }

        // Check for --skip-welcome argument
        let uiTestConfiguration = AppUITestConfiguration.current
        if uiTestConfiguration.scenarioName == "operations-failed-operation" {
            seedOperationsPanelFailureForUITest()
        }
        if uiTestConfiguration.isEnabled,
           let projectURL = uiTestConfiguration.projectPath {
            showMainWindowWithProject(projectURL)
#if DEBUG
            scheduleUITestMappingResultDisplayIfNeeded(
                configuration: uiTestConfiguration,
                in: mainWindowController
            )
#endif
            return
        }

        if args.contains("--skip-welcome") {
            showMainWindowWithoutProject()
            return
        }

        if restoreProjectWindowsFromSavedState() {
            NSApp.activate()
            return
        }

        // Show welcome window for normal launch
        showWelcomeWindow()
    }

    /// Fallback import entry point for callers that have bundle URLs but cannot
    /// rely on DownloadCenter callback wiring (e.g. alternate app startup paths).
    func importReadyBundles(_ bundleURLs: [URL], routeContext: OperationRouteContext? = nil) {
        handleMultipleDownloadsSync(bundleURLs, routeContext: routeContext)
    }

    /// Returns true when `url` is inside `directory`, using resolved paths
    /// (symlink-aware) and path-component prefix matching.
    private func isURL(_ url: URL, inside directory: URL) -> Bool {
        let child = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let parent = directory.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return child.count >= parent.count && child.starts(with: parent)
    }

    /// Ensures the sidebar is scoped to the project containing `url` (or a safe
    /// fallback folder), then refreshes and selects the item.
    internal func refreshSidebarAndSelectImportedURL(_ url: URL, in controller: MainWindowController? = nil) {
        let controller = controller ?? mainWindowController
        guard let sidebarController = controller?.mainSplitViewController?.sidebarController else { return }

        let targetRoot: URL?
        if let projectURL = controller?.projectSession.projectURL, isURL(url, inside: projectURL) {
            targetRoot = projectURL
        } else if let workingURL = workingDirectoryURL, isURL(url, inside: workingURL) {
            targetRoot = workingURL
        } else if let sidebarProject = sidebarController.currentProjectURL, isURL(url, inside: sidebarProject) {
            targetRoot = sidebarProject
        } else {
            targetRoot = nil
        }

        if let root = targetRoot {
            if sidebarController.currentProjectURL?.standardizedFileURL != root.standardizedFileURL {
                debugLog("refreshSidebarAndSelectImportedURL: Rebasing sidebar to \(root.path)")
                sidebarController.openProject(at: root)
            }
        } else if sidebarController.currentProjectURL == nil {
            // No project context; mirror disk by showing the containing directory.
            let parent = url.deletingLastPathComponent()
            debugLog("refreshSidebarAndSelectImportedURL: No active project, opening parent \(parent.path)")
            sidebarController.openProject(at: parent)
        }

        // The recursive project scan runs off the main actor; only the cheap
        // apply (materialize + outline update) and the follow-up selection
        // happen once it returns. Callers do not await this method, so the
        // sidebar catches up moments after the surrounding operation finishes
        // rather than freezing it.
        // Plain `Task`, with no explicit actor annotation: this method is
        // already running on the main actor (AppDelegate is @MainActor), so
        // the task inherits that isolation without a redundant re-hop.
        Task { [weak self, weak sidebarController, weak controller] in
            await sidebarController?.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: true)?.value
            guard let self, let sidebarController else { return }
            _ = sidebarController.selectItem(forURL: url, explicit: true)

            // A result whose viewer sets its own Inspector tab through its content mode keeps it (the registry's tab).
            if SidebarKindRegistry.inspectorTab(afterImportOf: url) != .setByViewer {
                self.requestInspectorDocumentModeAfterDownload(in: controller)
            }
        }
    }

    /// Ensures post-download imports land on the Inspector's Document tab.
    ///
    /// Download/import workflows should default to bundle/document context, not
    /// selection editing context.
    internal func requestInspectorDocumentModeAfterDownload(in controller: MainWindowController? = nil) {
        var userInfo: [String: Any] = [NotificationUserInfoKey.inspectorTab: "document"]
        if let scope = controller?.projectSession.windowStateScope {
            userInfo[NotificationUserInfoKey.windowStateScope] = scope
        }
        NotificationCenter.default.post(name: .showInspectorRequested, object: nil, userInfo: userInfo)
    }

    deinit {
        workflowLibraryEnablementObserver = nil
        workflowLibraryPackagesObserver = nil
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Welcome Window

    func showWelcomeWindow() {
        let storageConfigStore = ManagedStorageConfigStore.shared
        welcomeWindowController = WelcomeWindowController(
            storageConfigStore: storageConfigStore,
            storageCoordinator: ManagedStorageCoordinator(configStore: storageConfigStore)
        )

        welcomeWindowController?.onProjectSelected = { [weak self] projectURL in
            self?.showMainWindowWithProject(projectURL)
        }

        welcomeWindowController?.onOptionalPackSelected = { packID in
            PluginManagerWindowController.show(packID: packID)
        }

        welcomeWindowController?.show()
    }

    @discardableResult
    internal func createAndShowMainWindow(projectSession: ProjectSession = ProjectSession()) -> MainWindowController {
        let controller = MainWindowController(projectSession: projectSession)
        controller.showWindow(nil)
        mainWindowController = controller
        projectSessionRegistry.register(projectSession, projectURL: projectSession.projectURL)
        if !mainWindowControllers.contains(where: { $0 === controller }) {
            mainWindowControllers.append(controller)
        }
        return controller
    }

    private func controller(forWindowStateScopeID scopeID: UUID?) -> MainWindowController? {
        guard let scopeID else { return nil }
        return mainWindowControllers.first {
            $0.projectSession.windowStateScope.id == scopeID
        }
    }

    // Internal (not private) so other files in this module — e.g.
    // AppDelegate+MenuActions.swift's Open Recent / Open Project Folder
    // handlers — can check for an already-open project before creating a
    // second window for it.
    func controller(forProjectURL projectURL: URL?) -> MainWindowController? {
        guard let projectURL else { return nil }
        // Compare canonicalized `.path` strings, not `URL` equality: a
        // trailing slash (isDirectory: true vs false for the same folder)
        // makes two URLs for the identical path compare unequal even after
        // standardizing and resolving symlinks.
        let canonical = projectURL.standardizedFileURL.resolvingSymlinksInPath().path
        if let mainWindowController,
           mainWindowController.projectSession.projectURL?.standardizedFileURL.resolvingSymlinksInPath().path == canonical {
            return mainWindowController
        }
        return mainWindowControllers.first {
            $0.projectSession.projectURL?.standardizedFileURL.resolvingSymlinksInPath().path == canonical
        }
    }

    /// The window showing `projectURL`, or already opening it.
    func controllerShowingOrOpening(projectURL: URL) -> MainWindowController? {
        if let controller = controller(forProjectURL: projectURL) { return controller }
        let canonical = projectURL.standardizedFileURL.resolvingSymlinksInPath().path
        return mainWindowControllers.first { projectOpensInFlight[ObjectIdentifier($0)] == canonical }
    }

    func targetMainWindowController(routeContext: OperationRouteContext?) -> MainWindowController? {
        if let routeContext {
            // An explicit owner that has closed must not fall through to an
            // unrelated window. Project-only requests may resolve a project peer.
            if let scoped = controller(forWindowStateScopeID: routeContext.windowStateScopeID) {
                let currentProject = scoped.projectSession.projectURL
                    ?? scoped.mainSplitViewController?.sidebarController?.currentProjectURL
                if let projectURL = routeContext.projectURL {
                    guard currentProject.map(ProjectSessionRegistry.canonicalProjectURL)
                        == ProjectSessionRegistry.canonicalProjectURL(projectURL) else { return nil }
                } else if currentProject != nil {
                    return nil
                }
                return scoped
            }
            guard routeContext.windowStateScopeID == nil else { return nil }
            return controller(forProjectURL: routeContext.projectURL)
        }
        return (NSApp?.keyWindow?.windowController as? MainWindowController) ?? mainWindowController
    }

    internal func activeMainWindowController(sender: Any? = nil) -> MainWindowController? {
        if let view = sender as? NSView,
           let window = view.window,
           let controller = window.windowController as? MainWindowController {
            return controller
        }
        return (NSApp?.keyWindow?.windowController as? MainWindowController)
            ?? (NSApp?.mainWindow?.windowController as? MainWindowController)
            ?? mainWindowController
    }

    /// The open window an operation started from, found by its window scope
    /// alone. Used when a route context names a window but no project, so the
    /// result still goes to that window's project and never to whichever
    /// project `workingDirectoryURL` last pointed at.
    internal func mainWindowController(forWindowStateScopeID scopeID: UUID?) -> MainWindowController? {
        guard let scopeID else { return nil }
        return mainWindowControllers.first { $0.projectSession.windowStateScope.id == scopeID }
    }

    internal func currentOperationRouteContext(for controller: MainWindowController? = nil) -> OperationRouteContext? {
        guard let controller = controller ?? activeMainWindowController() else { return nil }
        return OperationRouteContext(
            projectURL: controller.projectSession.projectURL
                ?? controller.mainSplitViewController?.sidebarController?.currentProjectURL,
            windowStateScope: controller.projectSession.windowStateScope
        )
    }

    func canWriteProjectOutputs(
        projectURL: URL? = nil,
        windowStateScope: WindowStateScope? = nil,
        workflowName: String,
        presentingWindow: NSWindow? = nil
    ) -> Bool {
        guard isProjectWriteBlocked(projectURL: projectURL, windowStateScope: windowStateScope) else {
            return true
        }
        let routeContext = OperationRouteContext(projectURL: projectURL, windowStateScope: windowStateScope)
        let controller = targetMainWindowController(routeContext: routeContext)

        ProjectWriteGatePresenter.presentBlockedWrite(
            workflowName: workflowName,
            on: presentingWindow ?? controller?.window
        )
        return false
    }

    func isProjectWriteBlocked(projectURL: URL?, windowStateScope: WindowStateScope?) -> Bool {
        if let projectURL {
            if ProjectFilesystemRefreshCoordinator.shared.isUnavailable(projectURL: projectURL) { return true }
            let canonicalProjectURL = ProjectSessionRegistry.canonicalProjectURL(projectURL)
            if let scopedController = controller(forWindowStateScopeID: windowStateScope?.id),
               (scopedController.projectSession.projectURL
                    ?? scopedController.mainSplitViewController?.sidebarController?.currentProjectURL)
                    .map(ProjectSessionRegistry.canonicalProjectURL) == canonicalProjectURL {
                // The explicit window owns this decision. A read-only peer of
                // the same project must not override its writable session.
                if scopedController.projectSession.isReadOnlyRecommended { return true }
                return ProjectOpenWarningState.evaluate(projectURL: projectURL).isReadOnlyRecommended
            }
            if let projectController = controller(forProjectURL: projectURL),
               projectController.projectSession.isReadOnlyRecommended {
                return true
            }
            return ProjectOpenWarningState.evaluate(projectURL: projectURL).isReadOnlyRecommended
        }

        if let scopedController = controller(forWindowStateScopeID: windowStateScope?.id) {
            return scopedController.projectSession.isReadOnlyRecommended
        }
        return false
    }

    internal func openProject(_ projectURL: URL, in controller: MainWindowController,
                              restoring snapshot: ProjectWindowSnapshot? = nil,
                              recovering recoverySnapshot: ProjectWindowSnapshot? = nil,
                              expectedRootIdentity: ProjectFilesystemRefreshCoordinator.RootIdentity? = nil,
                              recoveryFailure: (@MainActor (String) -> Void)? = nil) {
        // An ordinary open must not accept a new writable session into an old
        // unavailable subscription. Explicit Retry carries continuity evidence.
        if expectedRootIdentity == nil,
           ProjectFilesystemRefreshCoordinator.shared.isUnavailable(projectURL: projectURL) {
            let alert = NSAlert()
            alert.messageText = "Project Still Open in an Unavailable Window"
            alert.informativeText = "Use Retry or Locate in the existing project window to recover the original folder. To open a replacement as a new project, close all windows for the unavailable project first, then open the replacement."
            alert.addButton(withTitle: "OK")
            if let window = controller.window { alert.beginSheetModal(for: window, completionHandler: nil) }
            if snapshot != nil { finishProjectRestoration() }
            return
        }
        let transitionGeneration = controller.projectSession.documentGeneration
        if controller.deferManualHaplotypeTransition(
            .projectSwitch,
            mutation: { [weak self, weak controller] in
                guard let self, let controller,
                      controller.projectSession.documentGeneration == transitionGeneration else { return }
                self.openProject(projectURL, in: controller, restoring: snapshot,
                    recovering: recoverySnapshot,
                    expectedRootIdentity: expectedRootIdentity, recoveryFailure: recoveryFailure)
            }
        ) {
            return
        }
        guard let split = controller.mainSplitViewController else { return }
        split.invalidatePendingSelectionDebounce(reason: "project open")
        let identity = split.contentSelectionIdentity(url: projectURL, kind: "projectOpen")
        let token = split.beginDisplayRequest(identity: identity)
        let session = controller.projectSession
        let generation = session.beginProjectOpen()
        let inFlightKey = ObjectIdentifier(controller)
        projectOpensInFlight[inFlightKey] = projectURL.standardizedFileURL.resolvingSymlinksInPath().path
        let previousProjectURL = session.projectURL.map(ProjectSessionRegistry.canonicalProjectURL)
        invalidateProjectStorage(for: controller)
        mainWindowController = controller
        DocumentManager.shared.mirrorProjectSession(session)
        split.viewerController.showProgress("Opening \(projectURL.lastPathComponent)...")
        let prepare = split.projectPreparation
        split.projectOpenTask = ProjectTaskTerminationRegistry.start { [weak self, weak controller, weak split] in
            defer {
                if session.documentGeneration == generation {
                    split?.projectOpenTask = nil
                    self?.projectOpensInFlight.removeValue(forKey: inFlightKey)
                }
                if snapshot != nil { self?.finishProjectRestoration() }
            }
            let preparation: Result<ProjectSession.PreparedProject, Error>
            var recoveryIdentityValidated = expectedRootIdentity == nil
            if let expectedRootIdentity {
                let before = try? await Task.detached(priority: .utility) {
                    try ProjectFilesystemRefreshCoordinator.rootIdentity(at: projectURL)
                }.value
                if before == expectedRootIdentity {
                    let prepared = await prepare(projectURL)
                    let after = try? await Task.detached(priority: .utility) {
                        try ProjectFilesystemRefreshCoordinator.rootIdentity(at: projectURL)
                    }.value
                    recoveryIdentityValidated = after == expectedRootIdentity
                    preparation = after == expectedRootIdentity ? prepared : .failure(CocoaError(.fileReadUnknown))
                } else {
                    preparation = .failure(CocoaError(.fileReadUnknown))
                }
            } else {
                preparation = await prepare(projectURL)
            }
            guard let self, let controller, let split, !Task.isCancelled,
                  session.documentGeneration == generation,
                  split.canCommitDisplayRequest(token, identity: identity) else { return }
            split.viewerController.hideProgress()
            if expectedRootIdentity != nil, case .failure(let error) = preparation,
               !recoveryIdentityValidated || ProjectRootTest.isProjectRoot(projectURL) {
                recoveryFailure?("Could not reopen the original project folder: \(error.localizedDescription)")
                return
            }
            if snapshot != nil, case .failure(let error) = preparation {
                appDelegateLogger.warning("Skipping saved project window: \(error.localizedDescription, privacy: .public)")
                if let window = controller.window {
                    self.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
                }
                controller.close()
                return
            }
            do {
                let resolvedPreparation: Result<ProjectSession.PreparedProject, Error>
                if case .success(let prepared) = preparation {
                    do {
                        guard let resolved = try await ProjectLockOpenResolution.resolve(prepared, at: projectURL,
                            isCurrent: {
                                session.documentGeneration == generation
                                    && split.canCommitDisplayRequest(token, identity: identity)
                            }, validateLocation: {
                                if let expectedRootIdentity {
                                    let actual = try await Task.detached(priority: .utility) {
                                        try ProjectFilesystemRefreshCoordinator.rootIdentity(at: projectURL)
                                    }.value
                                    guard actual == expectedRootIdentity else {
                                        throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey:
                                            "The project folder changed while resolving its lock. Locate the original folder and try again."])
                                    }
                                }
                            }, choose: { state in
                                await ProjectLockResolutionDialog.choose(for: state, on: controller.window)
                            }) else { return }
                        guard !Task.isCancelled, session.documentGeneration == generation,
                              split.canCommitDisplayRequest(token, identity: identity) else { return }
                        resolvedPreparation = .success(resolved)
                    } catch is CancellationError {
                        return
                    } catch {
                        guard session.documentGeneration == generation else { return }
                        if let window = controller.window {
                            FailurePresenter.present(AppFailureReports.resolveProjectLock(error), in: window)
                        }
                        return
                    }
                } else {
                    resolvedPreparation = preparation
                }
                split.projectOpenTask = nil
                let result = try self.projectOpenCoordinator.completePreparedOpen(resolvedPreparation, at: projectURL, using: session, generation: generation)
                // Session acceptance and all matching UI state commit in this turn.
                if self.mainWindowController === controller { self.workingDirectoryURL = projectURL }
                self.completeProjectOpen(result, in: controller, previousProjectURL: previousProjectURL, restoring: snapshot ?? recoverySnapshot)
                if snapshot != nil || recoverySnapshot != nil { await split.externalDocumentLoadTask?.value }
            } catch { /* Superseded/cancelled preparations have no publication. */ }
        }
    }

    private func completeProjectOpen(_ result: ProjectOpenCoordinator.OpenResult, in controller: MainWindowController, previousProjectURL: URL?, restoring snapshot: ProjectWindowSnapshot?) {
        switch result {
        case .opened(let project):
            let openedProjectURL =
                ProjectSessionRegistry.canonicalProjectURL(project.url)
            DocumentManager.shared.refreshMirror(ifOwnedBy: controller.projectSession)
            projectSessionRegistry.register(controller.projectSession, projectURL: project.url)
            if let previousProjectURL,
               previousProjectURL != openedProjectURL,
               projectSessionRegistry
                .sessions(forProjectURL: previousProjectURL)
                .isEmpty {
                stopAutomaticProjectStorageCleanup(
                    for: previousProjectURL
                )
            }
            controller.mainSplitViewController?.applyProjectSessionState(restoring: snapshot)
            updateProjectWindowTitle(controller)
            startProjectTempCleanupTimer(for: openedProjectURL)
            debugLog("openProject: Opened project via ProjectSession")
        case .filesystemFallback(let fallback):
            projectSessionRegistry.unregister(controller.projectSession)
            controller.projectSession.closeProject()
            controller.mainSplitViewController?.resetWindowForProjectChange()
            let isNativeProject = fallback.url.pathExtension == ProjectFile.fileExtension
                || FileManager.default.fileExists(atPath: fallback.url.appendingPathComponent("metadata.json").path)
                || FileManager.default.fileExists(atPath: fallback.url.appendingPathComponent(".project.db").path)
                || FileManager.default.fileExists(atPath: fallback.url.appendingPathComponent("project.db").path)
            if isNativeProject {
                controller.projectSession.openReadOnlyFilesystemFallback(at: fallback.url)
            }
            if let previousProjectURL,
               projectSessionRegistry
                .sessions(forProjectURL: previousProjectURL)
                .isEmpty {
                stopAutomaticProjectStorageCleanup(
                    for: previousProjectURL
                )
            }
            let missingDatabase: Bool
            if case .missingDatabase? = fallback.error as? ProjectStoreError { missingDatabase = true } else { missingDatabase = false }
            let accessSuffix = isNativeProject ? " (Read Only)" : ""
            controller.window?.title = "\(fallback.name)\(accessSuffix) - \(LungfishAppIdentity.current.fullName)"
            debugLog("openProject: Failed via ProjectSession, falling back to filesystem sidebar: \(fallback.error.localizedDescription)")
            controller.mainSplitViewController?.sidebarController.openProject(at: fallback.url, asyncScan: true)
            if let snapshot { controller.mainSplitViewController?.applyProjectWindowSnapshot(snapshot) }
            if let error = fallback.error as? ProjectStoreError,
               case .migrationRequired = error,
               let window = controller.window {
                let alert = NSAlert()
                alert.messageText = "Project Migration Required"
                alert.informativeText = "This project uses an older database schema. Migrating updates its database and retains the original database files and a provenance record in .lungfish/migrations inside the project. Close other writers before continuing."
                alert.addButton(withTitle: "Migrate and Open")
                alert.addButton(withTitle: "Keep Browsing Files")
                let migrationGeneration = controller.projectSession.documentGeneration
                alert.beginSheetModal(for: window) { [weak self, weak controller] response in
                    guard response == .alertFirstButtonReturn, let self, let controller,
                          controller.projectSession.documentGeneration == migrationGeneration,
                          controller.mainSplitViewController?.sidebarController.projectFolderURL?.standardizedFileURL == fallback.url.standardizedFileURL else { return }
                    self.migrateProject(at: fallback.url, in: controller)
                }
            } else if isNativeProject, missingDatabase, let window = controller.window {
                // Without its project store the project can be browsed but not
                // changed. Say why, rather than leaving a bare "Read Only" title.
                let alert = NSAlert()
                alert.messageText = "Opened Read Only"
                alert.informativeText = "\(fallback.name) has no project store, the hidden .project.db file, so you can browse its files but not change them. Lungfish cannot yet add a store to a project built only with lungfish-cli, so to change its files, make a project in Lungfish and import them. A project folder copied without its hidden files has lost its store, so copy the whole folder again or download the demo project again."
                alert.addButton(withTitle: "OK")
                alert.beginSheetModal(for: window)
            }
        }

        // Opening is deliberately read-only with respect to project storage.
        // The timer's first fire occurs later and runs the proof-based cleanup
        // service off the main actor.
        saveApplicationState()
    }

    private func migrateProject(at url: URL, in controller: MainWindowController) {
        guard let split = controller.mainSplitViewController else { return }
        let generation = controller.projectSession.documentGeneration
        let identity = split.contentSelectionIdentity(url: url, kind: "projectMigration")
        let token = split.beginDisplayRequest(identity: identity)
        split.viewerController.showProgress("Migrating \(url.lastPathComponent)...")
        split.projectOpenTask = ProjectTaskTerminationRegistry.start { [weak self, weak controller, weak split] in
            // Migration owns its durable transaction through completion even if
            // the originating UI goes away; only publication to UI is cancelled.
            let result = await Task.detached(priority: .userInitiated) { Result { try ProjectFile.migrate(at: url) } }.value
            guard let self, let controller, let split, !Task.isCancelled,
                  controller.projectSession.documentGeneration == generation,
                  split.canCommitDisplayRequest(token, identity: identity) else { return }
            split.projectOpenTask = nil
            split.viewerController.hideProgress()
            switch result {
            case .success:
                self.openProject(url, in: controller)
            case .failure(let error):
                if let window = controller.window {
                    FailurePresenter.present(AppFailureReports.migrateProject(error), in: window)
                }
            }
        }
    }

    internal func updateProjectWindowTitle(_ controller: MainWindowController) {
        guard let projectURL = controller.projectSession.projectURL else {
            controller.window?.title = LungfishAppIdentity.current.fullName
            return
        }
        let projectName = projectURL.deletingPathExtension().lastPathComponent
        let number = projectSessionRegistry.windowNumber(for: controller.projectSession)
        let suffix = controller.projectSession.isReadOnlyRecommended ? " (Read Only)" : ""
        controller.window?.title = "\(projectName) [\(number)]\(suffix) - \(LungfishAppIdentity.current.fullName)"
    }

    private func refreshProjectWindowTitles(forProjectURL projectURL: URL?) {
        guard let projectURL else { return }
        let canonicalProjectURL = ProjectSessionRegistry.canonicalProjectURL(projectURL)
        for controller in mainWindowControllers {
            guard controller.projectSession.projectURL.map(ProjectSessionRegistry.canonicalProjectURL) == canonicalProjectURL else {
                continue
            }
            updateProjectWindowTitle(controller)
        }
    }

    private func showMainWindowWithProject(_ projectURL: URL) {
        let controller = createAndShowMainWindow()

        // Activate the app to ensure menu bar switches properly
        NSApp.activate()

        // Close welcome window if open
        welcomeWindowController?.close()
        welcomeWindowController = nil

        openProject(projectURL, in: controller)
    }

#if DEBUG
    private func scheduleUITestMappingResultDisplayIfNeeded(
        configuration: AppUITestConfiguration,
        in controller: MainWindowController?
    ) {
        guard configuration.isEnabled,
              configuration.scenarioName == "mapping-display-existing",
              let resultURL = configuration.mappingResultPath
        else {
            return
        }

        DispatchQueue.main.async { [weak controller] in
            guard let splitViewController = controller?.mainSplitViewController else {
                configuration.appendEvent("mapping.display.failed unavailable-main-window")
                return
            }
            splitViewController.displayMappingAnalysisFromSidebar(at: resultURL)
        }
    }
#endif

    private func showMainWindowWithoutProject() {
        _ = createAndShowMainWindow()

        // Activate the app to ensure menu bar switches properly
        NSApp.activate()

        // Close welcome window if open
        welcomeWindowController?.close()
        welcomeWindowController = nil
    }

    @IBAction func newWindowForCurrentProject(_ sender: Any?) {
        guard let sourceController = activeMainWindowController(sender: sender),
              let projectURL = sourceController.projectSession.projectURL
                ?? sourceController.mainSplitViewController?.sidebarController?.currentProjectURL else {
            showAlert(title: "No Project Open", message: "Open a project before creating another window for it.")
            return
        }

        let controller = createAndShowMainWindow()
        NSApp.activate()
        openProject(projectURL, in: controller)
    }

    @discardableResult
    func testingNewWindowForCurrentProject() -> MainWindowController? {
        let before = Set(mainWindowControllers.map(ObjectIdentifier.init))
        newWindowForCurrentProject(nil)
        return mainWindowControllers.first { !before.contains(ObjectIdentifier($0)) }
    }

    /// Loads project folder contents with proper background threading.
    ///
    /// Three-phase loading flow:
    /// 1. **Scan** - Fast folder scan (synchronous, just reads directory entries)
    /// 2. **Populate** - Populate sidebar immediately with placeholder items
    /// 3. **Load** - Load each file in background, update sidebar as each completes
    ///
    /// This approach follows professional genome browser patterns (IGV, UCSC) and:
    public func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true

        // Cancel and invalidate project-bound storage work before AppKit tears
        // down its originating windows.
        let storageCoordinators = Array(projectStorageCoordinators.values)
        projectStorageCoordinators.removeAll()
        storageCoordinators.forEach { $0.invalidate() }
        projectStorageBindingGenerations.removeAll()

        // Ensure app-managed imports/workflows and any native tool descendants
        // are stopped before AppKit tears down the process. By the time
        // applicationWillTerminate runs, applicationShouldTerminate's
        // running-operations sheet has already been confirmed and
        // OperationCenter.cancelAll() already called once, so this is
        // normally a fast no-op backstop; terminateAll terminates
        // every registered root concurrently rather than serially, so N
        // stragglers still cost about one grace period total, not N.
        OperationCenter.shared.cancelAll()
        NativeProcessRegistry.shared.terminateAll(gracePeriod: 0.5)

        // Save application state
        saveApplicationState()

        // Stop periodic project temp cleanup timer.
        projectTempCleanupTimers.values.forEach { $0.invalidate() }
        projectTempCleanupTimers.removeAll()
        projectStorageAutomaticCleanupTasks.values.forEach { $0.cancel() }
        projectStorageAutomaticCleanupTasks.removeAll()
        projectStorageAutomaticCleanupGenerations.removeAll()
#if DEBUG
        debugTempEscapeScanTimer?.invalidate()
        debugTempEscapeScanTimer = nil
#endif

        // Project locks are process-scoped writer leases. Release every
        // window-owned handle, then wait for deferred SQLite close work before
        // returning to AppKit so a cleanly quit project can be copied safely.
        for controller in mainWindowControllers {
            controller.mainSplitViewController?.invalidateDisplayRequest()
            controller.mainSplitViewController?.sidebarController?.closeProject()
            controller.projectSession.closeProject()
            projectSessionRegistry.unregister(controller.projectSession)
        }
        DocumentManager.shared.closeActiveProject()
        ProjectStore.flushDeferredCleanup()

        // Process teardown cannot wait for an unstructured task. Remove
        // registered session files before returning from the termination hook.
        TempFileManager.shared.cleanupSessionFilesSynchronously()
    }

    public func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        applicationShouldTerminate(
            freshQuit: { [weak sender] in sender?.terminate(nil) }, quitEvent: NSAppleEventManager.shared().currentAppleEvent)
    }

    /// The sentence a Quit sheet adds when its Quit is a log out, a restart or a shutdown, since the Quit answers the
    /// system with a cancel and asks after (QUIT-LOGOUT-SENTENCE-ON-FOUR-SHEETS). The quit event holds the reason as
    /// `kAEQuitReason`, a parameter by AERegistry.h and an attribute with some senders, so both are read.
    static func quitStoppedSentence(for event: NSAppleEventDescriptor?) -> String? {
        let key = AEKeyword(kAEQuitReason)
        guard let event, let reason = (event.paramDescriptor(forKeyword: key) ?? event.attributeDescriptor(forKeyword: key))?.enumCodeValue
        else { return nil }
        let words: (noun: String, verb: String)
        switch reason {
        case kAEReallyLogOut: words = ("log out", "log out")
        case kAERestart: words = ("restart", "restart")
        case kAEShutDown: words = ("shutdown", "shut down")
        default: return nil
        }
        return "Lungfish stopped the \(words.noun) to ask this, so \(words.verb) again after you answer."
    }

    /// While a `.terminateLater` reply waits, AppKit ends the app on a second Quit and never asks the delegate (lane F2
    /// finding 5). So a Quit that must ask is cancelled with AppKit and asked about after this returns, every Quit is
    /// cancelled while it asks, and its Quit answer sends one fresh Quit, which goes on at once.
    func applicationShouldTerminate(
        freshQuit: @escaping @MainActor () -> Void, quitEvent: NSAppleEventDescriptor? = nil
    ) -> NSApplication.TerminateReply {
        guard !isAskingBeforeQuit else { return .terminateCancel }
        quitStoppedSentence = Self.quitStoppedSentence(for: quitEvent)
        let decision = applicationShouldTerminate(reply: { [weak self] shouldTerminate in
            defer { self?.runIDsAgreedToEndByThisQuit = [] }  // Read by this Quit's fresh Quit only, which runs inside freshQuit().
            self?.isAskingBeforeQuit = false
            self?.quitStoppedSentence = nil
            guard shouldTerminate else { return }
            self?.isReenteringManualHaplotypeTermination = true
            defer { self?.isReenteringManualHaplotypeTermination = false }  // Only for this fresh Quit.
            freshQuit()
        })
        guard decision == .terminateLater else { return decision }
        isAskingBeforeQuit = true
        return .terminateCancel
    }

    private func applicationShouldTerminate(
        reply: @escaping @MainActor (Bool) -> Void
    ) -> NSApplication.TerminateReply {
        defer { hasConfirmedQuitWithRunningOperations = false }  // The confirmation holds for this one pass.
        let isAfterTheEditSheets = isReenteringManualHaplotypeTermination
        if isReenteringManualHaplotypeTermination {
            isReenteringManualHaplotypeTermination = false
            // The person answered every sheet of this Quit. A run that started meanwhile was not asked about, so it is
            // asked now, unless this pass is the re-run of that question (QUIT-EDIT-SHEET-RUN-CANCELLED-UNASKED).
            if hasConfirmedQuitWithRunningOperations || !BlastInFlightMonitor.shared.quitList().contains(where: { $0.state == .running && !runIDsAgreedToEndByThisQuit.contains($0.id) }) {
                return .terminateNow
            }
        }
        if manualHaplotypeTerminationTask != nil {
            return .terminateLater
        }

        // Quitting with running operations previously gave no
        // warning at all — `OperationCenter.shared.items` was never
        // consulted here, only manual-haplotype edits and project-load
        // tasks. Ask first, unless this pass is the re-run of a Quit the user
        // just confirmed (the flag holds for that one pass only).
        if !hasConfirmedQuitWithRunningOperations {
            let runningOperations = BlastInFlightMonitor.shared.quitList()
            if !runningOperations.isEmpty {
                if quitOperationsWarningTask != nil {
                    return .terminateLater
                }
                quitOperationsWarningTask = Task { [weak self] in
                    guard let self else { return }
                    let shouldQuit: Bool
                    #if DEBUG
                    if let override = self.testingQuitWithRunningOperationsAnswer {
                        shouldQuit = await override(runningOperations)
                    } else {
                        shouldQuit = await self.presentQuitWithRunningOperationsAlert(
                            operations: runningOperations
                        )
                    }
                    #else
                    shouldQuit = await self.presentQuitWithRunningOperationsAlert(
                        operations: runningOperations
                    )
                    #endif
                    self.quitOperationsWarningTask = nil
                    guard shouldQuit else {
                        reply(false)
                        return
                    }
                    self.hasConfirmedQuitWithRunningOperations = true
                    // No run is cancelled until every sheet of the chain has answered, so Don't Quit on a later sheet
                    // keeps the runs (QUIT-NO-WINDOW-CANCELS-OPERATIONS). A run that started after this question is not
                    // ended by the reply either, so the fresh Quit asks about it (QUIT-EDIT-SHEET-RUN-CANCELLED-UNASKED).
                    let asked = Set(BlastInFlightMonitor.shared.quitList().map(\.id))
                    self.runIDsAgreedToEndByThisQuit.formUnion(asked)
                    let replyCancellingOperations: @MainActor (Bool) -> Void = { allowed in
                        let startedLater = BlastInFlightMonitor.shared.quitList().contains { $0.state == .running && !asked.contains($0.id) }
                        if allowed, !startedLater { OperationCenter.shared.cancelAll() }
                        reply(allowed)
                    }
                    // The edit sheets of a fresh Quit were answered already, so only the run is asked about.
                    if isAfterTheEditSheets { self.isReenteringManualHaplotypeTermination = true }
                    // Re-run the full gate chain (manual-haplotype transitions,
                    // pending project tasks) rather than replying true
                    // directly — cancelling operations does not by itself
                    // make it safe to tear down the process.
                    // AppKit was already told `.terminateLater`, so the outcome
                    // of the re-run must always reach `reply`: a `.terminateNow`
                    // result was previously discarded and the app never quit.
                    // `.terminateLater` means the inner path owns the
                    // reply itself.
                    switch self.applicationShouldTerminate(reply: replyCancellingOperations) {
                    case .terminateNow:
                        replyCancellingOperations(true)
                    case .terminateCancel:
                        reply(false)
                    case .terminateLater:
                        break
                    @unknown default:
                        replyCancellingOperations(true)
                    }
                }
                return .terminateLater
            }
        }

        let dirtyControllers = mainWindowControllers.filter(\.requiresManualHaplotypeTransitionCoordination)
        let hasPendingProjectTasks = ProjectTaskTerminationRegistry.hasPendingTasks
        // Quit never reaches a FASTQ drawer's teardown, so its waiting edit is saved here (FASTQ-DRAWER-EDIT-LOST-ON-QUIT).
        let unkeptDrawerEdits = keepWaitingFASTQDrawerEdits(in: mainWindowControllers)
        guard !dirtyControllers.isEmpty || hasPendingProjectTasks || !unkeptDrawerEdits.isEmpty else {
            return .terminateNow
        }
        manualHaplotypeTerminationTask =
            Task { [weak self] in
                guard let self else { return }
                var allowed = await FASTQDrawerEditQuitConfirmation.mayQuit(
                    unkept: unkeptDrawerEdits, stoppedSentence: self.quitStoppedSentence,
                    hostProvider: { self.windowForFASTQDrawerQuitSheet(unkeptDrawerEdits) })
                if allowed, !dirtyControllers.isEmpty {
                    allowed = await self.prepareForManualHaplotypeTermination(
                        controllers: { [weak self] in
                            self?.mainWindowControllers ?? []
                        }
                    )
                }
                if allowed { allowed = await self.cancelAndAwaitProjectTasksForTermination() }
                self.manualHaplotypeTerminationTask = nil
                if allowed {
                    self.isReenteringManualHaplotypeTermination = true
                }
                reply(allowed)
            }
        return .terminateLater
    }

    /// Shows the quit-with-running-operations warning sheet and
    /// returns `true` if the user chose to cancel the operations and quit.
    ///
    /// HIG-style destructive-action sheet: lists the running operations by
    /// title, with "Cancel Operations and Quit" as the (destructive) default
    /// action and "Don't Quit" as the safe cancel button.
    private func presentQuitWithRunningOperationsAlert(
        operations: [OperationCenter.Item]
    ) async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let quitButton = alert.addButton(withTitle: "Cancel Operations and Quit")
        quitButton.hasDestructiveAction = true
        let dontQuitButton = alert.addButton(withTitle: "Don't Quit")
        dontQuitButton.keyEquivalent = "\r"
        // The list follows OperationCenter while the sheet is open, so a run
        // that finishes meanwhile is no longer shown as running.
        let live = LiveRunningOperationsAlert(alert: alert, kind: .quit, stoppedSentence: quitStoppedSentence) {
            BlastInFlightMonitor.shared.quitList()
        }
        defer { live.stop() }
        alert.applyLungfishBranding()

        // The sheet goes on the window the two edit sheets use, in view and in front (QUIT-NO-WINDOW-CANCELS-OPERATIONS).
        // The project rules forbid app-modal runModal, so with no window at all the person cannot be asked: Quit does
        // not go on, no run is cancelled, and the Dock icon marks it.
        guard let window = windowForGenotypeQuitSheet() else {
            NSApp.requestUserAttention(.criticalRequest)
            return false
        }
        #if DEBUG
        if let answer = testingQuitWithRunningOperationsSheet { return await answer(window) }
        #endif
        let response = await alert.beginSheetModal(for: window)
        return response == .alertFirstButtonReturn
    }

    /// A project task can retain its store across an await. Cancellation alone
    /// does not end that ownership, so termination waits for the cancelled tasks
    /// before allowing AppKit to run the synchronous writer-lease cleanup hook.
    /// It returns `false` when a genotype edit is still unsaved and the person chose not to quit.
    private func cancelAndAwaitProjectTasksForTermination() async -> Bool {
        // The annotation edits get their wait first, so the sheet asks only about an edit that did not save. Nothing is
        // cancelled until the person has agreed to quit, so Don't Quit leaves the opens and loads going
        // (QUIT-GENOTYPE-SHEET-CANCELS-OPENS-FIRST).
        await ProjectTaskTerminationRegistry.waitForAnnotationEdits()
        guard await GenotypeEditQuitConfirmation.mayQuit(
            stoppedSentence: quitStoppedSentence, hostProvider: { self.windowForGenotypeQuitSheet() })
        else { return false }
        for controller in mainWindowControllers {
            controller.mainSplitViewController?.invalidateDisplayRequest()
        }
        await ProjectTaskTerminationRegistry.cancelTasksAndWait()
        return true
    }

    private func prepareForManualHaplotypeTermination(
        controllers controllerSnapshot:
            @escaping @MainActor () -> [MainWindowController]
    ) async -> Bool {
        typealias PendingResolution = (
            controller: MainWindowController,
            resolution:
                MainWindowController
                    .ManualHaplotypeTransitionResolution
        )
        struct FinalizedDraftState {
            let revisionToken: UUID?
        }
        var resolutions: [ObjectIdentifier: PendingResolution] = [:]
        var finalizedDrafts:
            [ObjectIdentifier: FinalizedDraftState] = [:]

        func cancelAllResolutions() {
            for item in resolutions.values {
                item.controller.cancelManualHaplotypeTransitionCommit(
                    item.resolution
                )
            }
            resolutions.removeAll()
        }

        func pruneInvalidResolutions(
            currentControllerIDs: Set<ObjectIdentifier>
        ) {
            let invalid = resolutions.compactMap {
                identifier, item -> ObjectIdentifier? in
                guard currentControllerIDs.contains(identifier),
                      item.controller
                        .isManualHaplotypeTransitionResolutionCurrent(
                            item.resolution
                        ) else {
                    return identifier
                }
                return nil
            }
            for identifier in invalid {
                guard let item = resolutions.removeValue(
                    forKey: identifier
                ) else {
                    continue
                }
                item.controller.cancelManualHaplotypeTransitionCommit(
                    item.resolution
                )
            }
        }

        func pruneInvalidFinalizedDrafts(
            controllers: [MainWindowController]
        ) {
            let currentByID = Dictionary(
                uniqueKeysWithValues: controllers.map {
                    (ObjectIdentifier($0), $0)
                }
            )
            let invalid = finalizedDrafts.compactMap {
                identifier, finalized -> ObjectIdentifier? in
                guard let controller = currentByID[identifier],
                      controller.manualHaplotypeDraftRevisionToken
                        == finalized.revisionToken else {
                    return identifier
                }
                return nil
            }
            for identifier in invalid {
                finalizedDrafts[identifier] = nil
            }
        }

        func hasStableSnapshot(
            _ controllers: [MainWindowController]
        ) -> Bool {
            let currentControllers = controllerSnapshot()
            guard Set(currentControllers.map(ObjectIdentifier.init))
                == Set(controllers.map(ObjectIdentifier.init)) else {
                return false
            }
            for controller in currentControllers {
                let identifier = ObjectIdentifier(controller)
                if controller.requiresManualHaplotypeTransitionCoordination,
                   resolutions[identifier] == nil,
                   finalizedDrafts[identifier] == nil {
                    return false
                }
            }
            guard resolutions.values.allSatisfy({
                $0.controller
                    .isManualHaplotypeTransitionResolutionCurrent(
                        $0.resolution
                    )
            }) else {
                return false
            }
            return finalizedDrafts.allSatisfy {
                identifier, finalized in
                guard let controller = currentControllers.first(where: {
                    ObjectIdentifier($0) == identifier
                }) else {
                    return false
                }
                return controller.manualHaplotypeDraftRevisionToken
                    == finalized.revisionToken
            }
        }

        // A continuously mutating draft must veto termination rather than
        // spin forever or commit a stale decision.
        let maximumResolutionPasses = 32
        for _ in 0..<maximumResolutionPasses {
            let controllers = controllerSnapshot()
            let controllerIDs = Set(
                controllers.map(ObjectIdentifier.init)
            )
            pruneInvalidResolutions(
                currentControllerIDs: controllerIDs
            )
            pruneInvalidFinalizedDrafts(
                controllers: controllers
            )

            var sawCancellation = false
            for controller in controllers {
                let identifier = ObjectIdentifier(controller)
                guard controller
                    .requiresManualHaplotypeTransitionCoordination,
                      resolutions[identifier] == nil,
                      finalizedDrafts[identifier] == nil else {
                    continue
                }
                let resolution =
                    await controller.resolveManualHaplotypeTransition(
                        .appQuit, stoppedSentence: quitStoppedSentence
                    )
                if resolution.isCancelled {
                    controller.cancelManualHaplotypeTransitionCommit(
                        resolution
                    )
                    sawCancellation = true
                    continue
                }
                resolutions[identifier] = (controller, resolution)
            }
            if sawCancellation {
                cancelAllResolutions()
                return false
            }

            guard hasStableSnapshot(controllers) else {
                pruneInvalidResolutions(
                    currentControllerIDs: Set(
                        controllerSnapshot().map(
                            ObjectIdentifier.init
                        )
                    )
                )
                await Task.yield()
                continue
            }
            guard !resolutions.isEmpty else {
                return true
            }

            let ordered = controllers.compactMap {
                resolutions[ObjectIdentifier($0)]
            }
            let saves = ordered.filter {
                $0.resolution.decision == .save
            }
            let discards = ordered.filter {
                $0.resolution.decision == .discard
            }
            var savePreflightFailed = false
            var draftChangedDuringSavePreflight = false
            for item in saves {
                guard item.controller
                    .isManualHaplotypeTransitionResolutionCurrent(
                        item.resolution
                    ) else {
                    draftChangedDuringSavePreflight = true
                    break
                }
                let prepared = await item.controller
                    .prepareManualHaplotypeTransitionCommit(
                        item.resolution
                    )
                guard item.controller
                    .isManualHaplotypeTransitionResolutionCurrent(
                        item.resolution
                    ) else {
                    draftChangedDuringSavePreflight = true
                    break
                }
                guard prepared else {
                    savePreflightFailed = true
                    break
                }
            }
            if draftChangedDuringSavePreflight {
                cancelAllResolutions()
                await Task.yield()
                continue
            }
            if savePreflightFailed {
                cancelAllResolutions()
                return false
            }

            guard hasStableSnapshot(controllerSnapshot()) else {
                cancelAllResolutions()
                await Task.yield()
                continue
            }

            for item in saves + discards {
                guard item.controller
                    .isManualHaplotypeTransitionResolutionCurrent(
                        item.resolution
                    ),
                      await item.controller
                        .finalizeManualHaplotypeTransitionCommit(
                            item.resolution
                        ) else {
                    cancelAllResolutions()
                    return false
                }
                resolutions[ObjectIdentifier(item.controller)] = nil
                finalizedDrafts[ObjectIdentifier(item.controller)] =
                    FinalizedDraftState(
                        revisionToken:
                            item.controller
                                .manualHaplotypeDraftRevisionToken
                    )
            }
        }
        cancelAllResolutions()
        return false
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep app running even when all windows are closed (standard macOS behavior)
        return false
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Bring the app forward when the Dock icon is clicked. When every
        // window is miniaturized, hasVisibleWindows is false and showWindow's
        // makeKeyAndOrderFront does NOT deminiaturize — the app then never
        // completes cooperative activation and stays behind the frontmost app
        // (reproduced on macOS 26). Deminiaturize explicitly, then fall back
        // to showing the main window when nothing exists to restore.
        if !flag {
            if let miniaturized = sender.windows.first(where: { $0.isMiniaturized }) {
                miniaturized.deminiaturize(nil)
            } else {
                mainWindowController?.showWindow(nil)
            }
        }
        NSApp.activate()
        return true
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        if let activeController = activeMainWindowController() {
            mainWindowController = activeController
            projectSessionRegistry.markFrontmost(activeController.projectSession)
            DocumentManager.shared.mirrorProjectSession(activeController.projectSession)
        }
    }

    // MARK: - File Handling

    public func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        // Handle opening files via Finder or drag-drop to dock
        let url = URL(fileURLWithPath: filename)
        return openDocument(at: url)
    }

    public func application(_ sender: NSApplication, openFiles filenames: [String]) {
        // Handle opening multiple files
        let allQueued = filenames
            .map { URL(fileURLWithPath: $0) }
            .allSatisfy { openDocument(at: $0) }
        sender.reply(toOpenOrPrint: allQueued ? .success : .failure)
    }

    // MARK: - Private Methods

    /// Registers only the annotation update/delete observers, without the rest of
    /// `registerNotifications()`'s window and AI-registry side effects. Exists so tests can
    /// exercise the real `handleAnnotationUpdated`/`handleAnnotationDeleted` selectors
    /// (which are private, so `#selector` cannot name them from outside this file) without
    /// driving the full `applicationDidFinishLaunching` lifecycle.
    internal func registerAnnotationNotificationObserversForTesting() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAnnotationUpdated(_:)),
            name: .annotationUpdated,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAnnotationDeleted(_:)),
            name: .annotationDeleted,
            object: nil
        )
    }

    private func registerNotifications() {
        // Register for relevant system notifications
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidBecomeMain(_:)),
            name: NSWindow.didBecomeMainNotification,
            object: nil
        )

        // Register for annotation update notifications
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAnnotationUpdated(_:)),
            name: .annotationUpdated,
            object: nil
        )

        // Register for annotation delete notifications
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAnnotationDeleted(_:)),
            name: .annotationDeleted,
            object: nil
        )

        // Register for annotation color applied to type notifications
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAnnotationColorAppliedToType(_:)),
            name: .annotationColorAppliedToType,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppSettingsChanged(_:)),
            name: .appSettingsChanged,
            object: nil
        )

        let workflowLibraryToken = NotificationCenter.default.addObserver(
            forName: .workflowLibraryEnablementChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWorkflowLibraryEnablementChanged()
            }
        }
        workflowLibraryEnablementObserver = AppDelegateNotificationObserver(token: workflowLibraryToken)

        let workflowPackagesToken = NotificationCenter.default.addObserver(
            forName: .workflowLibraryPackagesChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleToolsMenuRebuildForWorkflowPackages()
            }
        }
        workflowLibraryPackagesObserver = AppDelegateNotificationObserver(token: workflowPackagesToken)

        // Register for AI assistant show request
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowAIAssistant(_:)),
            name: .showAIAssistantRequested,
            object: nil
        )

        // Update AI tool registry when a bundle loads
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBundleDidLoadForAI(_:)),
            name: .bundleDidLoad,
            object: nil
        )

    }

    /// Handles annotation updates from the viewer context menu and the Inspector.
    ///
    /// For a loose document, the edit is applied in-memory (the document is what gets
    /// saved). For a reference bundle -- where `currentDocument` is `nil` -- the edit
    /// must be written to the bundle's SQLite annotation database directly, or it is
    /// lost on the next redraw/reload.
    @objc private func handleAnnotationUpdated(_ notification: Notification) {
        guard let annotation = notification.userInfo?[NotificationUserInfoKey.annotation] as? SequenceAnnotation else {
            return
        }

        let viewerController = viewerController(for: notification)

        // Defense in depth against a spurious "update" posted with no genuine
        // edit (e.g. a SwiftUI onChange firing while the Inspector merely
        // populates its fields from a freshly-selected annotation): if the
        // incoming annotation is identical to what's already displayed, there
        // is nothing to persist, so skip straight past the document/bundle
        // write paths below. This must not fire an OperationCenter item, a
        // SQLite write, or a provenance entry for a no-op.
        if let cached = viewerController?.viewerView.currentAnnotation(withID: annotation.id),
           cached.name == annotation.name,
           cached.type == annotation.type,
           cached.note == annotation.note,
           cached.color == annotation.color,
           cached.strand == annotation.strand {
            return
        }

        if let document = viewerController?.currentDocument,
           let index = document.annotations.firstIndex(where: { $0.id == annotation.id }) {
            document.annotations[index] = annotation
            // Update the viewer (handles both document and bundle mode)
            viewerController?.viewerView.updateAnnotation(annotation)
            return
        }

        guard let viewerController,
              let bundleURL = currentReferenceBundleURL(for: viewerController),
              let location = ReferenceBundleAnnotationRowLocation(annotation: annotation) else {
            // Not a bundle-backed row (e.g. a still-in-flight draft): fall back to the
            // previous in-memory-only behaviour so the viewer at least reflects the edit
            // for the remainder of the session.
            viewerController?.viewerView.updateAnnotation(annotation)
            return
        }

        // This @objc handler already runs on the main actor, so a plain Task
        // inherits that isolation.
        let routeContext = routeContext(for: notification)
        Task { [weak self] in
            await self?.persistReferenceBundleAnnotationUpdate(
                annotation,
                location: location,
                bundleURL: bundleURL,
                viewerController: viewerController,
                routeContext: routeContext
            )
        }
    }

    /// Handles annotation deletions from the viewer context menu and the Inspector.
    ///
    /// Mirrors `handleAnnotationUpdated`: a loose document's deletion is in-memory only,
    /// but a reference bundle's annotation must be deleted from its SQLite annotation
    /// database through the same persistent path the annotation drawer already uses
    /// (`ReferenceBundleManualAnnotationService.deleteAnnotation`), or the confirmation's
    /// "cannot be undone" is a lie and the annotation reappears on the next
    /// redraw.
    @objc private func handleAnnotationDeleted(_ notification: Notification) {
        guard let annotation = notification.userInfo?[NotificationUserInfoKey.annotation] as? SequenceAnnotation else {
            return
        }

        let viewerController = viewerController(for: notification)

        if let document = viewerController?.currentDocument {
            document.annotations.removeAll { $0.id == annotation.id }
            viewerController?.viewerView.setAnnotations(document.annotations)
            viewerController?.viewerView.needsDisplay = true
            return
        }

        guard let viewerController,
              let bundleURL = currentReferenceBundleURL(for: viewerController) else {
            return
        }
        guard let location = ReferenceBundleAnnotationRowLocation(annotation: annotation) else {
            // A bundle is open but this annotation cannot be traced to its
            // database row. Say so instead of silently dropping the delete
            // while the Inspector has already cleared its selection.
            showAlert(
                title: "Delete Annotation Failed",
                message: "\"\(annotation.name)\" could not be matched to a row in the bundle's annotation database, so nothing was deleted.",
                presentingWindow: viewerController.view.window
            )
            return
        }

        let routeContext = routeContext(for: notification)
        Task { [weak self] in
            await self?.persistReferenceBundleAnnotationDeletion(
                location: location,
                bundleURL: bundleURL,
                viewerController: viewerController,
                routeContext: routeContext
            )
        }
    }

    private func routeContext(for notification: Notification) -> OperationRouteContext? {
        if let scope = notification.userInfo?[NotificationUserInfoKey.windowStateScope] as? WindowStateScope {
            return currentOperationRouteContext(for: controller(forWindowStateScopeID: scope.id))
        }
        return currentOperationRouteContext()
    }

    /// Resolves the on-disk `.lungfishref` bundle a viewer is currently displaying,
    /// regardless of which of the two bundle display routes is active
    /// (`ViewerDisplayRouteFactory.referenceBundleDisplayRoute`): `.browse` mode routes
    /// through `referenceBundleViewportController` and never sets `currentBundleURL`, while
    /// `.sequence` mode sets `currentBundleURL`/`currentReferenceBundle` directly. Every
    /// production `displayBundle(at:)` call site other than tests uses `.browse`, so the
    /// viewport fallback is the common case, not a corner case. A displayed mapping
    /// result resolves to its reference copy (the viewer bundle the BAM is attached
    /// to), and when the viewer shows nothing that is a reference bundle, a single
    /// reference bundle or mapping result selected in the sidebar counts.
    ///
    /// The Tools > Variant Calling > Call Variants… menu item and the VCF/BAM bundle imports all go
    /// through this, so they agree on which bundle "the current bundle" is.
    func currentReferenceBundleURL(
        for viewerController: ViewerViewController,
        sidebarSelection: [URL] = []
    ) -> URL? {
        Self.resolveReferenceBundleURL(
            currentReferenceBundleURL: viewerController.currentReferenceBundle?.url,
            currentBundleURL: viewerController.currentBundleURL,
            referenceViewportRenderedBundleURL:
                viewerController.referenceBundleViewportController?.currentInput?.renderedBundleURL,
            selectedBundleURLs: Self.referenceBundleCandidates(inSidebarSelection: sidebarSelection)
        )
    }

    /// `currentReferenceBundleURL(for:sidebarSelection:)` for the active window,
    /// including its sidebar selection.
    func currentReferenceBundleURL(in controller: MainWindowController?) -> URL? {
        guard let split = controller?.mainSplitViewController,
              let viewerController = split.viewerController else { return nil }
        return currentReferenceBundleURL(
            for: viewerController,
            sidebarSelection: split.sidebarController?.selectedFileURLs() ?? []
        )
    }

    /// Persists an Inspector or viewer-menu annotation edit to a reference bundle's
    /// SQLite annotation database, then reloads the bundle so the viewer, Inspector and
    /// annotation drawer all see the committed row (not just the in-memory copy).
    private func persistReferenceBundleAnnotationUpdate(
        _ annotation: SequenceAnnotation,
        location: ReferenceBundleAnnotationRowLocation,
        bundleURL: URL,
        viewerController: ViewerViewController,
        routeContext: OperationRouteContext?
    ) async {
        let opID: UUID
        switch Self.beginAnnotationUpdateOperation(
            annotation: annotation, location: location, bundleURL: bundleURL, routeContext: routeContext
        ) {
        case .started(let id):
            opID = id
        case .refused:
            showAlert(
                title: "Bundle Busy",
                message: "Another operation is already modifying this reference bundle. Wait for it to finish before editing annotations.",
                presentingWindow: viewerController.view.window
            )
            return
        }
        do {
            _ = try await ReferenceBundleManualAnnotationService(toolName: LungfishAppIdentity.recordedToolName).updateAnnotation(
                location,
                name: annotation.name,
                type: annotation.type.rawValue,
                strand: annotation.strand.rawValue,
                note: annotation.note,
                bundleURL: bundleURL
            )
            // The reload runs BEFORE `complete()` so a throw here still lands in
            // the `catch` below while the operation is still `.running` --
            // completing the operation first and only then reloading left a
            // window where a reload failure landed on an operation that was
            // already terminal, so `fail(id:)` was a silent no-op (its guard
            // requires `state.isActive`) and the bundle lock, already released
            // by `complete()`, could not be re-acquired to signal the failure.
            try reloadReferenceBundleAfterAnnotationEdit(bundleURL: bundleURL, viewerController: viewerController)
            OperationCenter.shared.complete(id: opID, detail: "Updated \(annotation.name)")
        } catch {
            OperationCenter.shared.fail(id: opID, detail: error.localizedDescription)
            showFailure(
                AppFailureReports.updateReferenceBundleAnnotation(error),
                presentingWindow: viewerController.view.window
            )
        }
    }

    /// Persists an Inspector or viewer-menu annotation delete to a reference bundle's
    /// SQLite annotation database. See `persistReferenceBundleAnnotationUpdate`.
    private func persistReferenceBundleAnnotationDeletion(
        location: ReferenceBundleAnnotationRowLocation,
        bundleURL: URL,
        viewerController: ViewerViewController,
        routeContext: OperationRouteContext?
    ) async {
        let opID: UUID
        switch Self.beginAnnotationDeletionOperation(
            location: location, bundleURL: bundleURL, routeContext: routeContext
        ) {
        case .started(let id):
            opID = id
        case .refused:
            showAlert(
                title: "Bundle Busy",
                message: "Another operation is already modifying this reference bundle. Wait for it to finish before deleting annotations.",
                presentingWindow: viewerController.view.window
            )
            return
        }
        do {
            _ = try await ReferenceBundleManualAnnotationService(toolName: LungfishAppIdentity.recordedToolName).deleteAnnotation(location, bundleURL: bundleURL)
            // See the matching comment in `persistReferenceBundleAnnotationUpdate`:
            // reload before complete so a reload failure still finds the
            // operation `.running` and `fail(id:)` is not a silent no-op.
            try reloadReferenceBundleAfterAnnotationEdit(bundleURL: bundleURL, viewerController: viewerController)
            OperationCenter.shared.complete(id: opID, detail: "Deleted annotation")
        } catch {
            OperationCenter.shared.fail(id: opID, detail: error.localizedDescription)
            showFailure(
                AppFailureReports.deleteReferenceBundleAnnotation(error),
                presentingWindow: viewerController.view.window
            )
        }
    }

    private func reloadReferenceBundleAfterAnnotationEdit(
        bundleURL: URL,
        viewerController: ViewerViewController
    ) throws {
        if let referenceViewport = viewerController.referenceBundleViewportController,
           referenceViewport.currentInput?.renderedBundleURL?.standardizedFileURL == bundleURL.standardizedFileURL {
            try referenceViewport.reloadViewerBundleForInspectorChanges()
        } else {
            try viewerController.reloadReferenceBundleAfterAnnotationTrackMutation(bundleURL: bundleURL)
        }
    }

    /// Handles applying a color to all annotations of a specific type.
    ///
    /// Updates all matching annotations in both the document (if loaded) and
    /// the viewer's bundle caches, then triggers a redraw.
    @objc private func handleAnnotationColorAppliedToType(_ notification: Notification) {
        guard let annotationType = notification.userInfo?[NotificationUserInfoKey.annotationType] as? AnnotationType,
              let annotationColor = notification.userInfo?[NotificationUserInfoKey.annotationColor] as? AnnotationColor else {
            return
        }

        let viewerController = viewerController(for: notification)

        // Update in-memory document annotations if available
        if let document = viewerController?.currentDocument {
            for (index, annotation) in document.annotations.enumerated() where annotation.type == annotationType {
                var updated = annotation
                updated.color = annotationColor
                document.annotations[index] = updated
            }
        }

        // Update the viewer (handles both document and bundle mode)
        viewerController?.viewerView.applyColorToType(annotationType, color: annotationColor)

        // The applyColorToType method already schedules a view state save via the
        // viewController reference, so no additional save trigger is needed here.
    }

    private func viewerController(for notification: Notification) -> ViewerViewController? {
        if let scope = notification.userInfo?[NotificationUserInfoKey.windowStateScope] as? WindowStateScope {
            return controller(forWindowStateScopeID: scope.id)?.mainSplitViewController?.viewerController
        }
        return activeMainWindowController()?.mainSplitViewController?.viewerController
    }

    /// Applies runtime settings that require service reconfiguration.
    @objc private func handleAppSettingsChanged(_ notification: Notification) {
        let retentionHours = AppSettings.shared.tempFileRetentionHours
        guard retentionHours != lastAppliedTempRetentionHours else { return }
        lastAppliedTempRetentionHours = retentionHours

        // Apply reduced retention immediately instead of waiting for restart.
        cleanUpTemporaryFiles(retentionHours: retentionHours, atLaunch: false)
    }

    private func handleWorkflowLibraryEnablementChanged() {
        NSApp.mainMenu = MainMenu.createMainMenu()
    }

    /// Linked packages were added, removed, relocated, or revalidated. Rebuilding the
    /// menu validates packages again, which can post the same notification once more,
    /// so the rebuild is deferred and coalesced instead of run inline.
    private func scheduleToolsMenuRebuildForWorkflowPackages() {
        guard !isToolsMenuRebuildScheduled else { return }
        isToolsMenuRebuildScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isToolsMenuRebuildScheduled = false
            self.handleWorkflowLibraryEnablementChanged()
        }
    }

    // MARK: - Project Temp Cleanup

    private func startProjectTempCleanupTimer(for projectURL: URL) {
        let key = ProjectSessionRegistry.canonicalProjectURL(projectURL)
        guard projectTempCleanupTimers[key] == nil else { return }

        // Schedule proof-based cleanup every 4 hours. Project open itself
        // performs no storage traversal or mutation.
        projectTempCleanupTimers[key] = Timer.scheduledTimer(
            withTimeInterval: 4 * 60 * 60,
            repeats: true
        ) { [weak self] _ in
            guard let self else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.scheduleAutomaticProjectStorageCleanup(
                        projectURL
                    )
                }
            }
        }

#if DEBUG
        // In debug builds, scan for escaped temp dirs every 5 minutes.
        debugTempEscapeScanTimer?.invalidate()
        debugTempEscapeScanTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.debugScanForEscapedTempDirs()
                }
            }
        }
#endif
    }

    private func scheduleAutomaticProjectStorageCleanup(
        _ projectURL: URL
    ) {
        let key = ProjectSessionRegistry.canonicalProjectURL(projectURL)
        projectStorageAutomaticCleanupTasks[key]?.cancel()
        let generation = UUID()
        projectStorageAutomaticCleanupGenerations[key] = generation
        let runner = projectStorageAutomaticCleanupRunner
        projectStorageAutomaticCleanupTasks[key] =
            Task.detached(priority: .utility) { [weak self] in
                let result = await runner(key)
                await withCheckedContinuation {
                    (completion: CheckedContinuation<Void, Never>) in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            defer { completion.resume() }
                            guard let self else { return }
                            let isCurrent =
                                self
                                .projectStorageAutomaticCleanupGenerations[key]
                                == generation
                            self
                                .projectStorageAutomaticCleanupDidProcessCompletion?(
                                    key,
                                    isCurrent
                                )
                            guard isCurrent else {
                                return
                            }
                            self.projectStorageAutomaticCleanupTasks[key] = nil
                            self.projectStorageAutomaticCleanupGenerations[key] = nil
                            switch result.state {
                            case .noEligibleEntries:
                                debugLog(
                                    "Automatic project storage cleanup found "
                                        + "no proven removable temporary entries"
                                )
                            case .completed:
                                debugLog(
                                    "Automatic project storage cleanup moved "
                                        + "\(result.selectedEntryCount) "
                                        + "proven entries to Trash"
                                )
                            case .retryRecommended:
                                for warning in result.warnings {
                                    let path =
                                        warning.relativePath ?? "<project>"
                                    appDelegateLogger.warning(
                                        "Automatic project storage cleanup will retry \(path, privacy: .public): \(warning.message, privacy: .public)"
                                    )
                                }
                            case .cancelled:
                                break
                            }
                        }
                    }
                }
            }
    }

    private func stopAutomaticProjectStorageCleanup(
        for projectURL: URL
    ) {
        let key = ProjectSessionRegistry.canonicalProjectURL(projectURL)
        projectTempCleanupTimers.removeValue(forKey: key)?.invalidate()
        projectStorageAutomaticCleanupTasks.removeValue(forKey: key)?
            .cancel()
        projectStorageAutomaticCleanupGenerations[key] = nil
    }

    internal func testingRunAutomaticProjectStorageCleanup(
        _ projectURL: URL
    ) {
        scheduleAutomaticProjectStorageCleanup(projectURL)
    }

    internal func testingWaitForAutomaticProjectStorageCleanup(
        _ projectURL: URL
    ) async {
        let key = ProjectSessionRegistry.canonicalProjectURL(projectURL)
        while let task = projectStorageAutomaticCleanupTasks[key] {
            await task.value
        }
    }

    internal func testingHasTrackedAutomaticProjectStorageCleanup(
        _ projectURL: URL
    ) -> Bool {
        let key = ProjectSessionRegistry.canonicalProjectURL(projectURL)
        return projectStorageAutomaticCleanupTasks[key] != nil
    }

    internal func testingHasAutomaticProjectStorageCleanupLifecycle(
        _ projectURL: URL
    ) -> Bool {
        let key = ProjectSessionRegistry.canonicalProjectURL(projectURL)
        return projectTempCleanupTimers[key] != nil
            || projectStorageAutomaticCleanupTasks[key] != nil
            || projectStorageAutomaticCleanupGenerations[key] != nil
    }

#if DEBUG
    /// Timestamp captured at app launch — the debug scanner only asserts on
    /// directories created after this point, avoiding false positives from
    /// test fixtures or stale temp dirs from previous sessions.
    private let debugSessionStartDate = Date()

    /// Prefixes used exclusively by test fixtures — never match these in the
    /// escaped-temp scanner since they are test artifacts, not runtime escapes.
    private static let testFixturePrefixes = [
        "esviritu-test-",
        "esviritu-test-db-",
        "test-esviritu-",
        "test-esviritu-db-",
    ]

    /// Scans system temp for lungfish-* directories that should be in project .tmp/.
    /// Called periodically in debug builds to catch regressions.
    ///
    /// Only asserts on directories created during the current app session and
    /// excludes known test fixture prefixes to prevent false positives.
    private func debugScanForEscapedTempDirs() {
        let systemTemp = FileManager.default.temporaryDirectory
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: systemTemp,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        // Every prefix used by ProjectTempDirectory.create/createFromContext across
        // the codebase. Matches both old-style "lungfish-*" and new short prefixes.
        let escapedPrefixes = [
            // ReadExtractionService
            "lungfish-extract-", "lungfish-bam-dedup-", "lungfish-bam-extract-",
            // LungfishWorkflow pipelines
            "esviritu-", "taxtriage-", "lungfish-spades-", "lungfish-orient-",
            "lungfish-demux-", "lungfish-scout-", "lungfish-bbtools-",
            // FASTQDerivativeService
            "lungfish-virtual-orient-", "lungfish-demux-trim-", "lungfish-trim-",
            "lungfish-fasta-orient-", "lungfish-fasta-demux-trim-",
            "lungfish-fasta-trim-", "lungfish-fasta-postrim-", "bbduk-primer-",
            "fastq-export-", "fastq-derive-", "pe-search-",
            // AppDelegate materialization + export
            "minimap2-", "orient-", "classify-", "export-", "export-decomp-",
            "vcf-import-",
            // Classifier extraction controllers
            "esviritu-extract-", "naomgs-extract-", "nvd-extract-", "taxtriage-extract-",
            // ViewModels + services
            "genbank-", "sequence-", "genome-", "assembly-", "fasta-preview-",
            "ref-", "ref-import-", "extract-", "fastq-ingest-", "batch-",
            // CLI commands
            "bbmerge-", "bbrepair-", "lungfish-cli-ref-import-", ".lungfish-temp-",
        ]

        for item in contents {
            let name = item.lastPathComponent

            // Skip known test fixture prefixes
            let isTestFixture = Self.testFixturePrefixes.contains { name.hasPrefix($0) }
            guard !isTestFixture else { continue }

            let matchesPrefix = escapedPrefixes.contains { name.hasPrefix($0) }
            guard matchesPrefix else { continue }

            // Only check directories created during the current app session
            let attrs = try? item.resourceValues(forKeys: [.creationDateKey])
            guard let created = attrs?.creationDate, created > debugSessionStartDate else { continue }

            // Read provenance marker for policy-based decision
            let marker = ProjectTempDirectory.readMarker(from: item)

            if let marker = marker {
                // Marker present — decide based on policy
                if marker.policy == .requireProjectContext {
                    // Real violation: requireProjectContext escaped to system temp
                    appDelegateLogger.error("DEBUG: Policy violation — requireProjectContext temp escaped to system temp: \(name, privacy: .public) (caller: \(marker.caller, privacy: .public))")
                    assertionFailure("Escaped temp dir (requireProjectContext) in system temp: \(name) — caller: \(marker.caller)")
                } else {
                    // Allowed fallback (preferProjectContext or systemOnly)
                    appDelegateLogger.debug("DEBUG: Allowed system temp dir: \(name, privacy: .public) (policy: \(marker.policy.rawValue, privacy: .public))")
                }
            } else {
                // No marker — legacy callsite, warn but don't crash during migration
                appDelegateLogger.warning("DEBUG: Unmarked temp dir in system temp: \(name, privacy: .public). Consider migrating to policy-aware create API.")
            }
        }
    }
#endif

    /// Reviews project temporary files after user confirmation and moves only
    /// individually proven, unlocked, non-retained children to Trash.
    @objc func clearProjectTempFiles(_ sender: Any?) {
        guard let projectURL = mainWindowController?.mainSplitViewController?.sidebarController?.currentProjectURL else {
            let alert = NSAlert()
            alert.messageText = "No Project Open"
            alert.informativeText = "Please open a project before clearing temporary files."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.applyLungfishBranding()
            if let window = mainWindowController?.window ?? NSApp.keyWindow {
                alert.beginSheetModal(for: window)
            }
            return
        }

        let projectName = projectURL.deletingPathExtension().lastPathComponent

        let alert = NSAlert()
        alert.messageText = "Review Temporary Files"
        alert.informativeText =
            "Move temporary items in \"\(projectName)\" to Trash only "
            + "when Lungfish can prove they are completed or orphaned, "
            + "unlocked, and not retained? Active, unmarked, or unsafe "
            + "items will remain."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Review and Clear")
        alert.addButton(withTitle: "Cancel")
        alert.applyLungfishBranding()

        guard let window = mainWindowController?.window ?? NSApp.keyWindow else { return }

        alert.beginSheetModal(for: window) { [weak window] response in
            guard response == .alertFirstButtonReturn else { return }

            Task {
                let result = await Task.detached(priority: .userInitiated) {
                    await ProjectStorageAutomaticCleanupService().run(
                        projectURL: projectURL,
                        trigger: .userRequested
                    )
                }.value
                guard let window else { return }
                let resultAlert = NSAlert()
                switch result.state {
                case .completed:
                    resultAlert.messageText = "Temporary Files Moved to Trash"
                    resultAlert.informativeText =
                        "Moved \(result.selectedEntryCount) verified "
                        + "temporary item"
                        + (result.selectedEntryCount == 1 ? "" : "s")
                        + " to Trash. Active, retained, unmarked, or unsafe "
                        + "items were left unchanged."
                    resultAlert.alertStyle = .informational
                case .noEligibleEntries:
                    resultAlert.messageText = "No Safe Cleanup Available"
                    resultAlert.informativeText =
                        "No temporary items could be proven safe to remove. "
                        + "Active, retained, unmarked, and unsafe items remain."
                    resultAlert.alertStyle = .informational
                case .retryRecommended:
                    resultAlert.messageText = "Cleanup Needs Attention"
                    let details = result.warnings
                        .prefix(3)
                        .map(\.message)
                        .joined(separator: "\n")
                    resultAlert.informativeText =
                        details.isEmpty
                        ? "Cleanup could not safely complete and can be retried."
                        : details
                    resultAlert.alertStyle = .warning
                case .cancelled:
                    return
                }
                resultAlert.addButton(withTitle: "OK")
                resultAlert.applyLungfishBranding()
                resultAlert.beginSheetModal(for: window) { _ in }
            }
        }
    }

    /// Presents a window-bound preview of all classified project storage.
    ///
    /// The originating controller is resolved from the sender/key window and
    /// never from the mutable global `mainWindowController` fallback.
    @objc func manageProjectStorage(_ sender: Any?) {
        guard let controller = projectStorageOriginController(sender: sender),
              let window = controller.window,
              let projectURL = successfullyOwnedProjectURL(
                  for: controller
              ),
              let identity = try? FileSystemObjectIdentity.noFollow(
                  ProjectSessionRegistry.canonicalProjectURL(projectURL)
              ) else {
            return
        }
        let windowID = ObjectIdentifier(window)
        guard projectStorageCoordinators[windowID] == nil else { return }
        let generation = projectStorageBindingGenerations[windowID, default: 0]
        let coordinator = ProjectStorageCoordinator(
            presentingWindow: window,
            controller: controller,
            projectURL: projectURL,
            projectIdentity: identity,
            generation: generation,
            generationProvider: { [weak self, weak window] in
                guard let self, let window else { return .max }
                return self.projectStorageBindingGenerations[
                    ObjectIdentifier(window),
                    default: 0
                ]
            },
            completion: { [weak self, weak window] in
                guard let self, let window else { return }
                self.projectStorageCoordinators.removeValue(
                    forKey: ObjectIdentifier(window)
                )
            }
        )
        projectStorageCoordinators[windowID] = coordinator
        if !coordinator.present() {
            projectStorageCoordinators.removeValue(forKey: windowID)
        }
    }

    @objc private func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow else { return }
        let closedControllers = mainWindowControllers.filter { controller in
            controller.window === closedWindow
        }
        for controller in closedControllers {
            controller.mainSplitViewController?.viewerController?.clearSurface(ifShowing: .bundle(.genotypeResult))
            invalidateProjectStorage(for: controller)
        }
        projectStorageBindingGenerations.removeValue(
            forKey: ObjectIdentifier(closedWindow)
        )
        guard !isTerminating else { return }

        let affectedProjectURLs = Set(closedControllers.compactMap { $0.projectSession.projectURL })
        for controller in closedControllers {
            controller.mainSplitViewController?.invalidateDisplayRequest()
            controller.mainSplitViewController?.sidebarController?.closeProject()
            controller.projectSession.closeProject()
            projectSessionRegistry.unregister(controller.projectSession)
            projectOpensInFlight.removeValue(forKey: ObjectIdentifier(controller))
        }

        // Remove closed main windows from our tracked list.
        mainWindowControllers.removeAll { controller in
            controller.window === closedWindow
        }

        if mainWindowController?.window === closedWindow {
            mainWindowController = mainWindowControllers.first(where: { $0.window?.isMainWindow == true }) ?? mainWindowControllers.last
        }
        if let mainWindowController {
            DocumentManager.shared.mirrorProjectSession(mainWindowController.projectSession)
        } else {
            DocumentManager.shared.closeActiveProject()
        }
        // Do not let an immediately created archive capture a lease belonging
        // only to the just-closed window.
        ProjectStore.flushDeferredCleanup()
        for projectURL in affectedProjectURLs {
            if projectSessionRegistry
                .sessions(forProjectURL: projectURL)
                .isEmpty {
                stopAutomaticProjectStorageCleanup(for: projectURL)
            }
            refreshProjectWindowTitles(forProjectURL: projectURL)
        }
        saveApplicationState()
    }

    @objc private func windowDidBecomeMain(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let controller = window.windowController as? MainWindowController else {
            return
        }

        mainWindowController = controller
        if !mainWindowControllers.contains(where: { $0 === controller }) {
            mainWindowControllers.append(controller)
        }
        projectSessionRegistry.markFrontmost(controller.projectSession)
        DocumentManager.shared.mirrorProjectSession(controller.projectSession)
    }

    private var pendingProjectRestorations = 0

    private func finishProjectRestoration() {
        pendingProjectRestorations = max(0, pendingProjectRestorations - 1)
        if pendingProjectRestorations == 0 { saveApplicationState() }
    }

    internal func saveApplicationState() {
        guard pendingProjectRestorations == 0 else { return }
        let snapshots = mainWindowControllers.enumerated().compactMap { index, controller -> ProjectWindowSnapshot? in
            let ordinal = projectSessionRegistry.windowNumber(for: controller.projectSession)
            return controller.captureProjectWindowSnapshot(windowOrdinal: ordinal, windowOrder: index)
        }

        do {
            try projectWindowStateStore.save(ProjectWindowStateEnvelope(windows: snapshots))
        } catch {
            appDelegateLogger.error("Failed to save project window state: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func restoreProjectWindowsFromSavedState() -> Bool {
        do {
            let envelope = try projectWindowStateStore.load()
            return try restoreProjectWindows(from: envelope)
        } catch {
            appDelegateLogger.error("Failed to restore project windows: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    @discardableResult
    func restoreProjectWindows(from envelope: ProjectWindowStateEnvelope) throws -> Bool {
        let existingWindows = envelope.windows
            .filter { FileManager.default.fileExists(atPath: $0.projectURL.path) }
            .sorted { $0.windowOrder < $1.windowOrder }
        guard !existingWindows.isEmpty else { return false }
        // A project that a launch-time open (Finder, `open`, the Dock) has
        // already put in a window is not restored into a second one. Saved
        // extra windows of one project (New Window for Current Project) are
        // still restored.
        let alreadyOpen = Set(existingWindows.compactMap { snapshot in
            controllerShowingOrOpening(projectURL: snapshot.projectURL) == nil
                ? nil
                : snapshot.projectURL.standardizedFileURL.resolvingSymlinksInPath().path
        })
        let windowsToRestore = existingWindows.filter {
            !alreadyOpen.contains($0.projectURL.standardizedFileURL.resolvingSymlinksInPath().path)
        }
        guard !windowsToRestore.isEmpty else { return true }

        pendingProjectRestorations += windowsToRestore.count
        for snapshot in windowsToRestore {
            let session = ProjectSession(id: snapshot.id)
            let controller = createAndShowMainWindow(projectSession: session)
            if let frame = snapshot.frame {
                controller.window?.setFrame(NSRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height), display: true)
            }
            if snapshot.isFullScreen, controller.window?.styleMask.contains(.fullScreen) == false {
                controller.window?.toggleFullScreen(nil)
            }
            openProject(snapshot.projectURL, in: controller, restoring: snapshot)
        }

        return true
    }

    var testingMainWindowControllers: [MainWindowController] {
        mainWindowControllers
    }

    func testingPrepareForManualHaplotypeTermination(
        in controllers: [MainWindowController]
    ) async -> Bool {
        await prepareForManualHaplotypeTermination(
            controllers: { controllers }
        )
    }

    func testingPrepareForManualHaplotypeTermination(
        controllers:
            @escaping @MainActor () -> [MainWindowController]
    ) async -> Bool {
        await prepareForManualHaplotypeTermination(
            controllers: controllers
        )
    }

    func testingSetMainWindowControllers(
        _ controllers: [MainWindowController]
    ) {
        mainWindowControllers = controllers
    }

    func testingWaitForManualHaplotypeTermination(timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)  // HAPLOTYPE-WAIT-UNBOUNDED, true when the run ended
        while manualHaplotypeTerminationTask != nil, ContinuousClock.now < deadline { await Task.yield() }
        return manualHaplotypeTerminationTask == nil
    }

    func testingApplicationShouldTerminate(
        reply: @escaping @MainActor (Bool) -> Void
    ) -> NSApplication.TerminateReply {
        applicationShouldTerminate(reply: reply)
    }

    @discardableResult
    func testingRestoreProjectWindows(from envelope: ProjectWindowStateEnvelope) throws -> Bool {
        try restoreProjectWindows(from: envelope)
    }

    func testingOpenProject(_ projectURL: URL, in controller: MainWindowController) {
        openProject(projectURL, in: controller)
    }

    func testingWaitForProjectOpen(in controller: MainWindowController) async {
        await controller.mainSplitViewController?.projectOpenTask?.value
    }

    func testingWaitForProjectRestoration() async {
        let tasks = mainWindowControllers.compactMap { $0.mainSplitViewController?.projectOpenTask }
        for task in tasks { await task.value }
    }

    func testingRehydrateCopiedProvenance(from sourceURL: URL, to destinationURL: URL) {
        rehydrateCopiedProvenance(from: sourceURL, to: destinationURL)
    }

    private func canQueueDocumentOpen(at url: URL) -> DocumentType? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            debugLog("openDocument: refusing missing file \(url.path)")
            return nil
        }

        guard FileManager.default.isReadableFile(atPath: url.path) else {
            debugLog("openDocument: refusing unreadable file \(url.path)")
            return nil
        }

        guard let type = DocumentType.detect(from: url) else {
            debugLog("openDocument: refusing unsupported file \(url.path)")
            return nil
        }

        return type
    }

    @discardableResult
    private func ensureMainWindowForDocumentOpen() -> MainWindowController {
        if let controller = mainWindowController {
            controller.showWindow(nil)
            NSApp.activate()
            return controller
        }

        welcomeWindowController?.close()
        welcomeWindowController = nil

        let controller = createAndShowMainWindow()
        NSApp.activate()
        return controller
    }

    internal func openDocument(at url: URL) -> Bool {
        guard let type = canQueueDocumentOpen(at: url) else {
            return false
        }

        if type == .lungfishProject {
            // A project opens in one window at most, so bring forward the window that has it or is opening it.
            if let existing = controllerShowingOrOpening(projectURL: url) {
                welcomeWindowController?.close()
                welcomeWindowController = nil
                existing.showWindow(nil)
                existing.window?.makeKeyAndOrderFront(nil)
                mainWindowController = existing
                NSApp.activate()
                return true
            }
            let controller = ensureMainWindowForDocumentOpen()
            openProject(url, in: controller)
            return true
        }

        return openDocument(at: url, type: type, in: ensureMainWindowForDocumentOpen())
    }

    private func openDocument(at url: URL, type: DocumentType, in controller: MainWindowController) -> Bool {
        guard let split = controller.mainSplitViewController else { return false }
        let projectGeneration = controller.projectSession.documentGeneration
        if controller.deferManualHaplotypeTransition(
            .bundleSwitch,
            mutation: { [weak self, weak controller] in
                guard let self, let controller,
                      controller.projectSession.documentGeneration == projectGeneration else { return }
                _ = self.openDocument(at: url, type: type, in: controller)
            }
        ) {
            return true
        }
        split.invalidatePendingSelectionDebounce(reason: "external document open")
        split.inspectorController.beginViewMemoryVisit(for: url)
        switch type {
        case .lungfishReferenceBundle:
            split.displayReferenceBundleViewportFromSidebar(at: url)
        case .lungfishMultipleSequenceAlignmentBundle:
            split.displayMultipleSequenceAlignmentBundleFromSidebar(at: url)
        case .lungfishPhylogeneticTreeBundle:
            split.displayPhylogeneticTreeBundleFromSidebar(at: url)
        case .lungfishPrimerAnalysisBundle:
            split.displayPrimerAnalysisBundleFromSidebar(at: url)
        case .lungfishMHCReferenceBundle:
            split.displayMHCReferenceBundleFromSidebar(at: url)
        default:
            split.loadExternalDocument(at: url)
        }
        return true
    }

    // MARK: - Menu Validation

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(openOnlineDocumentation(_:)) {
            return LungfishAppIdentity.current.documentationURL != nil
        }
        if menuItem.action == #selector(openReleaseNotes(_:)) {
            return LungfishAppIdentity.current.releaseHistoryURL != nil
        }
        // View > Reset View is enabled while the view on show differs from its starting view (VS U3). Tag 1000 is the sidebar
        if menuItem.action == #selector(resetViewSettingsToDefaults(_:)) { return activeMainWindowController(sender: menuItem)?.mainSplitViewController?.inspectorController.openViewDiffersFromItsStart ?? false }
        if menuItem.tag == 1000 {
            if let isSidebarVisible = activeMainWindowController()?.mainSplitViewController?.isSidebarVisible {
                menuItem.title = isSidebarVisible ? "Hide Sidebar" : "Show Sidebar"
            }
            return true
        }

        // Update Inspector menu item title based on state
        if menuItem.tag == 1001 {
            if let isInspectorVisible = activeMainWindowController()?.mainSplitViewController?.isInspectorVisible {
                menuItem.title = isInspectorVisible ? "Hide Inspector" : "Show Inspector"
            }
            return true
        }

        // Update DNA/RNA mode menu item state
        if menuItem.tag == 1002 {
            if let isRNAMode = activeMainWindowController()?.mainSplitViewController?.viewerController?.isRNAMode {
                menuItem.state = isRNAMode ? .on : .off
            }
            return true
        }

        if menuItem.action == #selector(checkForUpdates(_:)) {
            return canCheckForUpdatesHandler?() ?? false
        }

        if menuItem.action == #selector(increaseContentTextSize(_:))
            || menuItem.action == #selector(decreaseContentTextSize(_:))
            || menuItem.action == #selector(resetContentTextSize(_:)) {
            return canPerformContentTextSizeAction(menuItem.action)
        }

        // "Import VCF Variants..." is always enabled (auto-ingest creates bundle if needed)
        if menuItem.action == #selector(importVCFToBundle(_:)) {
            return true
        }

        // "Import BAM/CRAM Alignments..." requires a displayed or selected reference
        // bundle (either display route, or a mapping result's reference copy).
        if menuItem.action == #selector(importBAMToBundle(_:)) {
            return currentReferenceBundleURL(in: activeMainWindowController()) != nil
        }

        // Sample metadata requires a loaded bundle
        if menuItem.action == #selector(importSampleMetadataToBundle(_:)) {
            let hasBundle = activeMainWindowController()?.mainSplitViewController?.viewerController?.currentBundleURL != nil
            return hasBundle
        }

        if menuItem.action == #selector(showBAMVariantCalling(_:)) {
            // The bundle the viewer already holds for either display route or a
            // mapping result's reference copy. Validation runs each time a menu
            // opens, so it never decodes a manifest of its own.
            let bundle = heldReferenceBundle(in: activeMainWindowController())
            return canShowBAMVariantCalling(bundle: bundle)
        }

        if menuItem.action == #selector(showIQTreeInference(_:)) {
            let enabled = treeInferenceRequest(in: activeMainWindowController()) != nil
            menuItem.toolTip = enabled ? nil : Self.treeInferenceDisabledToolTip
            return enabled
        }

        if menuItem.action == #selector(showHaplotypeDefinitions(_:)) {
            return MainMenu.validateHaplotypeDefinitionsItem(menuItem, available: workflowFeatureAvailabilityProvider().hasHaplotypeDefinitions)
        }

        if menuItem.action == #selector(launchWorkflowFromMenu(_:))
            || menuItem.action == #selector(promptEnableWorkflowFromMenu(_:)) {
            return true
        }

        if menuItem.action == #selector(goToPosition(_:)) {
            let viewerController = activeMainWindowController()?
                .mainSplitViewController?
                .activeFullSequenceViewerController
            return canNavigateToPosition(viewerController: viewerController)
        }

        if menuItem.action == #selector(goToGene(_:)) {
            let viewerController = activeMainWindowController()?
                .mainSplitViewController?
                .activeFullSequenceViewerController
            return canNavigateToGene(viewerController: viewerController)
        }

        // Visible-region sequence operations require an active viewer.
        if menuItem.action == #selector(reverseComplement(_:))
            || menuItem.action == #selector(translate(_:))
            || menuItem.action == #selector(copySelectionFASTA(_:)) {
            guard let activeSequenceViewer = activeMainWindowController()?
                .mainSplitViewController?
                .activeFullSequenceViewerController else {
                return false
            }
            return activeSequenceViewer.viewerView.canRunSelectedSequenceFASTAOperation()
        }

        // Extract can bootstrap from the currently visible region, which
        // requires an active reference frame (not just a viewer instance).
        if menuItem.action == #selector(extractSelection(_:)) {
            let viewerController = activeMainWindowController()?
                .mainSplitViewController?
                .activeFullSequenceViewerController
            return canExtractSelection(viewerController: viewerController)
        }

        // Zoom actions require an active reference frame or MSA viewer.
        if menuItem.action == #selector(zoomIn(_:))
            || menuItem.action == #selector(zoomOut(_:))
            || menuItem.action == #selector(zoomToFit(_:))
            || menuItem.action == #selector(zoomReset(_:)) {
            let viewerController = activeMainWindowController()?
                .mainSplitViewController?
                .activeFullSequenceViewerController
            return canZoom(viewerController: viewerController)
        }

        // "Cancel All Operations" needs running operations
        if menuItem.action == #selector(cancelAllOperations(_:)) {
            return OperationCenter.shared.items.contains { $0.isCancellable }
        }

        // "Clear Completed" needs finished items
        if menuItem.action == #selector(clearCompletedOperations(_:)) {
            return OperationCenter.shared.items.contains { !$0.state.isActive }
        }

        // Storage preview requires a project successfully owned by the exact
        // originating window/session (filesystem fallback roots do not count).
        if menuItem.action == #selector(manageProjectStorage(_:)) {
            guard let controller = projectStorageOriginController(
                sender: menuItem
            ) else {
                return false
            }
            return successfullyOwnedProjectURL(for: controller) != nil
        }

        if menuItem.action == #selector(showWindowSizeDialog(_:)) {
            return activeMainWindowController()?.window != nil || NSApp.keyWindow != nil || NSApp.mainWindow != nil
        }

        if menuItem.action == #selector(newWindowForCurrentProject(_:)) {
            let controller = activeMainWindowController()
            return controller?.projectSession.projectURL != nil
                || controller?.mainSplitViewController?.sidebarController?.currentProjectURL != nil
        }

        // Export Sequences (FASTA/GenBank) — task E2 / AS1, AS32: disable
        // proactively rather than round-tripping to a runtime alert when
        // the sidebar selection has items but none of them are exportable
        // as sequences and no document is open in the viewer.
        if menuItem.action == #selector(exportFASTA(_:)) || menuItem.action == #selector(exportGenBank(_:)) {
            return canExportSequences()
        }

        // Export FASTQ — task E4 / AS15, AS32: disable proactively when the
        // sidebar selection has nothing exportable as a FASTQ bundle.
        if menuItem.action == #selector(exportFASTQ(_:)) {
            let rawSidebarSelection = activeMainWindowController()?.mainSplitViewController?.sidebarController?.selectedItems() ?? []
            return SidebarExportSelection(rawSidebarSelection, format: .fastq).hasExportableItems
        }

        // Export Annotations (GFF3) — task E4 / AS16, AS32: disable
        // proactively when there is no open document AND no sidebar
        // selection with annotation-exportable bundles.
        if menuItem.action == #selector(exportGFF3(_:)) {
            return canExportGFF3()
        }

        return true
    }

    /// Whether File > Export > Sequences (FASTA/GenBank) has anything to act
    /// on: either an exportable sidebar selection, or (with no sidebar
    /// selection at all) a currently open document with sequences.
    private func canExportSequences() -> Bool {
        let controller = activeMainWindowController()
        let rawSidebarSelection = controller?.mainSplitViewController?.sidebarController?.selectedItems() ?? []
        if !rawSidebarSelection.isEmpty {
            return SidebarExportSelection(rawSidebarSelection, format: .sequences).hasExportableItems
        }
        let currentDocument = controller?.mainSplitViewController?.viewerController?.currentDocument
        return !(currentDocument?.sequences.isEmpty ?? true)
    }

    private func projectStorageOriginController(
        sender: Any?
    ) -> MainWindowController? {
        if let view = sender as? NSView {
            return view.window?.windowController as? MainWindowController
        }
        if let window = sender as? NSWindow {
            return window.windowController as? MainWindowController
        }
        return (NSApp.keyWindow?.windowController as? MainWindowController)
            ?? (NSApp.mainWindow?.windowController as? MainWindowController)
    }

    private func successfullyOwnedProjectURL(
        for controller: MainWindowController
    ) -> URL? {
        guard let sessionURL = controller.projectSession.projectURL,
              let sidebarURL = controller.mainSplitViewController?
                .sidebarController?
                .currentProjectURL,
              ProjectSessionRegistry.canonicalProjectURL(sessionURL)
                == ProjectSessionRegistry.canonicalProjectURL(sidebarURL) else {
            return nil
        }
        return sessionURL
    }

    private func invalidateProjectStorage(
        for controller: MainWindowController
    ) {
        guard let window = controller.window else { return }
        let windowID = ObjectIdentifier(window)
        projectStorageBindingGenerations[windowID, default: 0] &+= 1
        projectStorageCoordinators.removeValue(forKey: windowID)?.invalidate()
    }

    func canNavigateToPosition(viewerController: ViewerViewController?) -> Bool {
        viewerController?.referenceFrame != nil
    }

    func canNavigateToGene(viewerController: ViewerViewController?) -> Bool {
        canNavigateToPosition(viewerController: viewerController)
            && viewerController?.annotationSearchIndex != nil
    }

    /// Extract Visible Region… needs an active reference frame to bootstrap
    /// its region from (mirrors currentVisibleViewportRegion()'s own guard
    /// in ViewerViewController+Extraction.swift).
    func canExtractSelection(viewerController: ViewerViewController?) -> Bool {
        viewerController?.referenceFrame != nil
    }

    /// Zoom In/Out/To Fit/Reset need either an active reference frame or an
    /// active MSA viewer to operate on (mirrors the guards in each
    /// ViewerViewController.zoom*() implementation).
    func canZoom(viewerController: ViewerViewController?) -> Bool {
        ViewerZoomAvailability.canZoom(viewerController: viewerController)
    }

    @objc public func showWindowSizeDialog(_ sender: Any?) {
        guard let window = mainWindowController?.window ?? NSApp.keyWindow ?? NSApp.mainWindow else {
            return
        }

        let controller = WindowSizeDialogController(parentWindow: window) { [weak self] in
            self?.windowSizeDialogController = nil
        }
        windowSizeDialogController = controller
        controller.beginSheet()
    }

}
