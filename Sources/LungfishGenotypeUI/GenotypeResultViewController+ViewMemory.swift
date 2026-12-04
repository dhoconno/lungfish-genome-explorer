// GenotypeResultViewController+ViewMemory.swift - The genotype result viewer keeps its view in the view memory store
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The genotype route configures the viewer after the host installs it (`ViewerViewController+Genotype.swift`), so the
// surface's load never knows the result and the viewer keeps its own view, as the reference viewer does
// (`ViewerViewController+ViewMemory.swift`). Each open reads the item, the store and an older bundle's own file off the
// main actor, a late restore applies only while the view is as the open showed it, and the visit's end keeps the view
// in the store. Nothing here writes into the bundle or the project, and nothing starts a tool, a write or a search
// (VS S4).

import AppKit
import LungfishIO
import LungfishKit
import LungfishWorkflow
import ObjectiveC

@MainActor private var genotypeViewMemoryStoreKey: UInt8 = 0
@MainActor private var genotypeViewMemorySessionKey: UInt8 = 0

/// The view the genotype result viewer keeps for one result.
///
/// Each field and its class (VS B2 to B9):
/// - `summaryViewMode`, Haplotype Calls or Genotype Matrix, and `layout`, the panel layout, are presentation and come
///   back on any data key. The result's presentation policy still normalizes them, so a result that cannot show the
///   kept mode shows its own, as at the base.
/// - `cellColorMode` and `hideFilteredHighlights`, the Cell Color picker and the highlight switch, are presentation and
///   come back on any data key. They colour cells and hide no row.
/// - `supportDenominator` and `matrixPercentDenominator`, the two percent bases, are settings that change values
///   (VS B6). They come back only on an equal data key, and the viewport then says so in one line (word 5c) until
///   the person changes them or uses Reset View. On another key they start at the open's values, and the line of
///   word 2 names the filters when a kept basis differed.
///
/// The eleven count filters of the Inspector (the low-support switch and its percent, the minimum reads, the matrix
/// minimums and prevalence, the row and sample filter texts, diagnostic alleles only, the ancillary loci and the
/// included loci) hide rows and loci, so they are settings too (VS B6, VS-GENO-REST). They come back only on an equal
/// data key, as one group, and the viewport shows one line of word 5 while a restored one differs from its default.
/// One `ViewMemoryFilterLineView` shows one form at a time (BIO ruling 1), so that line sits at the top, where
/// words 2 and 3 never show beside a restored view, and the line of the bases keeps the foot. The cohort flag only
/// labels samples and is not kept.
///
/// The older in-bundle file also holds `viewMode`, `panelLayout`, `cardDensity` and `cardDensityThreshold`, which no
/// control of the viewer reads, so only its `preferredSummaryViewMode` is taken. It holds no count filter.
struct GenotypeViewMemory: ViewMemoryState {
    static var kind: String { SurfaceKind.bundle(.genotypeResult).description }
    static var schemaVersion: Int { 2 }

    var summaryViewMode: String
    var layout: String
    var cellColorMode = GenotypeResultCellColorMode.support.rawValue
    var hideFilteredHighlights = true
    var supportDenominator = ONTGenotypeSupportDenominator.viewedLocus.rawValue
    var matrixPercentDenominator = ONTGenotypeSupportDenominator.viewedLocus.rawValue

    /// The eleven count filters as the display state holds them. All or none: a record written before they were kept
    /// has none, and a view with `hideLowSupport` nil leaves the filters as the open shows them.
    var hideLowSupport: Bool?
    var minimumSupportPercent: Double?
    var minimumReads: Int?
    var matrixMinimumReads: Int?
    var matrixMinimumPercent: Double?
    var matrixMinimumPrevalencePercent: Double?
    var matrixRowFilterText: String?
    var matrixSampleFilterText: String?
    var diagnosticAllelesOnly: Bool?
    var showsAncillaryLoci: Bool?
    var includedLoci: [String]?

    /// The divider, which is presentation and comes back on any data key, and the animal selected in Haplotype Calls,
    /// which comes back by its id on any data key while its row shows (VS B4). Both are optional, so an older record
    /// still decodes and the schema stays 2.
    var split: SplitPositionMemory?
    var selectedAnimalID: String?

