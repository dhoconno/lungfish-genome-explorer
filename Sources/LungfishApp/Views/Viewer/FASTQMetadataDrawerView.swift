// FASTQMetadataDrawerView.swift - Bottom drawer for FASTQ sample/barcode metadata
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishIO
import LungfishKit
import LungfishWorkflow

@MainActor
public protocol FASTQMetadataDrawerViewDelegate: AnyObject {
    func fastqMetadataDrawerViewDidSave(
        _ drawer: FASTQMetadataDrawerView,
        fastqURL: URL?,
        metadata: FASTQDemultiplexMetadata
    )
    func fastqMetadataDrawerViewDidRequestScout(
        _ drawer: FASTQMetadataDrawerView,
        step: DemultiplexStep
    )
    func fastqMetadataDrawerViewDidChangeDemuxPlan(
        _ drawer: FASTQMetadataDrawerView,
        plan: DemultiplexPlan
    )
    func fastqMetadataDrawerDidDragDivider(_ drawer: FASTQMetadataDrawerView, deltaY: CGFloat)
    func fastqMetadataDrawerDidFinishDraggingDivider(_ drawer: FASTQMetadataDrawerView)
}

// Default no-op implementations so existing conformers don't break.
public extension FASTQMetadataDrawerViewDelegate {
    func fastqMetadataDrawerViewDidRequestScout(
        _ drawer: FASTQMetadataDrawerView,
        step: DemultiplexStep
    ) {}
    func fastqMetadataDrawerViewDidChangeDemuxPlan(
        _ drawer: FASTQMetadataDrawerView,
        plan: DemultiplexPlan
    ) {}
    func fastqMetadataDrawerDidDragDivider(_ drawer: FASTQMetadataDrawerView, deltaY: CGFloat) {}
    func fastqMetadataDrawerDidFinishDraggingDivider(_ drawer: FASTQMetadataDrawerView) {}
}

// MARK: - FASTQDrawerDividerView

/// Drag-to-resize handle for the FASTQ metadata drawer, matching the annotation drawer divider.
@MainActor
final class FASTQDrawerDividerView: NSView {

    /// Called during mouse drag with the vertical delta (positive = dragging up = taller drawer).
    var onDrag: ((CGFloat) -> Void)?

    /// Called when the drag gesture ends.
    var onDragEnd: (() -> Void)?

    private var dragStartY: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureAccessibility()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureAccessibility()
    }

    private func configureAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("FASTQ metadata drawer resize handle")
        setAccessibilityIdentifier("fastq-metadata-drawer-divider")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeUpDown)
    }

    override func draw(_ dirtyRect: NSRect) {
        // 1px separator line at the bottom of the divider
        NSColor.separatorColor.setFill()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: bounds.width, height: 1))
        // Three subtle horizontal grip indicator lines
        let cx = bounds.midX
        let cy = bounds.midY
        NSColor.tertiaryLabelColor.setFill()
        for offset: CGFloat in [-2, 0, 2] {
            NSBezierPath.fill(NSRect(x: cx - 8, y: cy + offset, width: 16, height: 0.5))
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragStartY = NSEvent.mouseLocation.y
    }

    override func mouseDragged(with event: NSEvent) {
        let currentY = NSEvent.mouseLocation.y
        let delta = currentY - dragStartY  // screen Y increases upward; drag up = positive = taller
        dragStartY = currentY
        onDrag?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        onDragEnd?()
    }
}

@MainActor
public final class FASTQMetadataDrawerView: NSView, NSTableViewDataSource, NSTableViewDelegate {

    private enum Tab: Int {
        case samples = 0
        case demux = 1
        case primerTrim = 2
        case dedup = 3
    }

    // Tag constants for distinguishing table views in data source/delegate
    private static let mainTableTag = 100
    private static let kitDetailTableTag = 101

    private weak var delegate: FASTQMetadataDrawerViewDelegate?

    private var fastqURL: URL?
    private var activeTab: Tab = .samples
    private var sampleAssignments: [FASTQSampleBarcodeAssignment] = []
    private var customBarcodeSets: [BarcodeKitDefinition] = []
    private var preferredBarcodeSetID: String?
    private var preferredSetIDByPopupIndex: [Int: String] = [:]

    // Demux state
    private var demuxSteps: [DemultiplexStep] = []
    private var preservedAdditionalDemuxSteps: [DemultiplexStep] = []
    private var compositeSampleNames: [String: String] = [:]
    private var primerTrimConfiguration: FASTQPrimerTrimConfiguration?

    // Barcode Kits detail state
    private var allKits: [BarcodeKitDefinition] = []
    private var selectedKitBarcodes: [BarcodeEntry] = []
    private var selectedKitName: String = ""

    private let headerBar = NSView()
    private let tabControl = NSSegmentedControl()
    private let preferredSetLabel = NSTextField(labelWithString: "Preferred Set:")
    private let preferredSetPopup = NSPopUpButton()
    private let addButton = NSButton(title: "Add", target: nil, action: nil)
    private let removeButton = NSButton(title: "Remove", target: nil, action: nil)
    private let importButton = NSButton(title: "Import CSV", target: nil, action: nil)
    private let exportButton = NSButton(title: "Export CSV", target: nil, action: nil)
    private let saveButton = NSButton(title: "Save", target: nil, action: nil)

    // Shared content area
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let statusLabel = FASTQDrawerStatusLabel(wrappingLabelWithString: "")
    private let drawerDivider = FASTQDrawerDividerView()

    // Inline kit reference split
    private let kitDetailScrollView = NSScrollView()
    private let kitDetailTable = NSTableView()
    private lazy var kitDetailTableSource = KitDetailTableSource(drawer: self)
    private let kitDetailLabel = NSTextField(labelWithString: "Select a kit to view its barcodes.")

