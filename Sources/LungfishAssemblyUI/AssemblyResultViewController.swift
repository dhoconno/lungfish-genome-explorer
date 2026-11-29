// AssemblyResultViewController.swift - Classifier-style assembly contig viewport
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import LungfishCore
import LungfishWorkflow
import LungfishKit

protocol AssemblyContigCatalogProviding: Sendable {
    func records() async throws -> [AssemblyContigRecord]
    func sequenceFASTA(for name: String, lineWidth: Int) async throws -> String
    func selectionSummary(for names: [String]) async throws -> AssemblyContigSelectionSummary
}

extension AssemblyContigCatalog: AssemblyContigCatalogProviding {}

@MainActor
public final class AssemblyResultViewController: NSViewController {
    enum BlastSelectionLimit {
        static let maxContigs = 50
    }

    private enum EmptyStateCopy {
        static let noContigs = "Assembly completed, but no contigs were generated."
    }

    private(set) var currentResult: AssemblyResult?
    /// The contigs file's stamp when the table and catalog were loaded, nil until they are (BIO-ASSEMBLY-REPLACED).
    private(set) var heldContigsStamp: [String]?
    public var onBlastVerification: ((BlastRequest) -> Void)?
    public var onExtractSequenceRequested: (([String], String) -> Void)? {
        didSet { refreshContextMenu() }
    }
    public var onExportFASTARequested: (([String], String) -> Void)? {
        didSet { refreshContextMenu() }
    }
    public var onCreateBundleRequested: (([String], String) -> Void)? {
        didSet { refreshContextMenu() }
    }
    public var onRunOperationRequested: (([String]) -> Void)? {
        didSet {
            refreshContextMenu()
        }
    }
    var warningPresenter: ((String, String) -> Void)?
    var failurePresenter: ((FailureReport) -> Void)?

    private let summaryStrip = AssemblySummaryStrip()
    let splitView = TrackedDividerSplitView()
    private let tableContainer = NSView()
    let detailContainer = NSView()
    let contigTableView = AssemblyContigTableView()
    private let emptyStateView = NSView()
    private let emptyStateLabel = NSTextField(wrappingLabelWithString: EmptyStateCopy.noContigs)
    let detailPane = AssemblyContigDetailPane()
    private let actionBar = AssemblyActionBar()
    let splitCoordinator = TwoPaneTrackedSplitCoordinator()
    let materializationAction = AssemblyContigMaterializationAction()

    private var savePanelPresenter: SavePanelPresenting = DefaultSavePanelPresenter()
    private var scalarPasteboard: PasteboardWriting = DefaultPasteboard()

    var catalogLoader: @Sendable (AssemblyResult) async throws -> any AssemblyContigCatalogProviding = { result in
        try await AssemblyContigCatalog(result: result)
    }

    private var catalog: (any AssemblyContigCatalogProviding)?
    private var allRecords: [AssemblyContigRecord] = []
    var selectedContigNames: [String] = [] { didSet { scheduleSavedBlastRestore(); updateBlastRerunRule() } }
    var loadTask: Task<Void, Never>?
    private var loadGeneration = 0
    private var selectionGeneration = 0

    private var contextMenu = NSMenu()
    private var splitViewBottomConstraint: NSLayoutConstraint?
    var blastDrawerContainer: BlastResultsDrawerContainerView?
    private var blastDrawerHeightConstraint: NSLayoutConstraint?
    private(set) var isBlastDrawerOpen = false
    let savedBlastRestorer = SavedBlastSearchRestorer()
    private var contentTypographyObservation: AssemblyContentTypographyObservation?
    private var preferredFontProvider: any ContentPreferredFontProviding =
        AppKitContentPreferredFontProvider()
#if DEBUG
    private var typographyApplicationCount = 0
#endif

    public override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.setAccessibilityElement(true)
        root.setAccessibilityRole(.group)
        root.setAccessibilityLabel("Assembly result viewport")
        root.setAccessibilityIdentifier("assembly-result-view")
        view = root