    /// The two percent bases, which need an equal data key.
    var bases: [String] { [supportDenominator, matrixPercentDenominator] }

    /// This view with the percent bases of `other` and none of the count filters, which need an equal data key too.
    func withBases(of other: GenotypeViewMemory) -> GenotypeViewMemory {
        var view = self
        view.supportDenominator = other.supportDenominator
        view.matrixPercentDenominator = other.matrixPercentDenominator
        view.hideLowSupport = nil
        return view
    }

    /// Takes the count filters of a display state.
    mutating func takeFilters(from state: GenotypeResultDisplayState) {
        hideLowSupport = state.hideLowSupport
        minimumSupportPercent = state.minimumSupportPercent
        minimumReads = state.minimumReads
        matrixMinimumReads = state.matrixMinimumReads
        matrixMinimumPercent = state.matrixMinimumPercent
        matrixMinimumPrevalencePercent = state.matrixMinimumPrevalencePercent
        matrixRowFilterText = state.matrixRowFilterText
        matrixSampleFilterText = state.matrixSampleFilterText
        diagnosticAllelesOnly = state.diagnosticAllelesOnly
        showsAncillaryLoci = state.showsAncillaryLoci
        includedLoci = state.includedLoci?.sorted()
    }

    /// The display state with the kept count filters, or the state itself when this view holds none.
    func applyingFilters(to state: GenotypeResultDisplayState) -> GenotypeResultDisplayState {
        guard let hideLowSupport, let minimumSupportPercent, let minimumReads, let matrixMinimumReads,
              let matrixMinimumPercent, let matrixMinimumPrevalencePercent, let matrixRowFilterText,
              let matrixSampleFilterText, let diagnosticAllelesOnly, let showsAncillaryLoci else { return state }
        var state = state
        state.hideLowSupport = hideLowSupport
        state.minimumSupportPercent = minimumSupportPercent
        state.minimumReads = minimumReads
        state.matrixMinimumReads = matrixMinimumReads
        state.matrixMinimumPercent = matrixMinimumPercent
        state.matrixMinimumPrevalencePercent = matrixMinimumPrevalencePercent
        state.matrixRowFilterText = matrixRowFilterText
        state.matrixSampleFilterText = matrixSampleFilterText
        state.diagnosticAllelesOnly = diagnosticAllelesOnly
        state.showsAncillaryLoci = showsAncillaryLoci
        state.includedLoci = includedLoci.map(Set.init)
        return state
    }
}

/// What an open reads off the main actor: where the result lives, its data key, the kept view, and an older bundle's
/// own file while the item has no entry and no retire mark (the revisit of plan decision S11).
struct GenotypeViewMemoryRead: Sendable {
    var item: ViewMemoryItem?
    var key: ViewMemoryKey?
    var dataKey: String?
    var kept: ViewMemoryRestorable<GenotypeViewMemory> = .nothing
    var olderFile: GenotypeResultViewState?

    /// Reads the disk and the store, so it runs off the main actor (SWIFT 2).
    static func read(bundleURL: URL, store: ViewMemoryStore) -> GenotypeViewMemoryRead {
        let item = ViewMemoryItem.read(at: bundleURL)
        if item.projectRoot == nil { store.loadLoose() }
        let key = store.key(for: item)
        let kept = key.map { store.restorable(GenotypeViewMemory.self, for: $0, folder: item.folder) } ?? .nothing
        // An older bundle's own file is a starting view only while the item has no entry and no retire mark.
        let olderFile = key.flatMap {
            store.hasRecord(for: $0) ? nil : GenotypeAnnotationStore.olderViewState(inBundleAt: bundleURL)
        }
        return GenotypeViewMemoryRead(
            item: item, key: key, dataKey: dataKey(ofBundleAt: bundleURL), kept: kept, olderFile: olderFile)
    }

    /// The summary mode the store keeps for this folder, else the older bundle file's.
    var storedSummaryViewMode: String? {
        if case .view(let view, _, _) = kept { return view.summaryViewMode }
        return olderFile?.preferredSummaryViewMode
    }