    // Demux: config panel + pattern table + inline kit reference
    private let stepDetailContainer = NSView()
    private let stepKitLabel = NSTextField(labelWithString: "Kit:")
    private let stepKitPopup = NSPopUpButton()
    private let stepLocationLabel = NSTextField(labelWithString: "Location:")
    private let stepLocationControl = NSSegmentedControl()
    private let stepSymmetryLabel = NSTextField(labelWithString: "Symmetry:")
    private let stepSymmetryPopup = NSPopUpButton()
    private let stepErrorLabel = NSTextField(labelWithString: "Error Rate:")
    private let stepErrorRateField = NSTextField(string: "0.15")
    private let stepOverlapLabel = NSTextField(labelWithString: "Min Overlap:")
    private let stepOverlapField = NSTextField(string: "3")
    private let stepIndelsCheckbox = NSButton(checkboxWithTitle: "Allow indels", target: nil, action: nil)
    private let stepTrimCheckbox = NSButton(checkboxWithTitle: "Trim barcodes during demux", target: nil, action: nil)
    private let stepDistance5Label = NSTextField(labelWithString: "5' Distance:")
    private let stepDistance5Field = NSTextField(string: "0")
    private let stepDistance3Label = NSTextField(labelWithString: "3' Distance:")
    private let stepDistance3Field = NSTextField(string: "0")
    private let stepMinInsertLabel = NSTextField(labelWithString: "Min Insert:")
    private let stepMinInsertField = NSTextField(string: "2000")
    private let stepScoutButton = NSButton(title: "Detect", target: nil, action: nil)
    private lazy var stepDemultiplexButton = NSButton(title: "Demultiplex\u{2026}", target: self, action: #selector(stepDemultiplexClicked(_:)))
    private let stepImportKitButton = NSButton(title: "Import Project Kit CSV", target: nil, action: nil)
    private let stepRemoveKitButton = NSButton(title: "Remove Custom Kit", target: nil, action: nil)
    private var patternLabelTopToCutadapt: NSLayoutConstraint!
    private var patternLabelTopToInsert: NSLayoutConstraint!
    private let demuxAdvancedDisclosure = NSButton(checkboxWithTitle: "Advanced", target: nil, action: nil)
    private let demuxSimpleSummaryLabel = NSTextField(labelWithString: "Demultiplex\u{2026} opens Demultiplex Barcodes with this plan. It makes one output for each sample in the table that has reads.")
    private let demuxPatternLabel = NSTextField(labelWithString: "Pattern:")

    // Primer Trim tab
    private let primerTrimContainer = NSView()
    private let primerSourceLabel = NSTextField(labelWithString: "Source:")
    private let primerSourcePopup = NSPopUpButton()
    private let primerReadModeLabel = NSTextField(labelWithString: "Reads:")
    private let primerReadModePopup = NSPopUpButton()
    private let primerModeLabel = NSTextField(labelWithString: "Mode:")
    private let primerModePopup = NSPopUpButton()
    private let primerForwardLabel = NSTextField(labelWithString: "5'/R1 Primer:")
    private let primerForwardField = NSTextField(string: "")
    private let primerReverseLabel = NSTextField(labelWithString: "3'/R2 Primer:")
    private let primerReverseField = NSTextField(string: "")
    private let primerReferenceLabel = NSTextField(labelWithString: "Reference FASTA:")
    private let primerReferenceField = NSTextField(string: "")
    private let primerOverlapLabel = NSTextField(labelWithString: "Min Overlap:")
    private let primerOverlapField = NSTextField(string: "12")
    private let primerErrorLabel = NSTextField(labelWithString: "Error Rate:")
    private let primerErrorField = NSTextField(string: "0.12")
    private let primerAnchored5Checkbox = NSButton(checkboxWithTitle: "Anchor 5' primer", target: nil, action: nil)
    private let primerAnchored3Checkbox = NSButton(checkboxWithTitle: "Anchor 3' primer", target: nil, action: nil)
    private let primerAllowIndelsCheckbox = NSButton(checkboxWithTitle: "Allow indels", target: nil, action: nil)
    private let primerKeepUntrimmedCheckbox = NSButton(checkboxWithTitle: "Keep unmatched reads", target: nil, action: nil)
    private let primerRevcompCheckbox = NSButton(checkboxWithTitle: "Search reverse complement", target: nil, action: nil)
    private let primerPairFilterLabel = NSTextField(labelWithString: "Pair Filter:")
    private let primerPairFilterPopup = NSPopUpButton()
    private let primerToolLabel = NSTextField(labelWithString: "Tool:")
    private let primerToolPopup = NSPopUpButton()
    private let primerKtrimLabel = NSTextField(labelWithString: "Trim Direction:")
    private let primerKtrimPopup = NSPopUpButton()
    private let primerKmerLabel = NSTextField(labelWithString: "K-mer Size:")
    private let primerKmerField = NSTextField(string: "15")
    private let primerMinKmerLabel = NSTextField(labelWithString: "Min K-mer:")
    private let primerMinKmerField = NSTextField(string: "11")
    private let primerHdistLabel = NSTextField(labelWithString: "Hamming Dist:")
    private let primerHdistField = NSTextField(string: "1")

    // Dedup tab
    private let dedupContainer = NSView()
    private let dedupPresetLabel = NSTextField(labelWithString: "Preset:")
    private let dedupPresetPopup = NSPopUpButton()
    private let dedupSubsLabel = NSTextField(labelWithString: "Substitution Tolerance:")
    private let dedupSubsField = NSTextField(string: "0")
    private let dedupOpticalCheckbox = NSButton(checkboxWithTitle: "Optical duplicates only", target: nil, action: nil)
    private let dedupDistLabel = NSTextField(labelWithString: "Pixel Distance:")
    private let dedupDistField = NSTextField(string: "40")
    private let dedupDescriptionLabel = NSTextField(wrappingLabelWithString: "")

    /// Callback invoked when dedup configuration changes.
    public var onDedupConfigChanged: ((FASTQDeduplicatePreset, Int, Bool, Int) -> Void)?
    public var onDemultiplex: ((DemultiplexPlan, [BarcodeKitDefinition]) -> Void)?

    // Constraint groups toggled per-tab
    private var samplesConstraints: [NSLayoutConstraint] = []
    private var demuxSetupConstraints: [NSLayoutConstraint] = []
    private var primerTrimConstraints: [NSLayoutConstraint] = []
    private var dedupConstraints: [NSLayoutConstraint] = []
    /// Keeps Add clear of the tabs while it shows (sweep 2026-11-28, P2), so hidden buttons never truncate Save.
    private lazy var addButtonClearOfTabs = addButton.leadingAnchor.constraint(
        greaterThanOrEqualTo: tabControl.trailingAnchor, constant: 10
    )
    /// The Samples tab's header is two fixed rows, its buttons under the tabs (backlog-zero W2-5, UX-a). Under 447 pt the
    /// `Preferred Set:` label hides and the kit popup follows the tabs.
    private lazy var headerBarHeight = headerBar.heightAnchor.constraint(equalToConstant: 28)
    private lazy var popupAfterLabel = preferredSetPopup.leadingAnchor.constraint(equalTo: preferredSetLabel.trailingAnchor, constant: 6)
    private lazy var popupAfterTabs = preferredSetPopup.leadingAnchor.constraint(equalTo: tabControl.trailingAnchor, constant: 8)
    private var isDemuxAdvancedEnabled = false

    public init(delegate: FASTQMetadataDrawerViewDelegate? = nil) {
        self.delegate = delegate
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        allKits = BarcodeKitRegistry.builtinKits()
        setupUI()
        rebuildColumns()
    }

    public override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setDelegate(_ delegate: FASTQMetadataDrawerViewDelegate?) {
        self.delegate = delegate
    }

    public func configure(fastqURL: URL?, metadata: FASTQDemultiplexMetadata?) {
        self.fastqURL = fastqURL
        isReadOnly = fastqURL == nil
        if let metadata {
            sampleAssignments = metadata.sampleAssignments
            customBarcodeSets = metadata.customBarcodeSets
            preferredBarcodeSetID = metadata.preferredBarcodeSetID
            if let planJSON = metadata.demuxPlanJSON {
                if let plan = decodeDemuxPlan(from: planJSON) {
                    let orderedSteps = plan.steps.sorted(by: { $0.ordinal < $1.ordinal })
                    demuxSteps = Array(orderedSteps.prefix(1))
                    preservedAdditionalDemuxSteps = Array(orderedSteps.dropFirst())
                    for index in demuxSteps.indices {
                        demuxSteps[index].ordinal = index
                    }
                    for index in preservedAdditionalDemuxSteps.indices {
                        preservedAdditionalDemuxSteps[index].ordinal = demuxSteps.count + index
                    }
                    compositeSampleNames = plan.compositeSampleNames
                } else {
                    demuxSteps = []
                    preservedAdditionalDemuxSteps = []
                    compositeSampleNames = [:]
                }
            } else {
                demuxSteps = []
                preservedAdditionalDemuxSteps = []
                compositeSampleNames = [:]
            }
            if let primerJSON = metadata.primerTrimConfigJSON {
                primerTrimConfiguration = decodePrimerTrimConfiguration(from: primerJSON)
            } else {
                primerTrimConfiguration = nil
            }
        } else {
            sampleAssignments = []
            customBarcodeSets = []
            preferredBarcodeSetID = nil
            demuxSteps = []
            preservedAdditionalDemuxSteps = []
            compositeSampleNames = [:]
            primerTrimConfiguration = nil
        }
        allKits = BarcodeKitRegistry.builtinKits() + customBarcodeSets
        ensureSingleDemuxStep()
        rebuildPreferredSetPopup()
        refreshSelectedKitReference()
        refreshStepDetail()
        refreshPrimerTrimControls()
        tableView.reloadData()
        // With no FASTQ file the drawer has nowhere to keep an edit, so it takes none (FASTQ-DRAWER-NO-DATASET-EDIT-LOST).
        // Demultiplex…, Primer Trim and Dedup stay on (review W5-8, ruling R3). The location control and Remove Custom
        // Kit follow their own rules in the refreshes above.
        let canSave = !isReadOnly
        let editControls: [NSControl] = [
            saveButton, addButton, removeButton, importButton, preferredSetPopup, stepKitPopup, stepSymmetryPopup,
            stepErrorRateField, stepOverlapField, stepIndelsCheckbox, stepTrimCheckbox, stepDistance5Field,
            stepDistance3Field, stepMinInsertField, stepScoutButton, stepImportKitButton,
        ]
        for control in editControls { control.isEnabled = canSave }
        statusLabel.stringValue = !canSave ? "These settings cannot be saved here, since this view has no FASTQ file of its own."
            : sampleAssignments.isEmpty ? "No FASTQ sample metadata loaded."
            : "Loaded \(sampleAssignments.count) sample assignment(s)."
        markSettingsKept()
    }

    /// The drawer's settings as they were loaded or last saved, so leaving the drawer can tell that an edit waits
    /// (FASTQ-DRAWER-EDIT-LOST-ON-SELECT).
    private struct KeptSettings: Equatable {
        let sampleAssignments: [FASTQSampleBarcodeAssignment]
        let customBarcodeSets: [BarcodeKitDefinition]
        let preferredBarcodeSetID: String?
        let plan: DemultiplexPlan
        let primerTrimConfiguration: FASTQPrimerTrimConfiguration?
    }

    private var keptSettings: KeptSettings?

    private func currentSettings() -> KeptSettings {
        KeptSettings(
            sampleAssignments: sampleAssignments, customBarcodeSets: customBarcodeSets,
            preferredBarcodeSetID: preferredBarcodeSetID, plan: currentDemuxPlan(),
            primerTrimConfiguration: primerTrimConfiguration
        )
    }

    /// The dataset the drawer's settings were loaded for, where an edit made in it belongs.
    public var datasetURL: URL? { fastqURL }

    /// Whether the sample table, the plan, the kits or the primer-trim settings differ from what was loaded or saved.
    public var hasWaitingEdit: Bool {
        guard let keptSettings else { return false }
        return keptSettings != currentSettings()
    }

    /// Records the settings shown now as saved. Called after a load and after a save that wrote the sidecar.
    public func markSettingsKept() {
        keptSettings = currentSettings()
        saveFailed = false
    }

    /// Set by the delegate when Save's write fails, so a Save with no edit does not say it saved
    /// (FASTQ-DRAWER-SAVE-NO-EDIT-SAYS-SAVED). Settings kept again clear it.
    var saveFailed = false

    /// Set by configure when the view has no FASTQ file, so no control takes an edit Save cannot keep.
    private var isReadOnly = false

    /// Ends an edit still being typed in a table cell or a drawer field, so the drawer holds it before it is saved or left.
    public func endCellEditing() {
        let typingInADrawerField = ((window?.firstResponder as? NSTextView)?.delegate as? NSView)?.isDescendant(of: self) == true
        guard tableView.editedRow >= 0 || typingInADrawerField else { return }
        _ = window?.makeFirstResponder(nil)
    }

    public func currentMetadata() -> FASTQDemultiplexMetadata {
        let demuxPlanJSON = encodeDemuxPlanToJSON(currentDemuxPlan())
        return FASTQDemultiplexMetadata(
            sampleAssignments: sampleAssignments,
            customBarcodeSets: customBarcodeSets,
            preferredBarcodeSetID: preferredBarcodeSetID,
            demuxPlanJSON: demuxPlanJSON,
            primerTrimConfigJSON: encodePrimerTrimConfigurationToJSON(primerTrimConfiguration)
        )
    }

    /// Returns the current demux plan built from the Demux tab.
    public func currentDemuxPlan() -> DemultiplexPlan {
        ensureSingleDemuxStep()
        var steps = demuxSteps.sorted(by: { $0.ordinal < $1.ordinal })
        for index in steps.indices {
            steps[index].ordinal = index
        }
        var additionalSteps = preservedAdditionalDemuxSteps.sorted(by: { $0.ordinal < $1.ordinal })
        for index in additionalSteps.indices {
            additionalSteps[index].ordinal = steps.count + index
        }
        return DemultiplexPlan(steps: steps + additionalSteps, compositeSampleNames: compositeSampleNames)
    }

    /// Updates the status label with scout progress messages.
    public func updateScoutStatus(_ message: String) {
        statusLabel.stringValue = message
    }

    /// Updates sample assignments from scout results and refreshes the table.
    public func updateSampleAssignments(_ assignments: [FASTQSampleBarcodeAssignment]) {
        sampleAssignments = assignments
        tableView.reloadData()
        statusLabel.stringValue = "\(assignments.count) sample(s) assigned from barcode scout."
    }

    /// Applies scout-derived assignments to the currently selected demux step.
    public func applySampleAssignmentsToCurrentStep(_ assignments: [FASTQSampleBarcodeAssignment]) {
        ensureSingleDemuxStep()
        sampleAssignments = assignments
        demuxSteps[0].sampleAssignments = assignments
        statusLabel.stringValue = "Applied \(assignments.count) assignment(s) to the current demux pattern."
        tableView.reloadData()
        notifyDemuxPlanChanged()
    }

    /// Programmatically selects the Demux tab.
    public func selectDemuxTab() {
        tabControl.selectedSegment = Tab.demux.rawValue
        activeTab = .demux
        rebuildColumns()
    }

    public func selectPrimerTrimTab() {
        tabControl.selectedSegment = Tab.primerTrim.rawValue
        activeTab = .primerTrim
        rebuildColumns()
    }

    public func selectDedupTab() {
        tabControl.selectedSegment = Tab.dedup.rawValue
        activeTab = .dedup
        rebuildColumns()
    }

    public func currentPrimerTrimConfiguration() -> FASTQPrimerTrimConfiguration? {
        primerTrimConfiguration
    }

    // MARK: - Setup UI

    private func setupUI() {
        drawerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(drawerDivider)
        drawerDivider.onDrag = { [weak self] deltaY in
            guard let self else { return }
            self.delegate?.fastqMetadataDrawerDidDragDivider(self, deltaY: deltaY)
        }
        drawerDivider.onDragEnd = { [weak self] in
            guard let self else { return }
            self.delegate?.fastqMetadataDrawerDidFinishDraggingDivider(self)
        }

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerBar)

        // 4-segment tab control
        tabControl.segmentCount = 4
        tabControl.setLabel("Samples", forSegment: 0)
        tabControl.setLabel("Demux", forSegment: 1)
        tabControl.setLabel("Primer Trim", forSegment: 2)
        tabControl.setLabel("Dedup", forSegment: 3)
        tabControl.selectedSegment = 0
        tabControl.segmentStyle = .rounded
        tabControl.controlSize = .small
        tabControl.translatesAutoresizingMaskIntoConstraints = false
        tabControl.target = self
        tabControl.action = #selector(tabChanged(_:))
        headerBar.addSubview(tabControl)

        preferredSetLabel.font = .systemFont(ofSize: 11, weight: .medium)
        preferredSetLabel.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(preferredSetLabel)

        preferredSetPopup.controlSize = .small
        preferredSetPopup.translatesAutoresizingMaskIntoConstraints = false
        preferredSetPopup.target = self
        preferredSetPopup.action = #selector(preferredSetChanged(_:))
        headerBar.addSubview(preferredSetPopup)

        for button in [addButton, removeButton, importButton, exportButton, saveButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.translatesAutoresizingMaskIntoConstraints = false
            headerBar.addSubview(button)
        }
        addButton.target = self
        addButton.action = #selector(addClicked(_:))
        removeButton.target = self
        removeButton.action = #selector(removeClicked(_:))
        importButton.target = self
        importButton.action = #selector(importClicked(_:))
        exportButton.target = self
        exportButton.action = #selector(exportClicked(_:))
        saveButton.target = self
        saveButton.action = #selector(saveClicked(_:))

        // Accessibility
        tabControl.setAccessibilityLabel("Metadata tab selector")
        addButton.setAccessibilityLabel("Add sample")
        removeButton.setAccessibilityLabel("Remove selected")
        importButton.setAccessibilityLabel("Import CSV file")
        exportButton.setAccessibilityLabel("Export CSV file")
        saveButton.setAccessibilityLabel("Save metadata")
        preferredSetPopup.setAccessibilityLabel("Preferred barcode set")
        tableView.setAccessibilityLabel("Sample assignments")

        // Main table (Samples tab + Demux pattern editor)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        addSubview(scrollView)

        tableView.tag = Self.mainTableTag
        tableView.headerView = NSTableHeaderView()
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 24
        tableView.dataSource = self
        tableView.delegate = self
        scrollView.documentView = tableView

        // Kit detail table (inline reference under Demux)
        kitDetailScrollView.translatesAutoresizingMaskIntoConstraints = false
        kitDetailScrollView.hasVerticalScroller = true
        kitDetailScrollView.autohidesScrollers = true
        addSubview(kitDetailScrollView)

        kitDetailTable.tag = Self.kitDetailTableTag
        kitDetailTable.headerView = NSTableHeaderView()
        kitDetailTable.usesAlternatingRowBackgroundColors = true
        kitDetailTable.rowHeight = 22
        kitDetailTable.allowsMultipleSelection = true
        kitDetailTable.dataSource = kitDetailTableSource
        kitDetailTable.delegate = kitDetailTableSource
        kitDetailTable.menu = buildKitDetailContextMenu()
        kitDetailScrollView.documentView = kitDetailTable

        kitDetailLabel.font = .systemFont(ofSize: 11)
        kitDetailLabel.textColor = .secondaryLabelColor
        kitDetailLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(kitDetailLabel)

        // Demux detail panel
        stepDetailContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stepDetailContainer)
        setupStepDetailPanel()

        primerTrimContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(primerTrimContainer)
        setupPrimerTrimPanel()

        dedupContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dedupContainer)
        setupDedupPanel()

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 3
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusLabel)

        setupConstraints()
        rebuildPreferredSetPopup()
    }

    private func setupStepDetailPanel() {
        let labels: [NSTextField] = [stepKitLabel, stepLocationLabel, stepSymmetryLabel, stepErrorLabel,
                                      stepOverlapLabel, stepDistance5Label, stepDistance3Label, demuxPatternLabel]
        for label in labels {
            label.font = .systemFont(ofSize: 11, weight: .medium)
            label.translatesAutoresizingMaskIntoConstraints = false
            stepDetailContainer.addSubview(label)
        }

        stepKitPopup.controlSize = .small
        stepKitPopup.translatesAutoresizingMaskIntoConstraints = false
        stepKitPopup.target = self
        stepKitPopup.action = #selector(stepKitChanged(_:))
        stepDetailContainer.addSubview(stepKitPopup)
        rebuildStepKitPopup()

        stepLocationControl.segmentCount = 3
        stepLocationControl.setLabel("5'", forSegment: 0)
        stepLocationControl.setLabel("3'", forSegment: 1)
        stepLocationControl.setLabel("Both", forSegment: 2)
        stepLocationControl.selectedSegment = 2
        stepLocationControl.controlSize = .small
        stepLocationControl.translatesAutoresizingMaskIntoConstraints = false
        stepLocationControl.target = self
        stepLocationControl.action = #selector(stepDetailChanged(_:))
        stepDetailContainer.addSubview(stepLocationControl)

        stepSymmetryPopup.controlSize = .small
        stepSymmetryPopup.translatesAutoresizingMaskIntoConstraints = false
        stepSymmetryPopup.addItems(withTitles: ["Symmetric", "Asymmetric", "Single End"])
        stepSymmetryPopup.target = self
        stepSymmetryPopup.action = #selector(stepDetailChanged(_:))
        stepDetailContainer.addSubview(stepSymmetryPopup)

        stepErrorRateField.controlSize = .small
        stepErrorRateField.translatesAutoresizingMaskIntoConstraints = false
        stepErrorRateField.alignment = .right
        stepErrorRateField.target = self
        stepErrorRateField.action = #selector(stepDetailChanged(_:))
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimum = 0.01
        formatter.maximum = 0.50
        formatter.maximumFractionDigits = 2
        stepErrorRateField.formatter = formatter
        stepDetailContainer.addSubview(stepErrorRateField)

        stepOverlapField.controlSize = .small
        stepOverlapField.translatesAutoresizingMaskIntoConstraints = false
        stepOverlapField.alignment = .right
        stepOverlapField.target = self
        stepOverlapField.action = #selector(stepDetailChanged(_:))
        let overlapFormatter = NumberFormatter()
        overlapFormatter.numberStyle = .none
        overlapFormatter.minimum = 1
        overlapFormatter.maximum = 50
        overlapFormatter.allowsFloats = false
        stepOverlapField.formatter = overlapFormatter
        stepDetailContainer.addSubview(stepOverlapField)

        stepIndelsCheckbox.controlSize = .small
        stepIndelsCheckbox.translatesAutoresizingMaskIntoConstraints = false
        stepIndelsCheckbox.state = .on
        stepIndelsCheckbox.target = self
        stepIndelsCheckbox.action = #selector(stepDetailChanged(_:))
        stepDetailContainer.addSubview(stepIndelsCheckbox)

        stepTrimCheckbox.controlSize = .small
        stepTrimCheckbox.translatesAutoresizingMaskIntoConstraints = false
        stepTrimCheckbox.state = .on
        stepTrimCheckbox.target = self
        stepTrimCheckbox.action = #selector(stepDetailChanged(_:))
        stepDetailContainer.addSubview(stepTrimCheckbox)

        let distanceFormatter = NumberFormatter()
        distanceFormatter.numberStyle = .none
        distanceFormatter.minimum = 0
        distanceFormatter.maximum = 500
        distanceFormatter.allowsFloats = false

        for field in [stepDistance5Field, stepDistance3Field] {
            field.controlSize = .small
            field.translatesAutoresizingMaskIntoConstraints = false
            field.alignment = .right
            field.target = self
            field.action = #selector(stepDetailChanged(_:))
            field.formatter = distanceFormatter.copy() as? NumberFormatter
            stepDetailContainer.addSubview(field)
        }

        stepMinInsertLabel.translatesAutoresizingMaskIntoConstraints = false
        stepDetailContainer.addSubview(stepMinInsertLabel)
        stepMinInsertField.controlSize = .small
        stepMinInsertField.translatesAutoresizingMaskIntoConstraints = false
        stepMinInsertField.alignment = .right
        stepMinInsertField.target = self
        stepMinInsertField.action = #selector(stepDetailChanged(_:))
        let insertFormatter = NumberFormatter()
        insertFormatter.numberStyle = .none
        insertFormatter.minimum = 0
        insertFormatter.maximum = 50000
        insertFormatter.allowsFloats = false
        stepMinInsertField.formatter = insertFormatter
        // A field whose formatter refuses what was typed says so (control(_:didFailToFormatString:errorDescription:)).
        for field in [stepErrorRateField, stepOverlapField, stepDistance5Field, stepDistance3Field, stepMinInsertField] {
            field.delegate = self
        }
        stepMinInsertField.setAccessibilityLabel("Minimum insert length between barcode hits")
        stepDetailContainer.addSubview(stepMinInsertField)

        stepScoutButton.bezelStyle = .rounded
        stepScoutButton.controlSize = .small
        stepScoutButton.translatesAutoresizingMaskIntoConstraints = false
        stepScoutButton.target = self
        stepScoutButton.action = #selector(stepScoutClicked(_:))
        stepDetailContainer.addSubview(stepScoutButton)

        for button in [stepImportKitButton, stepRemoveKitButton, stepDemultiplexButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.translatesAutoresizingMaskIntoConstraints = false
            stepDetailContainer.addSubview(button)
        }
        stepImportKitButton.target = self
        stepImportKitButton.action = #selector(importCustomKitClicked(_:))
        stepRemoveKitButton.target = self
        stepRemoveKitButton.action = #selector(removeCurrentCustomKitClicked(_:))

        demuxAdvancedDisclosure.controlSize = .small
        demuxAdvancedDisclosure.translatesAutoresizingMaskIntoConstraints = false
        demuxAdvancedDisclosure.target = self
        demuxAdvancedDisclosure.action = #selector(demuxAdvancedToggled(_:))
        stepDetailContainer.addSubview(demuxAdvancedDisclosure)

        demuxSimpleSummaryLabel.font = .systemFont(ofSize: 11)
        demuxSimpleSummaryLabel.textColor = .secondaryLabelColor
        demuxSimpleSummaryLabel.translatesAutoresizingMaskIntoConstraints = false
        stepDetailContainer.addSubview(demuxSimpleSummaryLabel)

        // Accessibility labels for step detail controls
        stepKitPopup.setAccessibilityLabel("Step barcode kit")
        stepLocationControl.setAccessibilityLabel("Barcode location")
        stepSymmetryPopup.setAccessibilityLabel("Barcode symmetry mode")
        stepErrorRateField.setAccessibilityLabel("Error rate")
        stepOverlapField.setAccessibilityLabel("Minimum overlap")
        stepIndelsCheckbox.setAccessibilityLabel("Allow indels in barcode matching")
        stepTrimCheckbox.setAccessibilityLabel("Trim barcodes from reads during demux (off = classify only)")
        stepDistance5Field.setAccessibilityLabel("Maximum search distance from 5-prime end")
        stepDistance3Field.setAccessibilityLabel("Maximum search distance from 3-prime end")
        // The dialog's help for the two Distances, which says what they count from (DEMUX-REVERSE-UNEQUAL-FLANKS).
        let distanceHelp = LungfishHelpContent.fastqDemultiplexDistance
        for field in [stepDistance5Label, stepDistance5Field, stepDistance3Label, stepDistance3Field] {
            field.toolTip = "\(distanceHelp.summary) \(distanceHelp.detail ?? "")"
        }
        stepScoutButton.setAccessibilityLabel("Detect barcode matches")
        stepDemultiplexButton.setAccessibilityLabel("Demultiplex with this plan")
        stepImportKitButton.setAccessibilityLabel("Import custom barcode kit CSV")
        stepRemoveKitButton.setAccessibilityLabel("Remove selected custom barcode kit")
        demuxAdvancedDisclosure.setAccessibilityLabel("Show advanced demultiplexing options")
        kitDetailTable.setAccessibilityLabel("Barcode sequences")

        demuxPatternLabel.stringValue = "Pattern: edit sample rows below."

        stepKitPopup.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        stepSymmetryPopup.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        let kitMinWidth = stepKitPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 140)
        kitMinWidth.priority = .defaultHigh
        let symMinWidth = stepSymmetryPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 80)
        symMinWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            // Row 1: Kit
            stepKitLabel.topAnchor.constraint(equalTo: stepDetailContainer.topAnchor, constant: 6),
            stepKitLabel.leadingAnchor.constraint(equalTo: stepDetailContainer.leadingAnchor, constant: 8),
            stepKitPopup.centerYAnchor.constraint(equalTo: stepKitLabel.centerYAnchor),
            stepKitPopup.leadingAnchor.constraint(equalTo: stepKitLabel.trailingAnchor, constant: 4),
            kitMinWidth,
            stepImportKitButton.centerYAnchor.constraint(equalTo: stepKitLabel.centerYAnchor),
            stepImportKitButton.leadingAnchor.constraint(equalTo: stepKitPopup.trailingAnchor, constant: 8),
            stepRemoveKitButton.centerYAnchor.constraint(equalTo: stepKitLabel.centerYAnchor),
            stepRemoveKitButton.leadingAnchor.constraint(equalTo: stepImportKitButton.trailingAnchor, constant: 6),
            stepRemoveKitButton.trailingAnchor.constraint(lessThanOrEqualTo: stepDetailContainer.trailingAnchor, constant: -8),

            demuxAdvancedDisclosure.topAnchor.constraint(equalTo: stepKitLabel.bottomAnchor, constant: 8),
            demuxAdvancedDisclosure.leadingAnchor.constraint(equalTo: stepDetailContainer.leadingAnchor, constant: 8),
            demuxSimpleSummaryLabel.centerYAnchor.constraint(equalTo: demuxAdvancedDisclosure.centerYAnchor),
            demuxSimpleSummaryLabel.leadingAnchor.constraint(equalTo: demuxAdvancedDisclosure.trailingAnchor, constant: 12),
            demuxSimpleSummaryLabel.trailingAnchor.constraint(lessThanOrEqualTo: stepDetailContainer.trailingAnchor, constant: -8),

            // Row 3: Location + Symmetry
            stepLocationLabel.topAnchor.constraint(equalTo: demuxAdvancedDisclosure.bottomAnchor, constant: 8),
            stepLocationLabel.leadingAnchor.constraint(equalTo: stepDetailContainer.leadingAnchor, constant: 8),
            stepLocationControl.centerYAnchor.constraint(equalTo: stepLocationLabel.centerYAnchor),
            stepLocationControl.leadingAnchor.constraint(equalTo: stepLocationLabel.trailingAnchor, constant: 4),

            stepSymmetryLabel.centerYAnchor.constraint(equalTo: stepLocationLabel.centerYAnchor),
            stepSymmetryLabel.leadingAnchor.constraint(equalTo: stepLocationControl.trailingAnchor, constant: 16),
            stepSymmetryPopup.centerYAnchor.constraint(equalTo: stepSymmetryLabel.centerYAnchor),
            stepSymmetryPopup.leadingAnchor.constraint(equalTo: stepSymmetryLabel.trailingAnchor, constant: 4),
            symMinWidth,
            stepSymmetryPopup.trailingAnchor.constraint(lessThanOrEqualTo: stepDetailContainer.trailingAnchor, constant: -8),

            // Row 4: Error Rate + Min Overlap
            stepErrorLabel.topAnchor.constraint(equalTo: stepLocationLabel.bottomAnchor, constant: 8),
            stepErrorLabel.leadingAnchor.constraint(equalTo: stepDetailContainer.leadingAnchor, constant: 8),
            stepErrorRateField.centerYAnchor.constraint(equalTo: stepErrorLabel.centerYAnchor),
            stepErrorRateField.leadingAnchor.constraint(equalTo: stepErrorLabel.trailingAnchor, constant: 4),
            stepErrorRateField.widthAnchor.constraint(equalToConstant: 50),

            stepOverlapLabel.centerYAnchor.constraint(equalTo: stepErrorLabel.centerYAnchor),
            stepOverlapLabel.leadingAnchor.constraint(equalTo: stepErrorRateField.trailingAnchor, constant: 16),
            stepOverlapField.centerYAnchor.constraint(equalTo: stepOverlapLabel.centerYAnchor),
            stepOverlapField.leadingAnchor.constraint(equalTo: stepOverlapLabel.trailingAnchor, constant: 4),
            stepOverlapField.widthAnchor.constraint(equalToConstant: 40),
            stepOverlapField.trailingAnchor.constraint(lessThanOrEqualTo: stepDetailContainer.trailingAnchor, constant: -8),

            // Row 5: Allow Indels + Trim + Scout
            stepIndelsCheckbox.topAnchor.constraint(equalTo: stepErrorLabel.bottomAnchor, constant: 8),
            stepIndelsCheckbox.leadingAnchor.constraint(equalTo: stepDetailContainer.leadingAnchor, constant: 8),

            stepTrimCheckbox.centerYAnchor.constraint(equalTo: stepIndelsCheckbox.centerYAnchor),
            stepTrimCheckbox.leadingAnchor.constraint(equalTo: stepIndelsCheckbox.trailingAnchor, constant: 16),

            stepScoutButton.centerYAnchor.constraint(equalTo: stepIndelsCheckbox.centerYAnchor),
            stepScoutButton.trailingAnchor.constraint(equalTo: stepDemultiplexButton.leadingAnchor, constant: -8),
            stepDemultiplexButton.centerYAnchor.constraint(equalTo: stepIndelsCheckbox.centerYAnchor),
            stepDemultiplexButton.trailingAnchor.constraint(equalTo: stepDetailContainer.trailingAnchor, constant: -8),

            // Row 6: 5' Distance + 3' Distance
            stepDistance5Label.topAnchor.constraint(equalTo: stepIndelsCheckbox.bottomAnchor, constant: 8),
            stepDistance5Label.leadingAnchor.constraint(equalTo: stepDetailContainer.leadingAnchor, constant: 8),
            stepDistance5Field.centerYAnchor.constraint(equalTo: stepDistance5Label.centerYAnchor),
            stepDistance5Field.leadingAnchor.constraint(equalTo: stepDistance5Label.trailingAnchor, constant: 4),
            stepDistance5Field.widthAnchor.constraint(equalToConstant: 44),

            stepDistance3Label.centerYAnchor.constraint(equalTo: stepDistance5Label.centerYAnchor),
            stepDistance3Label.leadingAnchor.constraint(equalTo: stepDistance5Field.trailingAnchor, constant: 16),
            stepDistance3Field.centerYAnchor.constraint(equalTo: stepDistance3Label.centerYAnchor),
            stepDistance3Field.leadingAnchor.constraint(equalTo: stepDistance3Label.trailingAnchor, constant: 4),
            stepDistance3Field.widthAnchor.constraint(equalToConstant: 44),
            stepDistance3Field.trailingAnchor.constraint(lessThanOrEqualTo: stepDetailContainer.trailingAnchor, constant: -8),

            // Row 4b: Min Insert (asymmetric mode only, same vertical position as Error Rate row)
            stepMinInsertLabel.topAnchor.constraint(equalTo: stepLocationLabel.bottomAnchor, constant: 8),
            stepMinInsertLabel.leadingAnchor.constraint(equalTo: stepDetailContainer.leadingAnchor, constant: 8),
            stepMinInsertField.centerYAnchor.constraint(equalTo: stepMinInsertLabel.centerYAnchor),
            stepMinInsertField.leadingAnchor.constraint(equalTo: stepMinInsertLabel.trailingAnchor, constant: 4),
            stepMinInsertField.widthAnchor.constraint(equalToConstant: 60),

            demuxPatternLabel.leadingAnchor.constraint(equalTo: stepDetailContainer.leadingAnchor, constant: 8),
            demuxPatternLabel.bottomAnchor.constraint(equalTo: stepDetailContainer.bottomAnchor, constant: -6),
        ])

        // demuxPatternLabel's top sits below the 5' Distance row (cutadapt) or the Min Insert row (asymmetric).
        patternLabelTopToCutadapt = demuxPatternLabel.topAnchor.constraint(equalTo: stepDistance5Label.bottomAnchor, constant: 10)
        patternLabelTopToInsert = demuxPatternLabel.topAnchor.constraint(equalTo: stepMinInsertLabel.bottomAnchor, constant: 10)
        patternLabelTopToCutadapt.isActive = true
    }

    private func setupPrimerTrimPanel() {
        let labels: [NSTextField] = [
            primerSourceLabel, primerReadModeLabel, primerModeLabel,
            primerForwardLabel, primerReverseLabel, primerReferenceLabel,
            primerOverlapLabel, primerErrorLabel, primerPairFilterLabel,
            primerToolLabel, primerKtrimLabel, primerKmerLabel,
            primerMinKmerLabel, primerHdistLabel,
        ]
        for label in labels {
            label.font = .systemFont(ofSize: 11, weight: .medium)
            label.translatesAutoresizingMaskIntoConstraints = false
            primerTrimContainer.addSubview(label)
        }

        primerToolPopup.addItems(withTitles: ["cutadapt", "bbduk"])
        primerSourcePopup.addItems(withTitles: ["Literal Sequences", "Reference FASTA"])
        primerReadModePopup.addItems(withTitles: ["Single Reads", "Paired / Interleaved"])
        primerModePopup.addItems(withTitles: ["5' Primer", "3' Primer", "Linked 5'+3'", "Paired R1/R2"])
        primerPairFilterPopup.addItems(withTitles: ["Any", "Both", "First"])
        primerKtrimPopup.addItems(withTitles: ["5' (left)", "3' (right)"])

        let popups: [NSPopUpButton] = [primerToolPopup, primerSourcePopup, primerReadModePopup, primerModePopup, primerPairFilterPopup, primerKtrimPopup]
        for popup in popups {
            popup.controlSize = .small
            popup.translatesAutoresizingMaskIntoConstraints = false
            popup.target = self
            popup.action = #selector(primerTrimControlChanged(_:))
            primerTrimContainer.addSubview(popup)
        }

        let fields: [NSTextField] = [primerForwardField, primerReverseField, primerReferenceField, primerOverlapField, primerErrorField, primerKmerField, primerMinKmerField, primerHdistField]
        for field in fields {
            field.controlSize = .small
            field.translatesAutoresizingMaskIntoConstraints = false
            field.target = self
            field.action = #selector(primerTrimControlChanged(_:))
            primerTrimContainer.addSubview(field)
        }

        let checkboxes: [NSButton] = [
            primerAnchored5Checkbox, primerAnchored3Checkbox, primerAllowIndelsCheckbox,
            primerKeepUntrimmedCheckbox, primerRevcompCheckbox,
        ]
        for checkbox in checkboxes {
            checkbox.controlSize = .small
            checkbox.translatesAutoresizingMaskIntoConstraints = false
            checkbox.target = self
            checkbox.action = #selector(primerTrimControlChanged(_:))
            primerTrimContainer.addSubview(checkbox)
        }

        primerAnchored5Checkbox.state = .on
        primerAnchored3Checkbox.state = .on
        primerAllowIndelsCheckbox.state = .on

        NSLayoutConstraint.activate([
            // Row 0: Tool selector
            primerToolLabel.topAnchor.constraint(equalTo: primerTrimContainer.topAnchor, constant: 10),
            primerToolLabel.leadingAnchor.constraint(equalTo: primerTrimContainer.leadingAnchor, constant: 8),
            primerToolPopup.centerYAnchor.constraint(equalTo: primerToolLabel.centerYAnchor),
            primerToolPopup.leadingAnchor.constraint(equalTo: primerToolLabel.trailingAnchor, constant: 6),

            // Row 1: Source + Read Mode (cutadapt) or Ktrim Direction (bbduk)
            primerSourceLabel.topAnchor.constraint(equalTo: primerToolLabel.bottomAnchor, constant: 10),
            primerSourceLabel.leadingAnchor.constraint(equalTo: primerTrimContainer.leadingAnchor, constant: 8),
            primerSourcePopup.centerYAnchor.constraint(equalTo: primerSourceLabel.centerYAnchor),
            primerSourcePopup.leadingAnchor.constraint(equalTo: primerSourceLabel.trailingAnchor, constant: 6),

            primerReadModeLabel.centerYAnchor.constraint(equalTo: primerSourceLabel.centerYAnchor),
            primerReadModeLabel.leadingAnchor.constraint(equalTo: primerSourcePopup.trailingAnchor, constant: 18),
            primerReadModePopup.centerYAnchor.constraint(equalTo: primerReadModeLabel.centerYAnchor),
            primerReadModePopup.leadingAnchor.constraint(equalTo: primerReadModeLabel.trailingAnchor, constant: 6),

            // BBDuk: ktrim direction on same row as source
            primerKtrimLabel.centerYAnchor.constraint(equalTo: primerSourceLabel.centerYAnchor),
            primerKtrimLabel.leadingAnchor.constraint(equalTo: primerSourcePopup.trailingAnchor, constant: 18),
            primerKtrimPopup.centerYAnchor.constraint(equalTo: primerKtrimLabel.centerYAnchor),
            primerKtrimPopup.leadingAnchor.constraint(equalTo: primerKtrimLabel.trailingAnchor, constant: 6),

            primerModeLabel.topAnchor.constraint(equalTo: primerSourceLabel.bottomAnchor, constant: 10),
            primerModeLabel.leadingAnchor.constraint(equalTo: primerTrimContainer.leadingAnchor, constant: 8),
            primerModePopup.centerYAnchor.constraint(equalTo: primerModeLabel.centerYAnchor),
            primerModePopup.leadingAnchor.constraint(equalTo: primerModeLabel.trailingAnchor, constant: 6),

            primerForwardLabel.topAnchor.constraint(equalTo: primerModeLabel.bottomAnchor, constant: 10),
            primerForwardLabel.leadingAnchor.constraint(equalTo: primerTrimContainer.leadingAnchor, constant: 8),
            primerForwardField.centerYAnchor.constraint(equalTo: primerForwardLabel.centerYAnchor),
            primerForwardField.leadingAnchor.constraint(equalTo: primerForwardLabel.trailingAnchor, constant: 6),
            primerForwardField.widthAnchor.constraint(equalToConstant: 250),

            primerReverseLabel.centerYAnchor.constraint(equalTo: primerForwardLabel.centerYAnchor),
            primerReverseLabel.leadingAnchor.constraint(equalTo: primerForwardField.trailingAnchor, constant: 16),
            primerReverseField.centerYAnchor.constraint(equalTo: primerReverseLabel.centerYAnchor),
            primerReverseField.leadingAnchor.constraint(equalTo: primerReverseLabel.trailingAnchor, constant: 6),
            primerReverseField.widthAnchor.constraint(equalToConstant: 250),

            primerReferenceLabel.topAnchor.constraint(equalTo: primerForwardLabel.bottomAnchor, constant: 10),
            primerReferenceLabel.leadingAnchor.constraint(equalTo: primerTrimContainer.leadingAnchor, constant: 8),
            primerReferenceField.centerYAnchor.constraint(equalTo: primerReferenceLabel.centerYAnchor),
            primerReferenceField.leadingAnchor.constraint(equalTo: primerReferenceLabel.trailingAnchor, constant: 6),
            primerReferenceField.widthAnchor.constraint(equalToConstant: 420),

            primerOverlapLabel.topAnchor.constraint(equalTo: primerReferenceLabel.bottomAnchor, constant: 10),
            primerOverlapLabel.leadingAnchor.constraint(equalTo: primerTrimContainer.leadingAnchor, constant: 8),
            primerOverlapField.centerYAnchor.constraint(equalTo: primerOverlapLabel.centerYAnchor),
            primerOverlapField.leadingAnchor.constraint(equalTo: primerOverlapLabel.trailingAnchor, constant: 6),
            primerOverlapField.widthAnchor.constraint(equalToConstant: 54),

            primerErrorLabel.centerYAnchor.constraint(equalTo: primerOverlapLabel.centerYAnchor),
            primerErrorLabel.leadingAnchor.constraint(equalTo: primerOverlapField.trailingAnchor, constant: 16),
            primerErrorField.centerYAnchor.constraint(equalTo: primerErrorLabel.centerYAnchor),
            primerErrorField.leadingAnchor.constraint(equalTo: primerErrorLabel.trailingAnchor, constant: 6),
            primerErrorField.widthAnchor.constraint(equalToConstant: 54),

            primerPairFilterLabel.centerYAnchor.constraint(equalTo: primerOverlapLabel.centerYAnchor),
            primerPairFilterLabel.leadingAnchor.constraint(equalTo: primerErrorField.trailingAnchor, constant: 16),
            primerPairFilterPopup.centerYAnchor.constraint(equalTo: primerPairFilterLabel.centerYAnchor),
            primerPairFilterPopup.leadingAnchor.constraint(equalTo: primerPairFilterLabel.trailingAnchor, constant: 6),

            primerAnchored5Checkbox.topAnchor.constraint(equalTo: primerOverlapLabel.bottomAnchor, constant: 10),
            primerAnchored5Checkbox.leadingAnchor.constraint(equalTo: primerTrimContainer.leadingAnchor, constant: 8),
            primerAnchored3Checkbox.centerYAnchor.constraint(equalTo: primerAnchored5Checkbox.centerYAnchor),
            primerAnchored3Checkbox.leadingAnchor.constraint(equalTo: primerAnchored5Checkbox.trailingAnchor, constant: 16),
            primerAllowIndelsCheckbox.centerYAnchor.constraint(equalTo: primerAnchored5Checkbox.centerYAnchor),
            primerAllowIndelsCheckbox.leadingAnchor.constraint(equalTo: primerAnchored3Checkbox.trailingAnchor, constant: 16),

            primerKeepUntrimmedCheckbox.topAnchor.constraint(equalTo: primerAnchored5Checkbox.bottomAnchor, constant: 10),
            primerKeepUntrimmedCheckbox.leadingAnchor.constraint(equalTo: primerTrimContainer.leadingAnchor, constant: 8),
            primerRevcompCheckbox.centerYAnchor.constraint(equalTo: primerKeepUntrimmedCheckbox.centerYAnchor),
            primerRevcompCheckbox.leadingAnchor.constraint(equalTo: primerKeepUntrimmedCheckbox.trailingAnchor, constant: 16),

            // BBDuk k-mer parameters row (below checkboxes, same row as overlap/error for cutadapt)
            primerKmerLabel.topAnchor.constraint(equalTo: primerKeepUntrimmedCheckbox.bottomAnchor, constant: 10),
            primerKmerLabel.leadingAnchor.constraint(equalTo: primerTrimContainer.leadingAnchor, constant: 8),
            primerKmerField.centerYAnchor.constraint(equalTo: primerKmerLabel.centerYAnchor),
            primerKmerField.leadingAnchor.constraint(equalTo: primerKmerLabel.trailingAnchor, constant: 6),
            primerKmerField.widthAnchor.constraint(equalToConstant: 44),

            primerMinKmerLabel.centerYAnchor.constraint(equalTo: primerKmerLabel.centerYAnchor),
            primerMinKmerLabel.leadingAnchor.constraint(equalTo: primerKmerField.trailingAnchor, constant: 16),
            primerMinKmerField.centerYAnchor.constraint(equalTo: primerMinKmerLabel.centerYAnchor),
            primerMinKmerField.leadingAnchor.constraint(equalTo: primerMinKmerLabel.trailingAnchor, constant: 6),
            primerMinKmerField.widthAnchor.constraint(equalToConstant: 44),

            primerHdistLabel.centerYAnchor.constraint(equalTo: primerKmerLabel.centerYAnchor),
            primerHdistLabel.leadingAnchor.constraint(equalTo: primerMinKmerField.trailingAnchor, constant: 16),
            primerHdistField.centerYAnchor.constraint(equalTo: primerHdistLabel.centerYAnchor),
            primerHdistField.leadingAnchor.constraint(equalTo: primerHdistLabel.trailingAnchor, constant: 6),
            primerHdistField.widthAnchor.constraint(equalToConstant: 44),
        ])
    }

    private func setupConstraints() {
        // Top row (sweep 2026-11-28, P2): the buttons keep clear of the tabs, and the preferred-set popup of the row's end.
        // The popup gives up width first, from 230 down to 60, then Save truncates down to 60. Each of these
        // sits below the viewer pane's holding priority (250): a row too short even then crowds as before, and never
        // widens the pane or the window.
        preferredSetPopup.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(200), for: .horizontal)
        preferredSetPopup.setContentHuggingPriority(NSLayoutConstraint.Priority(200), for: .horizontal)
        saveButton.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(247), for: .horizontal)
        // Below the 60 pt floor's 249, so the one-word `Save` keeps the 60 pt the rows are counted with (W2-5).
        saveButton.setContentHuggingPriority(NSLayoutConstraint.Priority(248), for: .horizontal)
        saveButton.lineBreakMode = .byTruncatingTail
        let popupWidth = preferredSetPopup.widthAnchor.constraint(equalToConstant: 230)
        popupWidth.priority = NSLayoutConstraint.Priority(220)
        let minWidths = [
            preferredSetPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
            saveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
        ]
        minWidths.forEach { $0.priority = NSLayoutConstraint.Priority(249) }
        let saveClearOfTabs = saveButton.leadingAnchor.constraint(
            greaterThanOrEqualTo: tabControl.trailingAnchor, constant: 10
        )
        let popupInRow = headerBar.trailingAnchor.constraint(greaterThanOrEqualTo: preferredSetPopup.trailingAnchor)
        for spacing in [saveClearOfTabs, popupInRow, addButtonClearOfTabs] {
            spacing.priority = NSLayoutConstraint.Priority(248)
        }

        // Common/fixed constraints
        NSLayoutConstraint.activate([
            drawerDivider.topAnchor.constraint(equalTo: topAnchor),
            drawerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            drawerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            drawerDivider.heightAnchor.constraint(equalToConstant: 8),

            headerBar.topAnchor.constraint(equalTo: drawerDivider.bottomAnchor, constant: 2),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            headerBarHeight,

            // Row 1 is the bar's top 28 pt. The buttons sit in its last 28 pt: row 1 on a one-row tab, row 2 on Samples.
            tabControl.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor),
            tabControl.centerYAnchor.constraint(equalTo: headerBar.topAnchor, constant: 14),

            preferredSetLabel.leadingAnchor.constraint(equalTo: tabControl.trailingAnchor, constant: 10),
            preferredSetLabel.centerYAnchor.constraint(equalTo: tabControl.centerYAnchor),

            popupAfterLabel,
            popupWidth,
            preferredSetPopup.centerYAnchor.constraint(equalTo: tabControl.centerYAnchor),

            saveButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor),
            saveButton.centerYAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: -14),

            exportButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -6),
            exportButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),

            importButton.trailingAnchor.constraint(equalTo: exportButton.leadingAnchor, constant: -6),
            importButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),

            removeButton.trailingAnchor.constraint(equalTo: importButton.leadingAnchor, constant: -6),
            removeButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),

            addButton.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -6),
            addButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),

            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            statusLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            saveClearOfTabs,
        ] + minWidths)

        // Samples tab constraints (main table fills content area)
        samplesConstraints = [
            popupInRow,
            scrollView.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),
        ]

        // Demux tab constraints (config top, pattern editor middle, kit reference bottom)
        let patternHeightConstraint = scrollView.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.32)
        patternHeightConstraint.priority = NSLayoutConstraint.Priority(749)
        let patternMinHeight = scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 90)
        patternMinHeight.priority = .defaultHigh
        let kitDetailMinHeightConstraint = kitDetailScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 80)
        kitDetailMinHeightConstraint.priority = .defaultHigh
        demuxSetupConstraints = [
            stepDetailContainer.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 6),
            stepDetailContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stepDetailContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            
            scrollView.topAnchor.constraint(equalTo: stepDetailContainer.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            patternMinHeight,
            patternHeightConstraint,

            kitDetailLabel.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 6),
            kitDetailLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),

            kitDetailScrollView.topAnchor.constraint(equalTo: kitDetailLabel.bottomAnchor, constant: 2),
            kitDetailScrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            kitDetailScrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            kitDetailScrollView.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),
            kitDetailMinHeightConstraint,
        ]

        primerTrimConstraints = [
            primerTrimContainer.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 6),
            primerTrimContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            primerTrimContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            primerTrimContainer.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),
        ]

        dedupConstraints = [
            dedupContainer.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 6),
            dedupContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            dedupContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            dedupContainer.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),
        ]

        // Start with samples tab active
        NSLayoutConstraint.activate(samplesConstraints)
    }

    // MARK: - Tab Switching

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        let newTab = Tab(rawValue: sender.selectedSegment) ?? .samples
        guard newTab != activeTab else { return }
        activeTab = newTab
        rebuildColumns()
    }

    private func updateTabVisibility() {
        // Deactivate all constraint groups
        NSLayoutConstraint.deactivate(samplesConstraints)
        NSLayoutConstraint.deactivate(demuxSetupConstraints)
        NSLayoutConstraint.deactivate(primerTrimConstraints)
        NSLayoutConstraint.deactivate(dedupConstraints)
        // Hide everything first
        scrollView.isHidden = true
        kitDetailScrollView.isHidden = true
        kitDetailLabel.isHidden = true
        stepDetailContainer.isHidden = true
        primerTrimContainer.isHidden = true
        dedupContainer.isHidden = true

        // Header bar button visibility
        preferredSetLabel.isHidden = true
        preferredSetPopup.isHidden = true
        addButton.isHidden = true
        removeButton.isHidden = true
        importButton.isHidden = true
        exportButton.isHidden = true
        saveButton.title = "Save"
        saveButton.toolTip = "Save demux settings, custom kits, and primer-trim metadata with this project dataset only"
        importButton.title = "Import CSV"
        exportButton.title = "Export CSV"

        switch activeTab {
        case .samples:
            scrollView.isHidden = false
            preferredSetPopup.isHidden = false
            addButton.isHidden = false
            removeButton.isHidden = false
            importButton.isHidden = false
            exportButton.isHidden = false
            NSLayoutConstraint.activate(samplesConstraints)

        case .demux:
            stepDetailContainer.isHidden = false
            let showAdvanced = isDemuxAdvancedEnabled
            scrollView.isHidden = !showAdvanced
            kitDetailScrollView.isHidden = !showAdvanced
            kitDetailLabel.isHidden = !showAdvanced
            addButton.isHidden = !showAdvanced
            removeButton.isHidden = !showAdvanced
            importButton.isHidden = !showAdvanced
            exportButton.isHidden = !showAdvanced
            importButton.title = "Import Pattern"
            exportButton.title = "Export Pattern"
            NSLayoutConstraint.activate(demuxSetupConstraints)
            if showAdvanced {
                tableView.reloadData()
            }
            refreshSelectedKitReference()
            refreshStepDetail()
        case .primerTrim:
            primerTrimContainer.isHidden = false
            NSLayoutConstraint.activate(primerTrimConstraints)
            refreshPrimerTrimControls()
        case .dedup:
            dedupContainer.isHidden = false
            NSLayoutConstraint.activate(dedupConstraints)
            refreshDedupControls()
        }
        addButtonClearOfTabs.isActive = !addButton.isHidden && activeTab != .samples
        headerBarHeight.constant = activeTab == .samples ? 56 : 28
        fitPreferredSetLabel()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitPreferredSetLabel()
    }

    /// Row 1 of the Samples tab holds the tabs, the label and the popup at its 60 pt floor from 447 pt. Below that the
    /// label hides, and the popup's tooltip and accessibility label still name it.
    private func fitPreferredSetLabel() {
        guard preferredSetLabel.superview != nil else { return }
        let hide = activeTab != .samples || bounds.width < 447
        guard preferredSetLabel.isHidden != hide || popupAfterLabel.isActive == hide else { return }
        preferredSetLabel.isHidden = hide
        NSLayoutConstraint.deactivate([hide ? popupAfterLabel : popupAfterTabs])
        NSLayoutConstraint.activate([hide ? popupAfterTabs : popupAfterLabel])
    }

    // MARK: - Column Rebuild

    private func rebuildColumns() {
        for column in tableView.tableColumns.reversed() {
            tableView.removeTableColumn(column)
        }
        for column in kitDetailTable.tableColumns.reversed() {
            kitDetailTable.removeTableColumn(column)
        }

        switch activeTab {
        case .samples:
            addColumn(to: tableView, id: "sampleID", title: "Sample ID", width: 140, editable: true)
            addColumn(to: tableView, id: "sampleName", title: "Sample Name", width: 140, editable: true)
            addColumn(to: tableView, id: "forwardBarcodeID", title: "5' Barcode ID", width: 120, editable: true)
            addColumn(to: tableView, id: "forwardSequence", title: "5' Sequence", width: 190, editable: true)
            addColumn(to: tableView, id: "reverseBarcodeID", title: "3' Barcode ID", width: 120, editable: true)
            addColumn(to: tableView, id: "reverseSequence", title: "3' Sequence", width: 190, editable: true)
            addColumn(to: tableView, id: "metadataCount", title: "Metadata", width: 80, editable: false)

        case .demux:
            ensureSingleDemuxStep()
            let isAsymmetric = demuxSteps[0].symmetryMode == .asymmetric
            addColumn(to: tableView, id: "sampleID", title: "Sample", width: 140, editable: true)
            addColumn(to: tableView, id: "sampleName", title: "Name", width: 140, editable: true)
            addColumn(to: tableView, id: "outputName", title: "Output Name", width: 140, editable: false)
            if isAsymmetric {
                // Asymmetric mode: just barcode IDs (no 5'/3' — all orientations are searched)
                addColumn(to: tableView, id: "forwardBarcodeID", title: "Barcode 1", width: 120, editable: true)
                addColumn(to: tableView, id: "reverseBarcodeID", title: "Barcode 2", width: 120, editable: true)
            } else {
                addColumn(to: tableView, id: "forwardBarcodeID", title: "5' Barcode ID", width: 120, editable: true)
                addColumn(to: tableView, id: "forwardSequence", title: "5' Sequence", width: 190, editable: true)
                addColumn(to: tableView, id: "reverseBarcodeID", title: "3' Barcode ID", width: 120, editable: true)
                addColumn(to: tableView, id: "reverseSequence", title: "3' Sequence", width: 190, editable: true)
            }

            addColumn(to: kitDetailTable, id: "bcID", title: "ID", width: 80, editable: false)
            addColumn(to: kitDetailTable, id: "bcSequence", title: "Sequence", width: 260, editable: false)
            addColumn(to: kitDetailTable, id: "bcSecondary", title: "Secondary", width: 260, editable: false)
        case .primerTrim, .dedup:
            break
        }

        tableView.reloadData()
        kitDetailTable.reloadData()
        updateTabVisibility()
    }

    private func addColumn(to table: NSTableView, id: String, title: String, width: CGFloat, editable: Bool) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
        column.title = title
        column.width = width
        column.minWidth = min(width, 50)
        column.maxWidth = max(width, 800)
        if let cell = column.dataCell as? NSTextFieldCell {
            cell.isEditable = editable
            cell.lineBreakMode = .byTruncatingTail
        }
        table.addTableColumn(column)
    }

    // MARK: - Preferred Set Popup

    private func rebuildPreferredSetPopup() {
        preferredSetPopup.removeAllItems()
        preferredSetIDByPopupIndex.removeAll(keepingCapacity: true)

        let allSets = BarcodeKitRegistry.builtinKits() + customBarcodeSets
        for (index, set) in allSets.enumerated() {
            preferredSetPopup.addItem(withTitle: set.displayName)
            preferredSetIDByPopupIndex[index] = set.id
        }

        if let preferredBarcodeSetID,
           let selectionIndex = preferredSetIDByPopupIndex.first(where: { $0.value == preferredBarcodeSetID })?.key {
            preferredSetPopup.selectItem(at: selectionIndex)
        } else if !allSets.isEmpty {
            preferredSetPopup.selectItem(at: 0)
            preferredBarcodeSetID = preferredSetIDByPopupIndex[0]
        }
        preferredSetPopup.toolTip = "Preferred Set: \(preferredSetPopup.titleOfSelectedItem ?? "")"
    }

    // MARK: - Step Kit Popup

    private func rebuildStepKitPopup() {
        stepKitPopup.removeAllItems()
        for kit in allKits {
            stepKitPopup.addItem(withTitle: kit.displayName)
        }
    }

    // MARK: - NSTableViewDataSource

    public func numberOfRows(in tableView: NSTableView) -> Int {
        switch tableView.tag {
        case Self.mainTableTag:
            switch activeTab {
            case .samples, .demux: return sampleAssignments.count
            case .primerTrim, .dedup: return 0
            }
        case Self.kitDetailTableTag:
            return selectedKitBarcodes.count
        default:
            return 0
        }
    }

    public func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard let colID = tableColumn?.identifier.rawValue else { return nil }

        switch tableView.tag {
        case Self.mainTableTag:
            return mainTableValue(column: colID, row: row)
        case Self.kitDetailTableTag:
            return kitDetailValue(column: colID, row: row)
        default:
            return nil
        }
    }

    private func mainTableValue(column: String, row: Int) -> Any? {
        switch activeTab {
        case .samples, .demux:
            guard row >= 0, row < sampleAssignments.count else { return nil }
            let a = sampleAssignments[row]
            switch column {
            case "sampleID": return a.sampleID
            case "sampleName": return a.sampleName ?? ""
            case "outputName": return DemultiplexPlanDefinition.outputName(for: a)
            case "forwardBarcodeID": return a.forwardBarcodeID ?? ""
            case "forwardSequence": return a.forwardSequence ?? ""
            case "reverseBarcodeID": return a.reverseBarcodeID ?? ""
            case "reverseSequence": return a.reverseSequence ?? ""
            case "metadataCount": return a.metadata.isEmpty ? "" : "\(a.metadata.count) field(s)"
            default: return nil
            }
        case .primerTrim, .dedup:
            return nil
        }
    }

    func kitDetailValue(column: String, row: Int) -> Any? {
        guard row >= 0, row < selectedKitBarcodes.count else { return nil }
        let bc = selectedKitBarcodes[row]
        switch column {
        case "bcID": return bc.id
        case "bcSequence": return bc.i7Sequence
        case "bcSecondary": return bc.i5Sequence ?? ""
        default: return nil
        }
    }

    // MARK: - NSTableViewDelegate

    /// A cell edits only while Save can keep the edit (FASTQ-DRAWER-NO-DATASET-EDIT-LOST).
    public func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        saveButton.isEnabled
    }

    public func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard let tableColumn, let value = object as? String else { return }

        switch tableView.tag {
        case Self.mainTableTag:
            setMainTableValue(column: tableColumn.identifier.rawValue, row: row, value: value)
        default:
            break
        }
    }

    /// The barcode of the step's kit that `id` names, or nil for an ID the kit does not hold (a custom ID). The step is the
    /// plan's first, and the kit is the default one while the plan has no step, as the Demux tab starts with.
    private func kitBarcode(named id: String) -> BarcodeEntry? {
        let kitID = demuxSteps.min(by: { $0.ordinal < $1.ordinal })?.barcodeKitID ?? allKits.first?.id
        return allKits.first { $0.id == kitID }?.barcodes.first { $0.id == id }
    }

    /// What a new Barcode ID does to its end's Sequence cell (ruling R-1, X7-9). The cell stays when the ID did not change,
    /// when it is empty, or when neither ID names a barcode of the step's kit, since a custom ID gives the run no sequence to
    /// fill the cell with and the cell is what the person typed. It also stays when it already holds a sequence of the new
    /// barcode. Any other cell goes, since the run would search it under a barcode it does not belong to, and the sentence
    /// says so. An emptied ID is no new ID and keeps its cell. The sentence names the cell by its column's own title, and a
    /// table that shows no such column (the asymmetric Demux layout) clears the cell and says nothing.
    private func sequenceAfterIDChange(
        _ cell: String?, from oldID: String?, to newID: String?, end: String, sequenceColumn: String
    ) -> (cell: String?, sentence: String?) {
        guard cell?.nilIfEmpty != nil, let newID, newID != oldID else { return (cell, nil) }
        let newBarcode = kitBarcode(named: newID)
        guard newBarcode != nil || oldID.flatMap({ kitBarcode(named: $0) }) != nil else { return (cell, nil) }
        let own = [newBarcode?.i7Sequence, newBarcode?.i5Sequence].compactMap { $0?.uppercased() }
        guard !own.contains(where: { $0 == cell?.uppercased() }) else { return (cell, nil) }
        guard let title = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(sequenceColumn))?.title else {
            return (nil, nil)
        }
        let sentence = newBarcode != nil
            ? "Its \(end) sequence was cleared, so the run uses \(newID)'s sequence from the kit."
            : "Its \(end) sequence was cleared. Type the sequence of \(newID) in its \(title) cell."
        return (nil, sentence)
    }

    private func setMainTableValue(column: String, row: Int, value: String) {
        switch activeTab {
        case .samples, .demux:
            guard row >= 0, row < sampleAssignments.count else { return }
            let current = sampleAssignments[row]
            var sampleID = current.sampleID
            var sampleName = current.sampleName
            var forwardBarcodeID = current.forwardBarcodeID
            var forwardSequence = current.forwardSequence
            var reverseBarcodeID = current.reverseBarcodeID
            var reverseSequence = current.reverseSequence
            var clearedWords: String?

            switch column {
            case "sampleID":
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { sampleID = trimmed }
            case "sampleName":
                sampleName = value.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            case "forwardBarcodeID":
                let newID = value.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                // A new ID may drop the old barcode's sequence, by the one rule of `sequenceAfterIDChange` (ruling R-1, X7-9).
                (forwardSequence, clearedWords) = sequenceAfterIDChange(
                    forwardSequence, from: forwardBarcodeID?.nilIfEmpty, to: newID, end: "5'", sequenceColumn: "forwardSequence"
                )
                forwardBarcodeID = newID
            case "forwardSequence":
                forwardSequence = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().nilIfEmpty
            case "reverseBarcodeID":
                let newID = value.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                (reverseSequence, clearedWords) = sequenceAfterIDChange(
                    reverseSequence, from: reverseBarcodeID?.nilIfEmpty, to: newID, end: "3'", sequenceColumn: "reverseSequence"
                )
                reverseBarcodeID = newID
            case "reverseSequence":
                reverseSequence = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().nilIfEmpty
            default:
                return
            }

            sampleAssignments[row] = FASTQSampleBarcodeAssignment(
                sampleID: sampleID,
                sampleName: sampleName,
                forwardBarcodeID: forwardBarcodeID,
                forwardSequence: forwardSequence,
                reverseBarcodeID: reverseBarcodeID,
                reverseSequence: reverseSequence,
                metadata: current.metadata
            )
            tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
            statusLabel.stringValue = "Updated sample '\(sampleID)'." + (clearedWords.map { " " + $0 } ?? "")
            if activeTab == .demux {
                demuxSteps[0].sampleAssignments = sampleAssignments
                notifyDemuxPlanChanged()
            }

        case .primerTrim, .dedup:
            break
        }
    }

    // MARK: - Step Detail

    private func refreshStepDetail() {
        ensureSingleDemuxStep()
        let step = demuxSteps[0]
        demuxAdvancedDisclosure.state = isDemuxAdvancedEnabled ? .on : .off

        // Kit popup
        if let kitIndex = allKits.firstIndex(where: { $0.id == step.barcodeKitID }) {
            stepKitPopup.selectItem(at: kitIndex)
        }

        // Location
        switch step.barcodeLocation {
        case .fivePrime: stepLocationControl.selectedSegment = 0
        case .threePrime: stepLocationControl.selectedSegment = 1
        case .bothEnds: stepLocationControl.selectedSegment = 2
        }

        // Symmetry
        switch step.symmetryMode {
        case .symmetric: stepSymmetryPopup.selectItem(at: 0)
        case .asymmetric: stepSymmetryPopup.selectItem(at: 1)
        case .singleEnd: stepSymmetryPopup.selectItem(at: 2)
        }

        stepErrorRateField.stringValue = String(format: "%.2f", step.errorRate)
        stepOverlapField.stringValue = "\(step.minimumOverlap)"
        stepIndelsCheckbox.state = step.allowIndels ? .on : .off
        stepTrimCheckbox.state = step.trimBarcodes ? .on : .off
        stepDistance5Field.stringValue = "\(step.maxSearchDistance5Prime)"
        stepDistance3Field.stringValue = "\(step.maxSearchDistance3Prime)"
        stepMinInsertField.stringValue = "\(step.minimumInsert)"
        updateLocationControlState()

        let isAsymmetric = step.symmetryMode == .asymmetric

        // Cutadapt-specific controls: hidden when asymmetric or when advanced is off
        let cutadaptViews: [NSView] = [
            stepErrorLabel, stepErrorRateField,
            stepOverlapLabel, stepOverlapField,
            stepIndelsCheckbox, stepTrimCheckbox,
            stepDistance5Label, stepDistance5Field,
            stepDistance3Label, stepDistance3Field,
        ]
        for view in cutadaptViews {
            view.isHidden = !isDemuxAdvancedEnabled || isAsymmetric
        }

        // Min Insert controls: shown only in asymmetric + advanced mode
        stepMinInsertLabel.isHidden = !isDemuxAdvancedEnabled || !isAsymmetric
        stepMinInsertField.isHidden = !isDemuxAdvancedEnabled || !isAsymmetric

        // Detect (scout) button: hidden in asymmetric mode, whose run is the exact demultiplexer that Detect does not
        // mirror. An Illumina or Element kit is counted from the index in the read names, whatever the symmetry, so its
        // dual-index kits keep Detect (DEMUX-DETECT-HIDDEN-DUAL-INDEX).
        let countedFromNames = allKits.first { $0.id == step.barcodeKitID }
            .map { $0.platform == .illumina || $0.platform == .element } ?? false
        stepScoutButton.isHidden = isAsymmetric && !countedFromNames

        // Switch demuxPatternLabel anchor based on mode
        patternLabelTopToCutadapt.isActive = !isAsymmetric
        patternLabelTopToInsert.isActive = isAsymmetric

        // Always-visible advanced views (location, symmetry, pattern label)
        let alwaysAdvancedViews: [NSView] = [
            stepLocationLabel, stepLocationControl,
            stepSymmetryLabel, stepSymmetryPopup,
            demuxPatternLabel,
        ]
        for view in alwaysAdvancedViews {
            view.isHidden = !isDemuxAdvancedEnabled
        }
        demuxSimpleSummaryLabel.isHidden = isDemuxAdvancedEnabled
        demuxSimpleSummaryLabel.stringValue = step.symmetryMode == .symmetric
            ? "Demultiplex\u{2026} opens Demultiplex Barcodes with this plan. It makes one output for each sample in the table that has reads." : "Enable Advanced to edit barcode mappings and demux parameters."
        refreshSelectedKitReference()
    }

    private func refreshPrimerTrimControls() {
        let configuration = primerTrimConfiguration ?? FASTQPrimerTrimConfiguration(source: .literal)

        // Tool selector
        primerToolPopup.selectItem(at: configuration.tool == .bbduk ? 1 : 0)
        let isBBDuk = configuration.tool == .bbduk

        primerSourcePopup.selectItem(at: configuration.source == .reference ? 1 : 0)
        primerReadModePopup.selectItem(at: configuration.readMode == .paired ? 1 : 0)
        switch configuration.mode {
        case .fivePrime: primerModePopup.selectItem(at: 0)
        case .threePrime: primerModePopup.selectItem(at: 1)
        case .linked: primerModePopup.selectItem(at: 2)
        case .paired: primerModePopup.selectItem(at: 3)
        }
        primerForwardField.stringValue = configuration.forwardSequence ?? ""
        primerReverseField.stringValue = configuration.reverseSequence ?? ""
        primerReferenceField.stringValue = configuration.referenceFasta ?? ""
        primerOverlapField.stringValue = "\(configuration.minimumOverlap)"
        primerErrorField.stringValue = String(format: "%.2f", configuration.errorRate)
        primerAnchored5Checkbox.state = configuration.anchored5Prime ? .on : .off
        primerAnchored3Checkbox.state = configuration.anchored3Prime ? .on : .off
        primerAllowIndelsCheckbox.state = configuration.allowIndels ? .on : .off
        primerKeepUntrimmedCheckbox.state = configuration.keepUntrimmed ? .on : .off
        primerRevcompCheckbox.state = configuration.searchReverseComplement ? .on : .off
        switch configuration.pairFilter {
        case .any: primerPairFilterPopup.selectItem(at: 0)
        case .both: primerPairFilterPopup.selectItem(at: 1)
        case .first: primerPairFilterPopup.selectItem(at: 2)
        }

        // BBDuk-specific controls
        primerKtrimPopup.selectItem(at: configuration.ktrimDirection == .right ? 1 : 0)
        primerKmerField.stringValue = "\(configuration.kmerSize)"
        primerMinKmerField.stringValue = "\(configuration.minKmer)"
        primerHdistField.stringValue = "\(configuration.hammingDistance)"

        let isReference = configuration.source == .reference
        primerReferenceLabel.isHidden = !isReference
        primerReferenceField.isHidden = !isReference
        primerForwardLabel.isHidden = isReference
        primerForwardField.isHidden = isReference
        primerReverseLabel.isHidden = isReference
        primerReverseField.isHidden = isReference

        let isPaired = configuration.readMode == .paired
        primerPairFilterLabel.isHidden = !isPaired
        primerPairFilterPopup.isHidden = !isPaired
        primerRevcompCheckbox.isHidden = isPaired

        // Show each tool's own controls. cutadapt: mode, overlap, error, anchored, indels, read mode, pair filter, revcomp
        primerReadModeLabel.isHidden = isBBDuk
        primerReadModePopup.isHidden = isBBDuk
        primerModeLabel.isHidden = isBBDuk
        primerModePopup.isHidden = isBBDuk
        primerOverlapLabel.isHidden = isBBDuk
        primerOverlapField.isHidden = isBBDuk
        primerErrorLabel.isHidden = isBBDuk
        primerErrorField.isHidden = isBBDuk
        primerAnchored5Checkbox.isHidden = isBBDuk
        primerAnchored3Checkbox.isHidden = isBBDuk
        primerAllowIndelsCheckbox.isHidden = isBBDuk
        primerKeepUntrimmedCheckbox.isHidden = isBBDuk
        if isBBDuk { primerRevcompCheckbox.isHidden = true }
        if isBBDuk { primerPairFilterLabel.isHidden = true; primerPairFilterPopup.isHidden = true }

        // bbduk-specific: ktrim direction, kmer size, mink, hdist
        primerKtrimLabel.isHidden = !isBBDuk
        primerKtrimPopup.isHidden = !isBBDuk
        primerKmerLabel.isHidden = !isBBDuk
        primerKmerField.isHidden = !isBBDuk
        primerMinKmerLabel.isHidden = !isBBDuk
        primerMinKmerField.isHidden = !isBBDuk
        primerHdistLabel.isHidden = !isBBDuk
        primerHdistField.isHidden = !isBBDuk
    }

    @objc private func primerTrimControlChanged(_ sender: Any) {
        let tool: FASTQPrimerTool = primerToolPopup.indexOfSelectedItem == 1 ? .bbduk : .cutadapt
        let source: FASTQPrimerSource = primerSourcePopup.indexOfSelectedItem == 1 ? .reference : .literal
        let readMode: FASTQPrimerReadMode = primerReadModePopup.indexOfSelectedItem == 1 ? .paired : .single
        let mode: FASTQPrimerTrimMode
        switch primerModePopup.indexOfSelectedItem {
        case 1: mode = .threePrime
        case 2: mode = .linked
        case 3: mode = .paired
        default: mode = .fivePrime
        }
        let pairFilter: FASTQPrimerPairFilter
        switch primerPairFilterPopup.indexOfSelectedItem {
        case 1: pairFilter = .both
        case 2: pairFilter = .first
        default: pairFilter = .any
        }
        let ktrimDirection: FASTQKtrimDirection = primerKtrimPopup.indexOfSelectedItem == 1 ? .right : .left
        primerTrimConfiguration = FASTQPrimerTrimConfiguration(
            source: source,
            readMode: readMode,
            mode: mode,
            forwardSequence: primerForwardField.stringValue,
            reverseSequence: primerReverseField.stringValue,
            referenceFasta: primerReferenceField.stringValue,
            anchored5Prime: primerAnchored5Checkbox.state == .on,
            anchored3Prime: primerAnchored3Checkbox.state == .on,
            errorRate: Double(primerErrorField.stringValue) ?? 0.12,
            minimumOverlap: Int(primerOverlapField.stringValue) ?? 12,
            allowIndels: primerAllowIndelsCheckbox.state == .on,
            keepUntrimmed: primerKeepUntrimmedCheckbox.state == .on,
            searchReverseComplement: primerRevcompCheckbox.state == .on,
            pairFilter: pairFilter,
            tool: tool,
            ktrimDirection: ktrimDirection,
            kmerSize: Int(primerKmerField.stringValue) ?? 15,
            minKmer: Int(primerMinKmerField.stringValue) ?? 11,
            hammingDistance: Int(primerHdistField.stringValue) ?? 1
        )
        refreshPrimerTrimControls()
        statusLabel.stringValue = "Updated primer trimming configuration."
    }

    // MARK: - Dedup Panel

    private func setupDedupPanel() {
        let labels: [NSTextField] = [dedupPresetLabel, dedupSubsLabel, dedupDistLabel]
        for label in labels {
            label.font = .systemFont(ofSize: 11, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            dedupContainer.addSubview(label)
        }

        dedupPresetPopup.addItems(withTitles: [
            "Exact PCR Duplicates",
            "Near Duplicates (1 sub)",
            "Near Duplicates (2 subs)",
            "Optical (HiSeq 3000/4000/X)",
            "Optical (NextSeq/NovaSeq)",
            "Custom"
        ])
        dedupPresetPopup.font = .systemFont(ofSize: 12)
        dedupPresetPopup.translatesAutoresizingMaskIntoConstraints = false
        dedupPresetPopup.target = self
        dedupPresetPopup.action = #selector(dedupControlChanged(_:))
        dedupContainer.addSubview(dedupPresetPopup)

        for field in [dedupSubsField, dedupDistField] {
            field.font = .systemFont(ofSize: 12)
            field.translatesAutoresizingMaskIntoConstraints = false
            let formatter = NumberFormatter()
            formatter.numberStyle = .none
            formatter.minimum = 0
            formatter.maximum = field === dedupSubsField ? 5 : 100000
            field.formatter = formatter
            field.target = self
            field.action = #selector(dedupControlChanged(_:))
            field.widthAnchor.constraint(equalToConstant: 60).isActive = true
            dedupContainer.addSubview(field)
        }

        dedupOpticalCheckbox.translatesAutoresizingMaskIntoConstraints = false
        dedupOpticalCheckbox.target = self
        dedupOpticalCheckbox.action = #selector(dedupControlChanged(_:))
        dedupContainer.addSubview(dedupOpticalCheckbox)

        dedupDescriptionLabel.font = .systemFont(ofSize: 11)
        dedupDescriptionLabel.textColor = .tertiaryLabelColor
        dedupDescriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        dedupDescriptionLabel.maximumNumberOfLines = 3
        dedupDescriptionLabel.preferredMaxLayoutWidth = 400
        dedupContainer.addSubview(dedupDescriptionLabel)

        NSLayoutConstraint.activate([
            dedupPresetLabel.topAnchor.constraint(equalTo: dedupContainer.topAnchor, constant: 8),
            dedupPresetLabel.leadingAnchor.constraint(equalTo: dedupContainer.leadingAnchor),
            dedupPresetPopup.centerYAnchor.constraint(equalTo: dedupPresetLabel.centerYAnchor),
            dedupPresetPopup.leadingAnchor.constraint(equalTo: dedupPresetLabel.trailingAnchor, constant: 6),
            dedupPresetPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),

            dedupDescriptionLabel.topAnchor.constraint(equalTo: dedupPresetPopup.bottomAnchor, constant: 8),
            dedupDescriptionLabel.leadingAnchor.constraint(equalTo: dedupContainer.leadingAnchor),
            dedupDescriptionLabel.trailingAnchor.constraint(lessThanOrEqualTo: dedupContainer.trailingAnchor),

            dedupSubsLabel.topAnchor.constraint(equalTo: dedupDescriptionLabel.bottomAnchor, constant: 12),
            dedupSubsLabel.leadingAnchor.constraint(equalTo: dedupContainer.leadingAnchor),
            dedupSubsField.centerYAnchor.constraint(equalTo: dedupSubsLabel.centerYAnchor),
            dedupSubsField.leadingAnchor.constraint(equalTo: dedupSubsLabel.trailingAnchor, constant: 6),

            dedupOpticalCheckbox.topAnchor.constraint(equalTo: dedupSubsLabel.bottomAnchor, constant: 10),
            dedupOpticalCheckbox.leadingAnchor.constraint(equalTo: dedupContainer.leadingAnchor),

            dedupDistLabel.topAnchor.constraint(equalTo: dedupOpticalCheckbox.bottomAnchor, constant: 8),
            dedupDistLabel.leadingAnchor.constraint(equalTo: dedupContainer.leadingAnchor, constant: 20),
            dedupDistField.centerYAnchor.constraint(equalTo: dedupDistLabel.centerYAnchor),
            dedupDistField.leadingAnchor.constraint(equalTo: dedupDistLabel.trailingAnchor, constant: 6),
        ])
    }

    private func refreshDedupControls() {
        let preset = currentDedupPreset()
        let isCustom = preset == .custom
        dedupSubsField.isEnabled = isCustom
        dedupOpticalCheckbox.isEnabled = isCustom
        dedupDistField.isEnabled = isCustom && dedupOpticalCheckbox.state == .on
        dedupDistLabel.textColor = dedupDistField.isEnabled ? .secondaryLabelColor : .quaternaryLabelColor

        let descriptions: [FASTQDeduplicatePreset: String] = [
            .exactPCR: "Remove identical reads or read pairs only (subs=0). For shotgun libraries, not amplicon data.",
            .nearDuplicate1: "Allow 1 substitution between duplicates. Tolerates single sequencing errors.",
            .nearDuplicate2: "Allow 2 substitutions (BBTools default). Good general-purpose deduplication.",
            .opticalHiSeq: "Remove optical duplicates from patterned flowcells (HiSeq 3000/4000/X, dupedist=40).",
            .opticalNovaSeq: "Remove optical duplicates from NextSeq/NovaSeq (dupedist=12000, larger tile spacing).",
            .custom: "Manually configure substitution tolerance and optical duplicate settings."
        ]
        dedupDescriptionLabel.stringValue = descriptions[preset] ?? ""
    }

    private func currentDedupPreset() -> FASTQDeduplicatePreset {
        let index = dedupPresetPopup.indexOfSelectedItem
        let cases = FASTQDeduplicatePreset.allCases
        guard index >= 0, index < cases.count else { return .exactPCR }
        return cases[cases.index(cases.startIndex, offsetBy: index)]
    }

    @objc private func dedupControlChanged(_ sender: Any) {
        let preset = currentDedupPreset()

        // Apply preset values
        switch preset {
        case .exactPCR:
            dedupSubsField.stringValue = "0"
            dedupOpticalCheckbox.state = .off
            dedupDistField.stringValue = "40"
        case .nearDuplicate1:
            dedupSubsField.stringValue = "1"
            dedupOpticalCheckbox.state = .off
            dedupDistField.stringValue = "40"
        case .nearDuplicate2:
            dedupSubsField.stringValue = "2"
            dedupOpticalCheckbox.state = .off
            dedupDistField.stringValue = "40"
        case .opticalHiSeq:
            dedupSubsField.stringValue = "0"
            dedupOpticalCheckbox.state = .on
            dedupDistField.stringValue = "40"
        case .opticalNovaSeq:
            dedupSubsField.stringValue = "0"
            dedupOpticalCheckbox.state = .on
            dedupDistField.stringValue = "12000"
        case .custom:
            break // leave current values
        }

        refreshDedupControls()
        notifyDedupChanged()
        statusLabel.stringValue = "Updated deduplication configuration."
    }

    private func notifyDedupChanged() {
        let preset = currentDedupPreset()
        let subs = Int(dedupSubsField.stringValue) ?? 0
        let optical = dedupOpticalCheckbox.state == .on
        let dist = Int(dedupDistField.stringValue) ?? 40
        onDedupConfigChanged?(preset, subs, optical, dist)
    }

    private func ensureSingleDemuxStep() {
        if demuxSteps.isEmpty {
            let defaultKit = allKits.first?.id ?? BarcodeKitRegistry.builtinKits().first?.id ?? ""
            demuxSteps = [DemultiplexStep(label: "Demux", barcodeKitID: defaultKit, sampleAssignments: sampleAssignments, ordinal: 0)]
        } else {
            demuxSteps = Array(demuxSteps.sorted(by: { $0.ordinal < $1.ordinal }).prefix(1))
            demuxSteps[0].ordinal = 0
            if demuxSteps[0].sampleAssignments.isEmpty && !sampleAssignments.isEmpty {
                demuxSteps[0].sampleAssignments = sampleAssignments
            } else if sampleAssignments.isEmpty && !demuxSteps[0].sampleAssignments.isEmpty {
                sampleAssignments = demuxSteps[0].sampleAssignments
            }
        }
    }

    private func refreshSelectedKitReference() {
        ensureSingleDemuxStep()
        guard let kit = allKits.first(where: { $0.id == demuxSteps[0].barcodeKitID }) else {
            selectedKitBarcodes = []
            selectedKitName = ""
            kitDetailLabel.stringValue = "Kit Reference: no barcode kit selected."
            stepRemoveKitButton.isEnabled = false
            kitDetailTable.reloadData()
            return
        }
        selectedKitBarcodes = kit.barcodes
        selectedKitName = kit.displayName
        kitDetailLabel.stringValue = "Kit Reference: \(kit.displayName) — \(kit.barcodes.count) barcode(s)"
        stepRemoveKitButton.isEnabled = !isReadOnly && customBarcodeSets.contains(where: { $0.id == kit.id })
        kitDetailTable.reloadData()
    }

    @objc private func stepKitChanged(_ sender: NSPopUpButton) {
        ensureSingleDemuxStep()
        let kitIndex = sender.indexOfSelectedItem
        guard kitIndex >= 0, kitIndex < allKits.count else { return }
        let kit = allKits[kitIndex]
        demuxSteps[0].barcodeKitID = kit.id

        // Auto-set symmetry and location from kit's pairing mode
        let previousSymmetry = demuxSteps[0].symmetryMode
        let symmetry: BarcodeSymmetryMode
        switch kit.pairingMode {
        case .singleEnd: symmetry = .singleEnd
        case .symmetric: symmetry = .symmetric
        case .fixedDual, .combinatorialDual: symmetry = .asymmetric
        }
        demuxSteps[0].symmetryMode = symmetry

        // Rebuild columns when switching to/from asymmetric mode
        let symmetryClassChanged = (previousSymmetry == .asymmetric) != (symmetry == .asymmetric)
        if symmetryClassChanged {
            rebuildColumns()
        }

        // Symmetric and asymmetric always search both ends; single-end defaults to 5'
        switch symmetry {
        case .symmetric, .asymmetric:
            demuxSteps[0].barcodeLocation = .bothEnds
        case .singleEnd:
            break // keep current location
        }

        // Auto-set error rate, overlap, and revcomp from platform
        demuxSteps[0].errorRate = kit.platform.recommendedErrorRate
        demuxSteps[0].minimumOverlap = kit.platform.recommendedMinimumOverlap
        demuxSteps[0].searchReverseComplement = kit.platform.readsCanBeReverseComplemented

        refreshStepDetail()
        updateLocationControlState()
        statusLabel.stringValue = "Demux kit changed to '\(kit.displayName)'."
        notifyDemuxPlanChanged()
    }

    /// Enables/disables the location control based on symmetry mode.
    /// For symmetric/asymmetric, location is always "Both" and not user-editable.
    private func updateLocationControlState() {
        ensureSingleDemuxStep()
        let symmetry = demuxSteps[0].symmetryMode
        switch symmetry {
        case .symmetric, .asymmetric:
            stepLocationControl.isEnabled = false
            stepLocationControl.selectedSegment = 2 // Both
        case .singleEnd:
            stepLocationControl.isEnabled = !isReadOnly
        }
    }

    @objc private func stepDetailChanged(_ sender: Any) {
        ensureSingleDemuxStep()

        let previousSymmetry = demuxSteps[0].symmetryMode
        let symmetry: BarcodeSymmetryMode
        switch stepSymmetryPopup.indexOfSelectedItem {
        case 1: symmetry = .asymmetric
        case 2: symmetry = .singleEnd
        default: symmetry = .symmetric
        }
        demuxSteps[0].symmetryMode = symmetry

        // Rebuild columns on a switch to or from asymmetric mode, which shows Barcode 1/2 in place of 5'/3' columns
        let symmetryClassChanged = (previousSymmetry == .asymmetric) != (symmetry == .asymmetric)
        if symmetryClassChanged {
            rebuildColumns()
        }

        // Symmetry determines location: symmetric/asymmetric always use both ends
        switch symmetry {
        case .symmetric, .asymmetric:
            demuxSteps[0].barcodeLocation = .bothEnds
        case .singleEnd:
            let location: BarcodeLocation
            switch stepLocationControl.selectedSegment {
            case 0: location = .fivePrime
            case 1: location = .threePrime
            default: location = .bothEnds
            }
            demuxSteps[0].barcodeLocation = location
        }

        updateLocationControlState()

        if let rate = Double(stepErrorRateField.stringValue) {
            demuxSteps[0].errorRate = max(0.01, min(0.50, rate))
        }

        demuxSteps[0].trimBarcodes = stepTrimCheckbox.state == .on
        demuxSteps[0].allowIndels = stepIndelsCheckbox.state == .on

        if let overlap = Int(stepOverlapField.stringValue) {
            demuxSteps[0].minimumOverlap = max(1, min(30, overlap))
        }
        if let dist5 = Int(stepDistance5Field.stringValue) {
            demuxSteps[0].maxSearchDistance5Prime = max(0, dist5)
        }
        if let dist3 = Int(stepDistance3Field.stringValue) {
            demuxSteps[0].maxSearchDistance3Prime = max(0, dist3)
        }
        if let minInsert = Int(stepMinInsertField.stringValue) {
            demuxSteps[0].minimumInsert = max(0, minInsert)
        }

        refreshStepDetail()
        notifyDemuxPlanChanged()
    }

    @objc private func stepScoutClicked(_ sender: NSButton) {
        endCellEditing()
        ensureSingleDemuxStep()
        delegate?.fastqMetadataDrawerViewDidRequestScout(self, step: demuxSteps[0])
    }

    @objc private func demuxAdvancedToggled(_ sender: NSButton) {
        isDemuxAdvancedEnabled = sender.state == .on
        refreshStepDetail()
        updateTabVisibility()
        statusLabel.stringValue = isDemuxAdvancedEnabled
            ? "Advanced demultiplexing options enabled."
            : "Advanced demultiplexing options hidden."
    }

    // MARK: - Button Actions

    @objc private func preferredSetChanged(_ sender: NSPopUpButton) {
        preferredBarcodeSetID = preferredSetIDByPopupIndex[sender.indexOfSelectedItem]
        sender.toolTip = "Preferred Set: \(sender.titleOfSelectedItem ?? "")"
    }

    @objc private func addClicked(_ sender: NSButton) {
        guard activeTab == .samples || activeTab == .demux else { return }

        let nextNumber = sampleAssignments.count + 1
        let sampleID = String(format: "sample-%03d", nextNumber)
        sampleAssignments.append(
            FASTQSampleBarcodeAssignment(
                sampleID: sampleID,
                sampleName: nil,
                forwardBarcodeID: nil,
                forwardSequence: nil,
                reverseBarcodeID: nil,
                reverseSequence: nil,
                metadata: [:]
            )
        )
        tableView.reloadData()
        let newRow = sampleAssignments.count - 1
        if newRow >= 0 {
            tableView.selectRowIndexes(IndexSet(integer: newRow), byExtendingSelection: false)
            tableView.scrollRowToVisible(newRow)
        }
        statusLabel.stringValue = "Added \(sampleID)."
        if activeTab == .demux {
            ensureSingleDemuxStep()
            demuxSteps[0].sampleAssignments = sampleAssignments
            notifyDemuxPlanChanged()
        }
    }

    @objc private func removeClicked(_ sender: NSButton) {
        let row = tableView.selectedRow
        guard row >= 0 else { return }

        switch activeTab {
        case .samples, .demux:
            guard row < sampleAssignments.count else { return }
            let removed = sampleAssignments.remove(at: row)
            tableView.reloadData()
            statusLabel.stringValue = "Removed sample '\(removed.sampleID)'."
            if activeTab == .demux {
                ensureSingleDemuxStep()
                demuxSteps[0].sampleAssignments = sampleAssignments
                notifyDemuxPlanChanged()
            }
        case .primerTrim:
            primerTrimConfiguration = nil
            refreshPrimerTrimControls()
            statusLabel.stringValue = "Cleared primer trim configuration."
        case .dedup:
            dedupPresetPopup.selectItem(at: 0)
            dedupControlChanged(sender)
            statusLabel.stringValue = "Reset dedup configuration to defaults."
        }
    }

    @objc private func importClicked(_ sender: NSButton) {
        guard let window else { return }

        let panel = ViewerFilePanelFactory.fastqMetadataImportPanel(prompt: "Import")

        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                switch self.activeTab {
                case .samples, .demux:
                    do {
                        let imported = try FASTQSampleBarcodeCSV.load(from: url)
                        self.sampleAssignments = imported
                        self.ensureSingleDemuxStep()
                        self.demuxSteps[0].sampleAssignments = self.sampleAssignments
                        self.tableView.reloadData()
                        self.statusLabel.stringValue = "Imported \(self.sampleAssignments.count) sample assignment(s)."
                        if self.activeTab == .demux {
                            self.notifyDemuxPlanChanged()
                        }
                    } catch {
                        self.statusLabel.stringValue = "Import failed: \(error.localizedDescription)"
                    }
                case .primerTrim, .dedup:
                    self.statusLabel.stringValue = "Import is not available for this tab."
                }
            }
        }
    }

    /// Freezes the rows and the demux step's symmetry at the click, asks for the file, and runs
    /// `lungfish-cli fastq export sample-barcodes` behind an Operations row (Phase 2.12 lane 12.34, row A13). The rows
    /// may hold edits that are not saved, so they go to the leaf in a selection file and never as rendered output.
    @objc private func exportClicked(_ sender: NSButton) {
        guard let window else { return }
        let tab: FASTQSampleBarcodeTab
        let suggestedName: String
        switch activeTab {
        case .samples:
            tab = .samples
            suggestedName = "fastq-sample-metadata.csv"
        case .demux:
            tab = .demux
            suggestedName = "demux-pattern.csv"
        case .primerTrim, .dedup:
            statusLabel.stringValue = "Export is not available for this tab."
            return
        }
        // A name still being typed in a cell is in the rows frozen here, as it is for Save, Demultiplex and Detect.
        endCellEditing()
        ensureSingleDemuxStep()
        let selection = FASTQSampleBarcodeExport.selection(
            assignments: sampleAssignments,
            asymmetric: demuxSteps[0].symmetryMode == .asymmetric
        )
        let sourceURL = fastqURL
        let panel = ViewerFilePanelFactory.fastqMetadataExportPanel(suggestedName: suggestedName)

        Self.presentExportPanel(panel, window) { [weak self] outputURL in
            guard let self, let outputURL else { return }
            self.runSampleBarcodeExport(
                sourceURL: sourceURL, tab: tab, selection: selection, outputURL: outputURL
            ) { [weak self] message in self?.statusLabel.stringValue = message }
        }
    }

    /// Shows the Export panel as a sheet on the drawer's window and answers with the file the person chose, or nil on
    /// Cancel. Tests replace it, so no test opens a real panel, which leaks a defaults key into the run.
    static var presentExportPanel: @MainActor (NSSavePanel, NSWindow, @escaping @MainActor (URL?) -> Void) -> Void = {
        panel, window, answer in
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { answer(response == .OK ? panel.url : nil) }
        }
    }

    @objc private func importCustomKitClicked(_ sender: NSButton) {
        guard let window else { return }
        let panel = ViewerFilePanelFactory.fastqMetadataImportPanel(prompt: "Import Kit")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                do {
                    let name = url.deletingPathExtension().lastPathComponent
                    let set = try BarcodeKitRegistry.loadCustomKit(from: url, name: name)
                    if let existing = self.customBarcodeSets.firstIndex(where: { $0.id == set.id }) {
                        self.customBarcodeSets[existing] = set
                    } else {
                        self.customBarcodeSets.append(set)
                    }
                    self.allKits = BarcodeKitRegistry.builtinKits() + self.customBarcodeSets
                    self.rebuildPreferredSetPopup()
                    self.rebuildStepKitPopup()
                    self.ensureSingleDemuxStep()
                    self.demuxSteps[0].barcodeKitID = set.id
                    self.refreshStepDetail()
                    self.statusLabel.stringValue = "Imported custom barcode kit '\(set.displayName)'. Press Save to keep it with this project dataset."
                    self.notifyDemuxPlanChanged()
                } catch {
                    self.statusLabel.stringValue = "Custom kit import failed: \(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func removeCurrentCustomKitClicked(_ sender: NSButton) {
        ensureSingleDemuxStep()
        let currentKitID = demuxSteps[0].barcodeKitID
        guard let customIndex = customBarcodeSets.firstIndex(where: { $0.id == currentKitID }) else {
            statusLabel.stringValue = "Selected kit is built in and cannot be removed."
            return
        }
        let removed = customBarcodeSets.remove(at: customIndex)
        if preferredBarcodeSetID == removed.id {
            preferredBarcodeSetID = nil
        }
        allKits = BarcodeKitRegistry.builtinKits() + customBarcodeSets
        rebuildPreferredSetPopup()
        rebuildStepKitPopup()
        demuxSteps[0].barcodeKitID = allKits.first?.id ?? ""
        refreshStepDetail()
        statusLabel.stringValue = "Removed custom barcode kit '\(removed.displayName)'. Press Save to keep the removal with this project dataset."
        notifyDemuxPlanChanged()
    }

    @objc private func stepDemultiplexClicked(_ sender: NSButton) {
        endCellEditing()
        onDemultiplex?(currentDemuxPlan(), allKits)
    }

    @objc private func saveClicked(_ sender: NSButton) {
        endCellEditing()
        delegate?.fastqMetadataDrawerViewDidSave(self, fastqURL: fastqURL, metadata: currentMetadata())
        showSaveResult()
    }

    /// Save's status line, also after a Save the person confirmed in a sheet.
    func showSaveResult() {
        statusLabel.stringValue = hasWaitingEdit || saveFailed
            ? "Not saved. Check that the dataset is still in the project and its folder can be written."
            : "Saved with this dataset. Demultiplex\u{2026} runs it."
    }

    private func notifyDemuxPlanChanged() {
        delegate?.fastqMetadataDrawerViewDidChangeDemuxPlan(self, plan: currentDemuxPlan())
    }

    private func encodeDemuxPlanToJSON(_ plan: DemultiplexPlan) -> String? {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(plan) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func decodeDemuxPlan(from json: String) -> DemultiplexPlan? {
        guard let data = json.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        return try? decoder.decode(DemultiplexPlan.self, from: data)
    }

    private func encodePrimerTrimConfigurationToJSON(_ configuration: FASTQPrimerTrimConfiguration?) -> String? {
        guard let configuration else { return nil }
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(configuration) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func decodePrimerTrimConfiguration(from json: String) -> FASTQPrimerTrimConfiguration? {
        guard let data = json.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        return try? decoder.decode(FASTQPrimerTrimConfiguration.self, from: data)
    }


    // MARK: - Barcode Detail Copy Support

    private func buildKitDetailContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy Selected Barcodes", action: #selector(copySelectedBarcodes(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Barcode IDs", action: #selector(copyBarcodeIDs(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Sequences", action: #selector(copyBarcodeSequences(_:)), keyEquivalent: "")
        return menu
    }

    /// The pasteboard the barcode copy commands write. Tests substitute a private one.
    var pasteboard: NSPasteboard = .general

    /// Standard copy: responder for Cmd+C.
    @objc func copy(_ sender: Any?) {
        guard window?.firstResponder === kitDetailTable else { return }
        copySelectedBarcodes(sender)
    }

    @objc func copySelectedBarcodes(_ sender: Any?) {
        let rows = kitDetailTable.selectedRowIndexes
        guard !rows.isEmpty else { return }
        var lines: [String] = ["ID\tSequence\tSecondary"]
        for row in rows {
            guard row < selectedKitBarcodes.count else { continue }
            let bc = selectedKitBarcodes[row]
            lines.append("\(bc.id)\t\(bc.i7Sequence)\t\(bc.i5Sequence ?? "")")
        }
        let text = lines.joined(separator: "\n")
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        statusLabel.stringValue = "Copied \(rows.count) barcode(s) to clipboard."
    }

    @objc func copyBarcodeIDs(_ sender: Any?) {
        let rows = kitDetailTable.selectedRowIndexes
        guard !rows.isEmpty else { return }
        let ids = rows.compactMap { row -> String? in
            guard row < selectedKitBarcodes.count else { return nil }
            return selectedKitBarcodes[row].id
        }
        pasteboard.clearContents()
        pasteboard.setString(ids.joined(separator: "\n"), forType: .string)
        statusLabel.stringValue = "Copied \(ids.count) barcode ID(s) to clipboard."
    }

    @objc func copyBarcodeSequences(_ sender: Any?) {
        let rows = kitDetailTable.selectedRowIndexes
        guard !rows.isEmpty else { return }
        var lines: [String] = []
        for row in rows {
            guard row < selectedKitBarcodes.count else { continue }
            lines.append(selectedKitBarcodes[row].i7Sequence)
        }
        pasteboard.clearContents()
        pasteboard.setString(lines.joined(separator: "\n"), forType: .string)
        statusLabel.stringValue = "Copied \(lines.count) sequence(s) to clipboard."
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(copySelectedBarcodes(_:))
            || menuItem.action == #selector(copyBarcodeIDs(_:))
            || menuItem.action == #selector(copyBarcodeSequences(_:)) {
            return !kitDetailTable.selectedRowIndexes.isEmpty
        }
        return true
    }

    var testDrawerDivider: FASTQDrawerDividerView { drawerDivider }

    /// The barcode table of the selected kit, for AX assertions.
    var testKitDetailTable: NSTableView { kitDetailTable }

    /// The number of barcodes the kit table shows.
    var kitDetailRowCount: Int { selectedKitBarcodes.count }

    /// Makes `row` the kit table's whole selection unless it is already
    /// part of it, so a row command acts on that row.
    func targetKitDetailSelection(toRow row: Int) {
        guard !kitDetailTable.selectedRowIndexes.contains(row) else { return }
        kitDetailTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    #if DEBUG
    /// Test-only: shows `entries` in the kit table with the three barcode
    /// columns, as selecting a kit on the Demultiplex tab does.
    func testShowKitBarcodes(_ entries: [BarcodeEntry]) {
        selectedKitBarcodes = entries
        if kitDetailTable.tableColumns.isEmpty {
            addColumn(to: kitDetailTable, id: "bcID", title: "ID", width: 80, editable: false)
            addColumn(to: kitDetailTable, id: "bcSequence", title: "Sequence", width: 260, editable: false)
            addColumn(to: kitDetailTable, id: "bcSecondary", title: "Secondary", width: 260, editable: false)
        }
        kitDetailScrollView.isHidden = false
        kitDetailTable.reloadData()
    }
    #endif
}

/// The kit barcode table's data source and delegate. The table is
/// view-based (unlike the drawer's editable sample table, which stays
/// cell-based) so every cell can carry the three copy commands as
/// accessibility custom actions. Performing one first makes the cell's row
/// the selection unless it already is, then copies the selection the way
/// the context menu does.
@MainActor
private final class KitDetailTableSource: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private weak var drawer: FASTQMetadataDrawerView?
    private static let cellIdentifier = NSUserInterfaceItemIdentifier("kit-barcode-cell")

    init(drawer: FASTQMetadataDrawerView) {
        self.drawer = drawer
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        drawer?.kitDetailRowCount ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let drawer, let column = tableColumn else { return nil }
        let cell = tableView.makeView(withIdentifier: Self.cellIdentifier, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = Self.cellIdentifier
            let field = NSTextField(labelWithString: "")
            field.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            field.lineBreakMode = .byTruncatingTail
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        cell.textField?.stringValue = (drawer.kitDetailValue(column: column.identifier.rawValue, row: row) as? String) ?? ""
        AccessibilityCellActions.install(accessibilityActions(for: cell), on: cell)
        return cell
    }

    private func accessibilityActions(for cellView: NSView) -> [NSAccessibilityCustomAction] {
        func action(_ name: String, _ body: @escaping @MainActor (FASTQMetadataDrawerView) -> Void) -> NSAccessibilityCustomAction {
            AccessibilityCellActions.makeAction(name: name) { [weak self, weak cellView] in
                guard let drawer = self?.drawer, let cellView,
                      let row = AccessibilityCellActions.currentRow(of: cellView) else { return }
                drawer.targetKitDetailSelection(toRow: row)
                body(drawer)
            }
        }
        return [
            action("Copy Selected Barcodes") { $0.copySelectedBarcodes(nil) },
            action("Copy Barcode IDs") { $0.copyBarcodeIDs(nil) },
            action("Copy Sequences") { $0.copyBarcodeSequences(nil) },
        ]
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Step fields whose formatter refuses the text

extension FASTQMetadataDrawerView: NSTextFieldDelegate {
    /// A Demux step field whose formatter refuses what was typed keeps the text in the field, and the plan keeps its value.
    /// The status line says which field it is, the range the field takes and that the text was not used, so the person
    /// who closes the window, saves or runs the plan does not lose the text with only a beep
    /// (FASTQ-DRAWER-REFUSED-FIELD-TEXT-DROPPED).
    public func control(_ control: NSControl, didFailToFormatString string: String, errorDescription error: String?) -> Bool {
        guard let field = control as? NSTextField, let formatter = field.formatter as? NumberFormatter,
              let low = formatter.minimum?.doubleValue, let high = formatter.maximum?.doubleValue else { return false }
        let label: NSTextField
        switch field {
        case stepErrorRateField: label = stepErrorLabel
        case stepOverlapField: label = stepOverlapLabel
        case stepDistance5Field: label = stepDistance5Label
        case stepDistance3Field: label = stepDistance3Label
        case stepMinInsertField: label = stepMinInsertLabel
        default: return false
        }
        let name = label.stringValue.hasSuffix(":") ? String(label.stringValue.dropLast()) : label.stringValue
        let range = formatter.allowsFloats
            ? "a number from \(String(format: "%.2f", low)) to \(String(format: "%.2f", high))"
            : "a whole number from \(Int(low)) to \(Int(high))"
        let typed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        statusLabel.stringValue = "\(name) takes \(range)." + (typed.isEmpty ? "" : " '\(typed)' was not used.")
        return false
    }
}