        setupContainers()
        setupSplitView()
        setupActionBar()
        layoutSubviews()
        wireCallbacks()
        applyLayoutPreference()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(layoutPreferenceDidChange),
            name: .assemblyLayoutSwapRequested,
            object: nil
        )
        applyContentTypography()
        contentTypographyObservation = AssemblyContentTypographyObservation { [weak self] in
            self?.applyContentTypography()
        }
    }

    public override func viewDidLayout() {
        super.viewDidLayout()
        guard splitCoordinator.needsInitialSplitValidation else { return }
        scheduleInitialSplitValidationIfNeeded()
    }

    isolated deinit {
        contentTypographyObservation?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    private func setupContainers() {
        [tableContainer, detailContainer, summaryStrip, actionBar, splitView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }

        refreshContextMenu()
        contigTableView.translatesAutoresizingMaskIntoConstraints = false
        contigTableView.tableContextMenu = contextMenu
        tableContainer.addSubview(contigTableView)

        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.isHidden = true
        emptyStateView.setAccessibilityElement(true)
        emptyStateView.setAccessibilityRole(.group)
        emptyStateView.setAccessibilityLabel("Assembly empty state")
        emptyStateView.setAccessibilityIdentifier("assembly-result-empty-state")
        tableContainer.addSubview(emptyStateView)

        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyStateLabel.alignment = .center
        emptyStateLabel.lineBreakMode = .byWordWrapping
        emptyStateLabel.maximumNumberOfLines = 0
        emptyStateLabel.textColor = .secondaryLabelColor
        emptyStateLabel.setAccessibilityIdentifier("assembly-result-empty-state-message")
        emptyStateView.addSubview(emptyStateLabel)

        detailPane.translatesAutoresizingMaskIntoConstraints = false
        detailContainer.addSubview(detailPane)
        setDetailPaneVisible(false)

        NSLayoutConstraint.activate([
            contigTableView.topAnchor.constraint(equalTo: tableContainer.topAnchor),
            contigTableView.leadingAnchor.constraint(equalTo: tableContainer.leadingAnchor),
            contigTableView.trailingAnchor.constraint(equalTo: tableContainer.trailingAnchor),
            contigTableView.bottomAnchor.constraint(equalTo: tableContainer.bottomAnchor),

            emptyStateView.topAnchor.constraint(equalTo: tableContainer.topAnchor),
            emptyStateView.leadingAnchor.constraint(equalTo: tableContainer.leadingAnchor),
            emptyStateView.trailingAnchor.constraint(equalTo: tableContainer.trailingAnchor),
            emptyStateView.bottomAnchor.constraint(equalTo: tableContainer.bottomAnchor),

            emptyStateLabel.centerXAnchor.constraint(equalTo: emptyStateView.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: emptyStateView.centerYAnchor),
            emptyStateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: emptyStateView.leadingAnchor, constant: 24),
            emptyStateLabel.trailingAnchor.constraint(lessThanOrEqualTo: emptyStateView.trailingAnchor, constant: -24),
            emptyStateLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 420),

            detailPane.topAnchor.constraint(equalTo: detailContainer.topAnchor),
            detailPane.leadingAnchor.constraint(equalTo: detailContainer.leadingAnchor),
            detailPane.trailingAnchor.constraint(equalTo: detailContainer.trailingAnchor),
            detailPane.bottomAnchor.constraint(equalTo: detailContainer.bottomAnchor),
        ])
    }

    private func setupSplitView() {
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.delegate = self
        splitView.isVertical = true
        splitView.addArrangedSubview(tableContainer)
        splitView.addArrangedSubview(detailContainer)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
    }

    private func applyContentTypography() {
        emptyStateLabel.font = ContentTypography.current(
            preferredFontProvider: preferredFontProvider
        ).font(for: .emphasizedBody)
        view.needsLayout = true
#if DEBUG
        typographyApplicationCount += 1
#endif
    }

    private func setContentPreferredFontProvider(
        _ provider: any ContentPreferredFontProviding
    ) {
        preferredFontProvider = provider
        summaryStrip.setContentPreferredFontProvider(provider)
        detailPane.setContentPreferredFontProvider(provider)
        contigTableView.setContentPreferredFontProvider(provider)
        guard isViewLoaded else { return }
        applyContentTypography()
    }

    private func setupActionBar() {
        actionBar.onBlast = { [weak self] in self?.performBlastSelected() }
        actionBar.onCopy = { [weak self] in self?.performCopySelectedFASTA() }
        actionBar.onExport = { [weak self] in self?.performExportSelectedFASTA() }
        actionBar.onBundle = { [weak self] in self?.performCreateBundle() }
        actionBar.setSelectionCount(0)
    }

    private func layoutSubviews() {
        view.addSubview(summaryStrip)
        view.addSubview(splitView)
        view.addSubview(actionBar)

        NSLayoutConstraint.activate([
            summaryStrip.topAnchor.constraint(equalTo: view.topAnchor),
            summaryStrip.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            summaryStrip.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            splitView.topAnchor.constraint(equalTo: summaryStrip.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            actionBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            actionBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            actionBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let bottomConstraint = splitView.bottomAnchor.constraint(equalTo: actionBar.topAnchor)
        bottomConstraint.isActive = true
        splitViewBottomConstraint = bottomConstraint
    }

    private func wireCallbacks() {
        contigTableView.onSelectionCleared = { [weak self] in
            Task { self?.showEmptySelectionState() }
        }
        contigTableView.onRowSelected = { [weak self] row in
            Task { await self?.showSelection(rows: [row]) }
        }
        contigTableView.onMultipleRowsSelected = { [weak self] rows in
            Task { await self?.showSelection(rows: rows) }
        }
        contigTableView.scalarPasteboard = scalarPasteboard
    }

    func defaultLeadingFraction(for layout: AssemblyPanelLayout) -> CGFloat {
        switch layout {
        case .detailLeading:
            return 0.6
        case .listLeading, .stacked:
            return 0.4
        }
    }

    func minimumExtents(for layout: AssemblyPanelLayout) -> (leading: CGFloat, trailing: CGFloat) {
        switch layout {
        case .detailLeading:
            return (260, 320)
        case .listLeading, .stacked:
            return (320, 260)
        }
    }

    func setDetailPaneVisible(_ visible: Bool) {
        guard detailContainer.isHidden == visible else { return }
        splitCoordinator.invalidateInitialSplitPosition()
        detailContainer.isHidden = !visible
        applyLayoutPreference()
    }

    func applyLayoutPreference() {
        guard splitView.arrangedSubviews.count > 1 else { return }
        guard !detailContainer.isHidden else {
            tableContainer.frame = splitView.bounds
            return
        }
        let layout = AssemblyPanelLayout.current()
        let detailLeading = layout == .detailLeading
        splitCoordinator.applyLayoutPreference(
            to: splitView,
            desiredIsVertical: layout != .stacked,
            desiredFirstPane: detailLeading ? detailContainer : tableContainer,
            desiredSecondPane: detailLeading ? tableContainer : detailContainer,
            defaultLeadingFraction: placedLeadingFraction(for: layout),
            minimumExtents: minimumExtents(for: layout),
            isViewInWindow: view.window != nil
        )
    }

    @objc private func layoutPreferenceDidChange() {
        applyLayoutPreference()
    }

    private func scheduleInitialSplitValidationIfNeeded() {
        guard !detailContainer.isHidden, splitView.arrangedSubviews.count > 1 else { return }
        splitCoordinator.scheduleInitialSplitValidationIfNeeded(
            ownerView: view,
            splitView: splitView,
            minimumExtents: { [weak self] in
                self?.minimumExtents(for: AssemblyPanelLayout.current()) ?? (260, 320)
            },
            defaultLeadingFraction: { [weak self] in
                self?.placedLeadingFraction(for: AssemblyPanelLayout.current()) ?? 0.4
            }
        )
    }

    private func refreshContextMenu() {
        contextMenu = FASTASequenceActionMenuBuilder.buildMenu(
            selectionCount: selectedContigNames.count,
            handlers: FASTASequenceActionHandlers(
                onExtractSequence: { [weak self] in self?.performExtractSelectedSequence() },
                blastMenuTitle: "BLAST Contig…",
                onBlast: { [weak self] in self?.performBlastSelected() },
                onCopy: { [weak self] in self?.performCopySelectedFASTA() },
                onExport: { [weak self] in self?.performExportSelectedFASTA() },
                onCreateBundle: { [weak self] in self?.performCreateBundle() },
                onRunOperation: onRunOperationRequested == nil ? nil : { [weak self] in
                    self?.performRunOperation()
                }
            )
        )
        contigTableView.tableContextMenu = contextMenu
    }

    private func defaultSuggestedName(for selectedContigs: [String]) -> String {
        guard let result = currentResult else {
            return selectedContigs.first ?? "selected-contigs"
        }
        return selectedContigs.count == 1
            ? selectedContigs[0]
            : "\(result.outputDirectory.lastPathComponent)-selected-contigs"
    }

    /// The FASTA of each selected contig. When one cannot be read, the failure alert says so and the list is empty, so no
    /// action goes on with fewer contigs than the person selected.
    private func selectedFASTARecords(lineWidth: Int = 70) async -> [String] {
        guard let catalog, contigsAreTheOnesOpened() else { return [] }
        var fastaRecords: [String] = []
        fastaRecords.reserveCapacity(selectedContigNames.count)
        for contigName in selectedContigNames {
            do {
                let fasta = try await catalog.sequenceFASTA(for: contigName, lineWidth: lineWidth)
                fastaRecords.append(fasta)
            } catch {
                NSSound.beep()
                presentFailure(AssemblyFailureReports.selectedContigs(error))
                return []
            }
        }
        guard contigsAreTheOnesOpened() else { return [] }
        return fastaRecords
    }

    func performExtractSelectedSequence() {
        guard !selectedContigNames.isEmpty else { return }
        let suggestedName = defaultSuggestedName(for: selectedContigNames)
        Task { [weak self] in
            guard let self else { return }
            let fastaRecords = await selectedFASTARecords()
            guard !fastaRecords.isEmpty else { return }
            onExtractSequenceRequested?(fastaRecords, suggestedName)
        }
    }

    private func performBlastSelected() {
        guard let result = currentResult, !selectedContigNames.isEmpty else { return }
        let selectedContigs = selectedContigNames
        guard contigsAreTheOnesOpened() else { return }
        guard selectedContigs.count <= BlastSelectionLimit.maxContigs else {
            presentWarning(
                title: "Too Many Contigs for BLAST",
                message: "Select 50 contigs or fewer for a single BLAST submission."
            )
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let request = try await self.materializationAction.buildBlastRequest(result: result, selectedContigs: selectedContigs)
                guard self.contigsAreTheOnesOpened() else { return }
                self.onBlastVerification?(request)
            } catch {
                NSSound.beep()
                self.presentFailure(AssemblyFailureReports.blastContigs(error))
            }
        }
    }

    private func performCopySelectedFASTA() {
        guard let result = currentResult, !selectedContigNames.isEmpty else { return }
        let selectedContigs = selectedContigNames
        guard contigsAreTheOnesOpened() else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.materializationAction.copyFASTA(result: result, selectedContigs: selectedContigs, stillCurrent: { self.contigsAreTheOnesOpened() })
            } catch {
                NSSound.beep()
                self.presentFailure(AssemblyFailureReports.copyContigFASTA(error))
            }
        }
    }

    private func performExportSelectedFASTA() {
        guard let result = currentResult, !selectedContigNames.isEmpty else { return }
        guard contigsAreTheOnesOpened() else { return }
        let suggestedName = defaultSuggestedName(for: selectedContigNames)

        if let onExportFASTARequested {
            Task { [weak self] in
                guard let self else { return }
                let fastaRecords = await selectedFASTARecords()
                guard !fastaRecords.isEmpty else { return }
                onExportFASTARequested(fastaRecords, "\(suggestedName).fa")
            }
            return
        }

        guard let window = view.window else { return }

        let selectedContigs = selectedContigNames
        let exportName = selectedContigs.count == 1
            ? "\(selectedContigs[0]).fa"
            : "\(result.outputDirectory.lastPathComponent)-selected-contigs.fa"

        Task {
            guard let destination = await savePanelPresenter.present(suggestedName: exportName, on: window, startingIn: MetagenomicsFilePanelFactory.startFolder(forResultAt: result.outputDirectory)) else {
                return
            }
            guard contigsAreTheOnesOpened() else { return }
            try? await materializationAction.exportFASTA(
                result: result,
                selectedContigs: selectedContigs,
                outputURL: destination
            )
        }
    }

    func performCreateBundle() {
        guard let result = currentResult, !selectedContigNames.isEmpty else { return }
        guard contigsAreTheOnesOpened() else { return }
        let suggestedName = defaultSuggestedName(for: selectedContigNames)

        if let onCreateBundleRequested {
            Task { [weak self] in
                guard let self else { return }
                let fastaRecords = await selectedFASTARecords()
                guard !fastaRecords.isEmpty else { return }
                onCreateBundleRequested(fastaRecords, suggestedName)
            }
            return
        }

        let selectedContigs = selectedContigNames
        Task {
            _ = try? await materializationAction.createBundle(
                result: result,
                selectedContigs: selectedContigs,
                suggestedName: suggestedName
            )
        }
    }

    func performRunOperation() {
        guard !selectedContigNames.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            let fastaRecords = await selectedFASTARecords()
            guard !fastaRecords.isEmpty else { return }
            onRunOperationRequested?(fastaRecords)
        }
    }

    private func load(result: AssemblyResult, generation: Int) async throws {
        guard generation == loadGeneration else { return }
        currentResult = result
        heldContigsStamp = nil
        summaryStrip.isHidden = false
        summaryStrip.configure(result: result, pasteboard: scalarPasteboard)
        contigTableView.scalarPasteboard = scalarPasteboard
        detailPane.configureQuickCopy(pasteboard: scalarPasteboard)

        if result.outcome == .completedWithNoContigs {
            catalog = nil
            allRecords = []
            selectedContigNames = []
            contigTableView.configure(rows: [])
            showEmptyContigState()
            applyLayoutPreference()
            return
        }

        let stamp = Self.contigsStamp(of: result)
        let catalog = try await catalogLoader(result)
        let records = try await catalog.records()
        guard !Task.isCancelled, generation == loadGeneration else {
            return
        }
        // A file with bytes and no contig reads as an empty list without an error, so it is refused like one that did not open (W-30).
        // So does an empty file under a sidecar that stores contigs, since the file was emptied after the record was written.
        if records.isEmpty, let bytes = stamp.first.flatMap({ Int($0) }), bytes > 0 || result.statistics.contigCount > 0 {
            throw AssemblyContigsFileHoldsNoContig(fileName: result.contigsPath.lastPathComponent, byteCount: bytes)
        }

        self.catalog = catalog
        self.allRecords = records
        self.heldContigsStamp = stamp
        self.selectedContigNames = []
        refreshContextMenu()
        contigTableView.configure(rows: records)
        contigTableView.isHidden = false
        emptyStateView.isHidden = true
        actionBar.setSelectionCount(0)
        showEmptySelectionState()
        applyLayoutPreference()
    }

    private func showSelection(rows: [AssemblyContigRecord]) async {
        selectionGeneration += 1
        let generation = selectionGeneration
        let selectedNames = rows.map(\.name)
        selectedContigNames = selectedNames
        actionBar.setSelectionCount(rows.count)
        refreshContextMenu()

        guard let catalog, !rows.isEmpty else {
            setDetailPaneVisible(false)
            return
        }
        guard !paneStopsForAChangedContigsFile(selectedContigCount: rows.count) else { return }

        if rows.count == 1, let record = rows.first {
            let read = try? await catalog.sequenceFASTA(for: record.name, lineWidth: 70)
            guard generation == selectionGeneration,
                  !paneStopsForAChangedContigsFile(selectedContigCount: 1) else { return }
            restoreSavedBlastSearch(afterReading: read.map { [$0] } ?? [])
            detailPane.showSingleSelection(record: record, fastaPreview: read ?? Self.sequenceNotReadWords)
            setDetailPaneVisible(true)
            applyLayoutPreference()
            return
        }

        var fastaPreviewRecords: [String] = []
        fastaPreviewRecords.reserveCapacity(selectedNames.count)
        for name in selectedNames {
            guard generation == selectionGeneration else { return }
            if let fasta = try? await catalog.sequenceFASTA(for: name, lineWidth: 70) {
                fastaPreviewRecords.append(fasta)
            }
        }
        guard generation == selectionGeneration,
              !paneStopsForAChangedContigsFile(selectedContigCount: rows.count) else { return }
        restoreSavedBlastSearch(afterReading: fastaPreviewRecords)
        let fastaPreview = Self.unreadNote(selected: selectedNames.count, read: fastaPreviewRecords.count) + fastaPreviewRecords.joined(separator: "\n")
        if let summary = try? await catalog.selectionSummary(for: selectedNames) {
            guard generation == selectionGeneration else { return }
            detailPane.showMultiSelection(summary: summary, fastaPreview: fastaPreview)
        } else {
            detailPane.showUnavailableSelectionSummary(
                selectedContigCount: selectedNames.count,
                fastaPreview: fastaPreview
            )
        }
        setDetailPaneVisible(true)
        applyLayoutPreference()
    }

    private func showEmptySelectionState(advanceSelectionGeneration: Bool = true) {
        if advanceSelectionGeneration {
            selectionGeneration += 1
        }
        selectedContigNames = []
        actionBar.setSelectionCount(0)
        refreshContextMenu()
        setDetailPaneVisible(false)
    }

    private func showEmptyContigState() {
        contigTableView.isHidden = true
        emptyStateView.isHidden = false
        setDetailPaneVisible(false)
        selectedContigNames = []
        actionBar.setSelectionCount(0)
        refreshContextMenu()
    }

    public func showBlastLoading(phase: BlastJobPhase, requestId: String?) {
        savedBlastRestorer.runBegan()
        ensureBlastDrawer().showLoading(phase: phase, requestId: requestId)
        openBlastDrawerIfNeeded()
    }

    public func showBlastResults(_ result: BlastVerificationResult, recordURL: URL?) {
        savedBlastRestorer.runEnded(shownRecord: recordURL)
        ensureBlastDrawer().showResults(result, recordURL: recordURL)
        openBlastDrawerIfNeeded()
    }

    public func showBlastFailure(_ message: String) {
        savedBlastRestorer.runEnded(shownRecord: nil)
        ensureBlastDrawer().showFailure(message: message)
        openBlastDrawerIfNeeded()
    }

    func ensureBlastDrawer() -> BlastResultsDrawerTab {
        if let blastDrawerContainer {
            blastDrawerContainer.blastResultsTab.presentationStyle = .contigBlast
            return blastDrawerContainer.blastResultsTab
        }

        let container = BlastResultsDrawerContainerView()
        container.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(container)

        let heightConstraint = container.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: actionBar.topAnchor),
            heightConstraint,
        ])

        splitViewBottomConstraint?.isActive = false
        let newSplitBottom = splitView.bottomAnchor.constraint(equalTo: container.topAnchor)
        newSplitBottom.isActive = true
        splitViewBottomConstraint = newSplitBottom

        blastDrawerContainer = container
        blastDrawerHeightConstraint = heightConstraint
        container.onDrag = { [weak self] delta in
            guard let self, let heightConstraint = self.blastDrawerHeightConstraint else { return }
            let availableExtent = max(0, self.view.bounds.height - self.actionBar.frame.height)
            let proposed = heightConstraint.constant + delta
            heightConstraint.constant = MetagenomicsPaneSizing.clampedDrawerExtent(
                proposed: proposed,
                containerExtent: availableExtent,
                minimumDrawerExtent: 160,
                minimumSiblingExtent: 120
            )
            self.view.layoutSubtreeIfNeeded()
        }
        container.onDragEnd = { [weak self] in
            self?.view.layoutSubtreeIfNeeded()
        }
        container.blastResultsTab.onRerunBlast = { [weak self] in self?.performBlastSelected() }
        container.blastResultsTab.onCancelBlast = { [weak self] in self?.savedBlastRestorer.cancelRun() }
        view.layoutSubtreeIfNeeded()
        container.blastResultsTab.presentationStyle = .contigBlast
        return container.blastResultsTab
    }

    func openBlastDrawerIfNeeded() {
        guard !isBlastDrawerOpen, let blastDrawerHeightConstraint else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            blastDrawerHeightConstraint.animator().constant = 220
            view.layoutSubtreeIfNeeded()
        }
        isBlastDrawerOpen = true
    }
}