    /// The data key of VS B1: the name, size and modification time of each file directly in the bundle other than the
    /// annotation sidecar and its record, which an edit rewrites while the data stays. A rerun changes it. Nil when
    /// the bundle cannot be listed, so it never compares equal. No field of item 1 depends on it.
    static func dataKey(ofBundleAt bundleURL: URL) -> String? {
        let skipped: Set<String> = [
            GenotypeAnnotationSidecar.filename,
            ProvenanceRecorder.fileSidecarURL(for: bundleURL.appendingPathComponent(GenotypeAnnotationSidecar.filename))
                .lastPathComponent,
        ]
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: bundleURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return nil }
        var parts = ["genotype v1"]
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where !skipped.contains(url.lastPathComponent) {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            guard values.isRegularFile == true else { continue }
            let stamp = values.contentModificationDate?.timeIntervalSince1970 ?? -1
            parts.append("\(url.lastPathComponent) \(values.fileSize ?? -1) \(stamp)")
        }
        return parts.joined(separator: "\n")
    }
}

/// One visit of the viewer to a result.
@MainActor
final class GenotypeViewMemorySession {
    let store: ViewMemoryStore
    let bundleURL: URL
    /// The view the open showed, which a late restore must still find, so a change made before it stays (VS A2).
    let opening: GenotypeViewMemory
    /// The view a capture compares with, so a view equal to it is not kept (VS S3).
    var start: GenotypeViewMemory
    var read: GenotypeViewMemoryRead?
    var applied = false
    var resetBeforeApply = false
    /// A person changed the view before the restore ran, so it is kept when the restore lands.
    var changedBeforeApply = false
    var line: ViewMemoryResetLineView?
    /// The line of word 5c while restored percent bases show, and the bases it stands for.
    var settingsLine: ViewMemoryFilterLineView?
    var restoredBases: [String]?
    /// The line of word 5 while a restored count filter hides rows, and the view that restored it.
    var filtersLine: ViewMemoryFilterLineView?
    var restoredFilters: GenotypeViewMemory?
    /// The divider the restore brought, which the split's first position takes in place of the default.
    var restoredSplit: SplitPositionMemory?
    /// The summary mode the store or an older bundle's file brought, which a malformed analysis's fallback matrix
    /// never replaces (BIO SF-1).
    var storedMode: String?
    var task: Task<Void, Never>?

    init(store: ViewMemoryStore, bundleURL: URL, opening: GenotypeViewMemory) {
        self.store = store
        self.bundleURL = bundleURL
        self.opening = opening
        start = opening
    }
}