extension AssemblyResultViewController {
    public func configure(result: AssemblyResult) {
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        loadTask = Task { [weak self] in
            do {
                try await self?.load(result: result, generation: generation)
            } catch {
                // A load that a later configure replaced or cancelled is not a failure. One that failed leaves the table empty.
                guard let self, !Task.isCancelled, generation == self.loadGeneration else { return }
                self.summaryStrip.isHidden = true // no stored Contigs, Total bp or N50 over a table that did not load (W-30)
                self.presentFailure(AssemblyFailureReports.contigsNotOpened(error))
            }
        }
    }
}

extension AssemblyResultViewController: NSSplitViewDelegate {
    public func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        guard !detailContainer.isHidden else {
            tableContainer.frame = splitView.bounds
            return
        }
        splitCoordinator.resizeSubviewsWithOldSize(
            self.splitView,
            oldSize: oldSize,
            defaultLeadingFraction: defaultLeadingFraction(for: AssemblyPanelLayout.current()),
            minimumExtents: minimumExtents(for: AssemblyPanelLayout.current())
        )
    }

    public func splitView(
        _ splitView: NSSplitView,
        constrainMinCoordinate proposedMinimumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        minimumExtents(for: AssemblyPanelLayout.current()).leading
    }

    public func splitView(
        _ splitView: NSSplitView,
        constrainMaxCoordinate proposedMaximumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        let extents = minimumExtents(for: AssemblyPanelLayout.current())
        let extent = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        return max(extents.leading, extent - splitView.dividerThickness - extents.trailing)
    }

    public func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !detailContainer.isHidden, splitView.arrangedSubviews.count > 1 else { return }
        splitCoordinator.splitViewDidResizeSubviews(
            splitView,
            minimumExtents: minimumExtents(for: AssemblyPanelLayout.current())
        )
    }
}

#if DEBUG
extension AssemblyResultViewController {
    func configureForTesting(
        result: AssemblyResult,
        scalarPasteboard: PasteboardWriting = DefaultPasteboard(),
        materializationRunner: AssemblyContigMaterializationAction.Runner? = nil
    ) async throws {
        self.scalarPasteboard = scalarPasteboard
        if let materializationRunner {
            materializationAction.runner = materializationRunner
        }
        loadGeneration += 1
        let generation = loadGeneration
        try await load(result: result, generation: generation)
    }

    var testSplitView: TrackedDividerSplitView { splitView }
    var testTableContainer: NSView { tableContainer }
    var testDetailContainer: NSView { detailContainer }
    var testSummaryStrip: AssemblySummaryStrip { summaryStrip }
    var testContigTableView: AssemblyContigTableView { contigTableView }
    var testDetailPane: AssemblyContigDetailPane { detailPane }
    var testActionBar: AssemblyActionBar { actionBar }
    var testContextMenuTitles: [String] { contextMenu.items.map(\.title) }
    var testBlastDrawerContainer: BlastResultsDrawerContainerView? { blastDrawerContainer }
    var testEmptyStateView: NSView { emptyStateView }
    var testEmptyStateMessage: String { emptyStateLabel.stringValue }
    var testEmptyStateFontPointSize: CGFloat { emptyStateLabel.font?.pointSize ?? 0 }
    var testTypographyApplicationCount: Int { typographyApplicationCount }

    func testSelectContig(named name: String) async throws {
        if let record = contigTableView.displayedRows.first(where: { $0.name == name }) {
            await showSelection(rows: [record])
        }
    }

    func testSelectContigs(named names: [String]) async throws {
        let wanted = Set(names)
        let rows = contigTableView.displayedRows.filter { wanted.contains($0.name) }
        await showSelection(rows: rows)
    }

    func testCopySummaryValue(identifier: String) {
        summaryStrip.copyValue(for: identifier)
    }

    func testCopyVisibleDetailValue(identifier: String) {
        detailPane.copyValue(identifier: identifier)
    }

    func testCopyVisibleTableValue(row: Int, columnID: String) {
        contigTableView.copyValue(row: row, columnID: columnID, pasteboard: scalarPasteboard)
    }

    func testTriggerBlast() {
        performBlastSelected()
    }

    func testTriggerExport() {
        performExportSelectedFASTA()
    }
}
#endif