extension GenotypeResultViewController {
    /// The store the route hands the viewer, the window's surface host's store in the app and a test's own store in a
    /// test. Nil keeps nothing.
    public var viewMemoryStore: ViewMemoryStore? {
        get { objc_getAssociatedObject(self, &genotypeViewMemoryStoreKey) as? ViewMemoryStore }
        set { objc_setAssociatedObject(self, &genotypeViewMemoryStoreKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// The visit on show, nil when the viewer keeps nothing.
    var viewMemory: GenotypeViewMemorySession? {
        get { objc_getAssociatedObject(self, &genotypeViewMemorySessionKey) as? GenotypeViewMemorySession }
        set { objc_setAssociatedObject(self, &genotypeViewMemorySessionKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// Whether the open's restore has run, for a test to wait on.
    var viewMemoryIsSettled: Bool { viewMemory?.applied ?? true }

    /// The view the open shows before the store's view lands: the sidecar's choice, else the result's default. It
    /// reads no file, since the older in-bundle file is read off the main actor.
    func initialSummaryViewMode(for result: ONTGenotypeResultBundleData) -> GenotypeSummaryViewMode {
        if let rawValue = annotationStore?.startingViewState.preferredSummaryViewMode,
           let mode = GenotypeSummaryViewMode(rawValue: rawValue) {
            return normalizedDisplayState(GenotypeResultDisplayState(viewportLens: .summary, summaryViewMode: mode))
                .summaryViewMode
        }
        return defaultSummaryViewMode(for: result)
    }

    /// The mode a refresh of the same result keeps, so an AI haplotype revision does not drop the visit's choice. Nil
    /// for another result, no visit, or the mode the open itself showed, which follows the new shape (SWIFT SF-1).
    func visitSummaryViewMode(for result: ONTGenotypeResultBundleData) -> GenotypeSummaryViewMode? {
        guard let session = viewMemory, session.bundleURL == result.bundleURL else { return nil }
        let mode = captureViewMemory().summaryViewMode
        // Only a mode the person chose, or a kept view brought back, stays. The mode the open itself showed follows
        // the new shape of the result, as at the base.
        guard mode != session.opening.summaryViewMode, let kept = GenotypeSummaryViewMode(rawValue: mode) else { return nil }
        return normalizedDisplayState(GenotypeResultDisplayState(viewportLens: .summary, summaryViewMode: kept)).summaryViewMode
    }

    /// Whether the view differs from the view the visit started from, which enables View > Reset View (VS U3).
    public var viewMemoryDiffersFromStart: Bool {
        guard let session = viewMemory else { return false }
        return captureViewMemory() != session.start
    }

    /// The view as the viewer holds it now. A fallback the policy shows in place of a kept choice is never taken as a
    /// person's choice, as at the base.
    func captureViewMemory() -> GenotypeViewMemory {
        var mode = displayState.summaryViewMode.rawValue
        if presentationPolicy?.persistencePolicy == .preserveStoredPreference, let session = viewMemory {
            mode = session.storedMode ?? session.start.summaryViewMode
        }
        var view = GenotypeViewMemory(
            summaryViewMode: mode, layout: displayState.layout.rawValue, cellColorMode: displayState.cellColorMode.rawValue,
            hideFilteredHighlights: displayState.hideFilteredHighlights,
            supportDenominator: displayState.supportDenominator.rawValue,
            matrixPercentDenominator: displayState.matrixPercentDenominator.rawValue)
        view.takeFilters(from: displayState)
        view.split = splitToKeep()
        // Only the animal of Haplotype Calls is kept. The matrix and the review lens keep no selection (review R8).
        if selectedLens == .summary, displayState.summaryViewMode == .outline {
            view.selectedAnimalID = currentSelectedSample
        }
        return view
    }

    /// A person's change through `applyDisplayState`, the path of the viewport's controls and the Inspector. It keeps
    /// the view at once, so a quit with no switch finds it, and a change of a restored percent basis ends its line.
    func noteViewMemoryChange() {
        guard let session = viewMemory else { return }
        if let restored = session.restoredBases, captureViewMemory().bases != restored { clearSettingsLine(in: session) }
        if let restored = session.restoredFilters, restored.applyingFilters(to: displayState) != displayState {
            clearFiltersLine(in: session)
        }
        keepViewMemory()
    }

    /// Starts a visit after the configure, and reads off the main actor.
    func beginViewMemoryVisit(for result: ONTGenotypeResultBundleData) {
        guard let store = viewMemoryStore else { return }
        let bundleURL = result.bundleURL
        let session = GenotypeViewMemorySession(store: store, bundleURL: bundleURL, opening: captureViewMemory())
        viewMemory = session
        observeViewMemoryEnds()
        session.task = Task { [weak self] in
            let read = await Task.detached(priority: .userInitiated) {
                GenotypeViewMemoryRead.read(bundleURL: bundleURL, store: store)
            }.value
            guard let self, self.viewMemory === session, !Task.isCancelled else { return }
            session.read = read
            self.applyViewMemory(session)
        }
    }

    private func applyViewMemory(_ session: GenotypeViewMemorySession) {
        guard !session.applied, let read = session.read else { return }
        session.applied = true
        if session.resetBeforeApply {
            // Reset View ran before the read landed, so the reset stands and the retire mark is left now.
            if let key = read.key { session.store.reset(key, kind: GenotypeViewMemory.kind, folder: read.item?.folder) }
            if session.changedBeforeApply { keepViewMemory() }
            return
        }
        // A late restore applies only while the view is as the open showed it, so a change made before it stays.
        guard captureViewMemory() == session.opening else {
            // A person changed the view first. It stays, and the change that could not be kept before is kept now,
            // with the kept summary mode in place of a malformed analysis's fallback (BIO SF-1).
            session.storedMode = read.storedSummaryViewMode
            if session.changedBeforeApply { keepViewMemory() }
            return
        }
        switch read.kept {
        case .view(let kept, let keptDataKey, _):
            session.storedMode = kept.summaryViewMode
            // The percent bases change values, so they come back only on the data they were set on (VS B6).
            guard keptDataKey != nil, keptDataKey == read.dataKey else {
                let filtersKept = kept.applyingFilters(to: displayState) != displayState
                restoreViewMemory(kept.withBases(of: session.opening))
                if kept.bases != session.opening.bases || filtersKept, let words = ViewMemoryWords.dataChanged(.filters) {
                    showViewMemoryLine(words, in: session)
                }
                return
            }
            restoreViewMemory(kept)
            if captureViewMemory().bases != session.opening.bases { showSettingsLine(in: session) }
            if countFiltersDifferFromDefaults { showFiltersLine(in: session) }
        case .folderChanged:
            showViewMemoryLine(ViewMemoryWords.viewReset, in: session)
            fallthrough
        case .nothing:
            guard let older = read.olderFile?.preferredSummaryViewMode else { return }
            session.storedMode = older
            // An older bundle's look is a starting view, never a person's choice (VS S3).
            var view = session.opening
            view.summaryViewMode = older
            restoreViewMemory(view)
            session.start = captureViewMemory()
        }
    }

    /// Applies a kept view through the programmatic path, which writes nothing, and tells the Inspector.
    private func restoreViewMemory(_ kept: GenotypeViewMemory) {
        var state = displayState
        if let mode = GenotypeSummaryViewMode(rawValue: kept.summaryViewMode) { state.summaryViewMode = mode }
        if let layout = GenotypeResultPanelLayout(rawValue: kept.layout) { state.layout = layout }
        if let color = GenotypeResultCellColorMode(rawValue: kept.cellColorMode) { state.cellColorMode = color }
        state.hideFilteredHighlights = kept.hideFilteredHighlights
        if let basis = ONTGenotypeSupportDenominator(rawValue: kept.supportDenominator) { state.supportDenominator = basis }
        if let basis = ONTGenotypeSupportDenominator(rawValue: kept.matrixPercentDenominator) {
            state.matrixPercentDenominator = basis
        }
        state = kept.applyingFilters(to: state)
        if state != displayState {
            applyDisplayStateImmediately(state)
            onDisplayStateChanged?(displayState)
        }
        restoreSplit(kept.split)
        restoreSelection(kept.selectedAnimalID)
    }

    /// Keeps the view as it stands for the result on show, in the store and never in the bundle (VS S1, S3).
    func keepViewMemory() {
        guard let session = viewMemory else { return }
        guard session.applied else {
            session.changedBeforeApply = true
            return
        }
        guard let read = session.read, let key = read.key else { return }
        session.store.keep(
            captureViewMemory(), startingView: session.start, for: key, dataKey: read.dataKey, folder: read.item?.folder)
    }

    /// Ends the visit: keeps the view, then removes the line. Every removal and every reconfigure calls it.
    func leaveViewMemory() {
        guard let session = viewMemory else { return }
        keepViewMemory()
        session.task?.cancel()
        session.line?.removeFromSuperview()
        session.settingsLine?.removeFromSuperview()
        session.filtersLine?.removeFromSuperview()
        setViewMemoryLineRoom(top: 0, bottom: 0)
        viewMemory = nil
    }

    /// Reset View for the result on show. It writes and deletes nothing in the bundle. It shows the view the open
    /// showed and leaves the item's retire mark, so an older bundle's own file is not read again and the reset is not
    /// undone at the next open (the revisit of plan decision S11).
    public func resetViewMemory() {
        guard let session = viewMemory else { return }
        restoreViewMemory(session.opening)
        session.start = captureViewMemory()
        session.line?.removeFromSuperview()
        session.line = nil
        setViewMemoryLineRoom(top: 0)
        clearSettingsLine(in: session)
        clearFiltersLine(in: session)
        guard session.applied else {
            session.resetBeforeApply = true
            return
        }
        guard let read = session.read, let key = read.key else { return }
        session.store.reset(key, kind: GenotypeViewMemory.kind, folder: read.item?.folder)
    }

    /// Shows word 2 or 3 at the top of the viewport. The viewer's controls and content follow the top safe area, so
    /// the line's height there moves them below it and it covers nothing (BIO SF-2).
    ///
    /// The line's bottom is the safe-area top, so it fills its room right below the band the view inherits. The
    /// surface keeps the default pin at the container's edge, which in the main window is under the title bar and
    /// toolbar, and a line at the view's own top sat there unseen (2026.11.17 walk, F5 C, VS-GENO-LINE). With no
    /// toolbar the band is empty and the line is at the top. Its height comes from its own words, so the room set from
    /// it moves the line and changes no size: no constraint loop.
    private func showViewMemoryLine(_ words: String, in session: GenotypeViewMemorySession) {
        session.line?.removeFromSuperview()
        setViewMemoryLineRoom(top: 0)
        let line = ViewMemoryResetLineView(words: words)
        view.addSubview(line)
        NSLayoutConstraint.activate([
            line.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            line.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        view.layoutSubtreeIfNeeded()
        setViewMemoryLineRoom(top: line.fittingSize.height)
        session.line = line
        NSAccessibility.post(element: line.label, notification: .announcementRequested, userInfo: [
            .announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// Shows word 5c at the foot of the viewport while restored percent bases differ from the open's, since the
    /// bases show only in the Inspector (VS B6). It announces once and starts nothing (VS S4).
    private func showSettingsLine(in session: GenotypeViewMemorySession) {
        let line = session.settingsLine ?? ViewMemoryFilterLineView()
        if session.settingsLine == nil {
            view.addSubview(line)
            NSLayoutConstraint.activate([
                line.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                line.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                line.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
            session.settingsLine = line
        }
        session.restoredBases = captureViewMemory().bases
        line.showRestored(.changesValues)
        // The content host's foot follows the bottom safe area, so the line's height there keeps the last row and the
        // matrix's own foot above it (BIO SF-2).
        view.layoutSubtreeIfNeeded()
        setViewMemoryLineRoom(bottom: line.fittingSize.height)
    }

    /// The person changed a restored basis, or Reset View ran, so the line and its room go.
    private func clearSettingsLine(in session: GenotypeViewMemorySession) {
        session.settingsLine?.clear()
        session.restoredBases = nil
        setViewMemoryLineRoom(bottom: 0)
    }

    /// Whether a count filter on show differs from the default Reset View returns it to.
    private var countFiltersDifferFromDefaults: Bool {
        var defaults = captureViewMemory()
        defaults.takeFilters(from: GenotypeResultDisplayState())
        // Showing the ancillary loci shows more loci and hides none, so on its own it shows no line.
        defaults.showsAncillaryLoci = displayState.showsAncillaryLoci
        return defaults.applyingFilters(to: displayState) != displayState
    }

    /// Shows word 5 at the top of the viewport while a restored count filter hides rows (VS B6). The foot holds the
    /// line of the restored bases, and one line shows one form (BIO ruling 1). The top is free then, since words 2
    /// and 3 show only when no view was restored. It announces once and starts nothing (VS S4).
    private func showFiltersLine(in session: GenotypeViewMemorySession) {
        let line = ViewMemoryFilterLineView()
        view.addSubview(line)
        NSLayoutConstraint.activate([
            line.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            line.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        line.showRestored(.hiddenWithoutCount(kind: "Genotype", noun: "rows"))
        view.layoutSubtreeIfNeeded()
        setViewMemoryLineRoom(top: line.fittingSize.height)
        session.filtersLine = line
        session.restoredFilters = captureViewMemory()
    }

    /// The person changed a restored filter, or Reset View ran, so the line and its room go.
    private func clearFiltersLine(in session: GenotypeViewMemorySession) {
        guard let line = session.filtersLine else { return }
        line.removeFromSuperview()
        session.filtersLine = nil
        session.restoredFilters = nil
        setViewMemoryLineRoom(top: 0)
    }

    /// Sets the room a line takes at the top or the foot of the viewport as an additional safe area inset.
    private func setViewMemoryLineRoom(top: CGFloat? = nil, bottom: CGFloat? = nil) {
        guard isViewLoaded else { return }
        var insets = view.additionalSafeAreaInsets
        if let top { insets.top = top }
        if let bottom { insets.bottom = bottom }
        view.additionalSafeAreaInsets = insets
    }

    /// Keeps the view when the window closes or the app quits, since nothing removes the viewer on those ways out, and
    /// at the quit writes the store before the app ends (VS S1).
    private func observeViewMemoryEnds() {
        let center = NotificationCenter.default
        for name in [NSWindow.willCloseNotification, NSApplication.willTerminateNotification] {
            center.removeObserver(self, name: name, object: nil)
            center.addObserver(self, selector: #selector(viewMemoryWillEnd(_:)), name: name, object: nil)
        }
    }

    @objc private func viewMemoryWillEnd(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window !== view.window { return }
        keepViewMemory()
        if notification.name == NSApplication.willTerminateNotification {
            viewMemory?.store.flushSynchronously()
        }
    }
}

// MARK: - The divider and the selected animal (review X11-2, R7 and R8)

extension GenotypeResultViewController {
    /// The kept divider as the extent the split's first position takes in place of the default, until the split has a
    /// position. The coordinator places it once the split has a size, so no timer waits and no later layout pass undoes
    /// it. It is an extent, since the default extent of the side-by-side layouts wins over a fraction.
    var keptSplitExtent: CGFloat? {
        guard !splitCoordinator.didSetInitialSplitPosition, let kept = viewMemory?.restoredSplit,
              kept.isVertical == splitView.isVertical, let first = kept.fractions.first else { return nil }
        return round(CGFloat(first) * (splitView.isVertical ? splitView.bounds.width : splitView.bounds.height))
    }

    /// The divider as the person left it, or nil while it stands where the viewer put it, so a visit that moved nothing
    /// keeps its starting view. Before the split has a position it is what the restore gave it.
    func splitToKeep() -> SplitPositionMemory? {
        let restored = viewMemory?.restoredSplit
        guard splitCoordinator.didSetInitialSplitPosition, let current = splitView.captureViewMemory(),
              current.fractions.count == 1 else { return restored }
        let kept = restored?.isVertical == splitView.isVertical ? restored : nil
        let extent = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        let layout = displayState.layout
        let minimum = minimumSplitExtents()
        // Where the coordinator put the divider: the kept share, else the default, within the minimums.
        let placed = SplitPaneSizing.clampedDividerPosition(
            proposed: kept.map { round(CGFloat($0.fractions[0]) * extent) }
                ?? defaultLeadingExtent(for: layout) ?? round(extent * defaultLeadingFraction(for: layout)),
            containerExtent: max(0, extent - splitView.dividerThickness),
            minimumLeadingExtent: minimum.leading, minimumTrailingExtent: minimum.trailing)
        return abs(CGFloat(current.fractions[0]) * extent - placed) <= 2 ? kept : current
    }

    /// Puts the divider where the view keeps it, or where the viewer puts it when the view keeps none. A split that has
    /// a position takes its first position again at the next layout pass, through the coordinator.
    func restoreSplit(_ kept: SplitPositionMemory?) {
        let usable = kept.flatMap { $0.isVertical == splitView.isVertical && $0.fractions.count == 1 ? $0 : nil }
        let shown = splitToKeep()
        viewMemory?.restoredSplit = usable
        guard splitCoordinator.didSetInitialSplitPosition, usable != shown else { return }
        splitCoordinator.invalidateInitialSplitPosition()
        view.needsLayout = true
    }

    /// Selects the kept animal while its row shows in Haplotype Calls, through the path of a row click, which also
    /// selects the outline's row. A missing animal is dropped and no other row is selected (VS B4). A view that keeps
    /// none clears the selection and the outline's. The matrix and the review lens are left alone, so a restore shows
    /// no call evidence (VS S4).
    func restoreSelection(_ animalID: String?) {
        guard selectedLens == .summary, displayState.summaryViewMode == .outline,
              animalID != currentSelectedSample else { return }
        guard let animalID else {
            showEmptySelection()
            syncOutlineReviewSelection()
            return
        }
        handleOutlineRowSelected(animalID)
    }
}
