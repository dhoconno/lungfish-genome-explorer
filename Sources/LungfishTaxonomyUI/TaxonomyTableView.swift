// TaxonomyTableView.swift - Hierarchical taxonomy table with NSOutlineView
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT
import AppKit
import LungfishIO
import LungfishKit
import LungfishWorkflow

// MARK: - TaxonomyTableView

/// A hierarchical taxonomy table using `NSOutlineView` for browsing classification results.
///
/// Displays the taxonomy tree as an expandable table with columns for taxon name
/// (with colored phylum dot), rank, direct reads, clade reads, and percentage.
/// Supports sorting, free-text search, per-column filtering, and selection
/// synchronization with the sunburst chart.
///
/// ## Columns
///
/// | Column | Content |
/// |--------|---------|
/// | Sample | Sample identifier for the row |
/// | Taxon Name | Name with colored phylum indicator dot |
/// | Rank | Taxonomic rank (Domain, Phylum, etc.) |
/// | Reads | Cumulative clade read count |
/// | Direct | Reads assigned exactly to this taxon |
/// | Bracken | Reads re-estimated by Bracken (hidden unless Bracken ran) |
/// | % | Clade reads as percent of all reads (unclassified included) |
///
/// ## Keyboard Shortcuts
///
/// In addition to NSOutlineView's built-in Left/Right arrow expand/collapse:
/// - **Option+Right Arrow**: Expand selected item and all its children recursively
/// - **Cmd+Shift+Right Arrow**: Expand all items in the tree
/// - **Cmd+Shift+Left Arrow**: Collapse all items in the tree
///
/// ## Usage
///
/// ```swift
/// let tableView = TaxonomyTableView()
/// tableView.tree = parsedTree
/// tableView.onNodeSelected = { node in
///     sunburst.selectedNode = node
/// }
/// ```
@MainActor
public class TaxonomyTableView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuItemValidation, ColumnFilterMenuHost,
    ResultRowMenuActions, OutlineExpandCollapseActions {

    /// The pasteboard the Copy Name command writes. Tests substitute a private one.
    var pasteboard: NSPasteboard = .general

    /// Shared column-header sort/filter menu (see `LungfishKit.ColumnHeaderFilterMenu`).
    private lazy var columnHeaderFilterMenuController = ColumnHeaderFilterMenu(host: self)

    /// Whether read-level actions
    /// (Extract Reads…, Verify with BLAST…) are meaningful for the
    /// classification result currently shown. CZ-ID imports have no
    /// per-read source IDs, so `CzIdResultViewController` already disables
    /// Extract on the shared `ClassifierActionBar` — but the table's own
    /// context menu offered the same actions regardless, leading the user
    /// into a dialog that could not succeed. This flag lets both surfaces
    /// agree.
    public var readLevelActionsAvailable = true

    // MARK: - Metadata Columns

    /// Controller for dynamic sample metadata columns (from imported CSV/TSV).
    let metadataColumns = MetadataColumnController.adoptingViewMemory()

    // MARK: - Data Properties

    /// The taxonomy tree to display.
    ///
    /// Setting this property reloads the outline view.
    public var tree: TaxonTree? {
        didSet {
            filteredNodeIDs = nil
            linkedSelectionContext = nil
            directMatchNodeIDs = []
            updateBrackenColumnVisibility()
            reloadData()
            // The field keeps its text and the headers keep their filter marks, so the new tree is filtered by both and the count tells the same story.
            if !filterText.isEmpty || columnFilterSet.isActive { applyFilter() }
        }
    }

    /// Result/run identity used to distinguish duplicated taxa across result sources.
    public var resultIdentity: String? {
        didSet {
            metadataColumns.persistenceKey = resultIdentity.map { "taxonomy.outline:\($0)" }
        }
    }

    /// The currently selected node.
    ///
    /// Setting this property programmatically scrolls the outline view to the node.
    /// Use `_selectedNode` directly when you need to clear the tracked node
    /// without triggering a programmatic selection change (e.g., during multi-select).
    public var selectedNode: TaxonNode? {
        get { _selectedNode }
        set {
            _selectedNode = newValue
            selectRowForNode(newValue)
        }
    }
    private var _selectedNode: TaxonNode?

    /// Called when the user selects a row.
    public var onNodeSelected: ((TaxonNode) -> Void)?

    /// Called when multiple rows are selected. Parameter is the count.
    public var onMultipleNodesSelected: ((Int) -> Void)?

    /// Fired when the user invokes "Extract Reads…" from the context menu or
    /// the action bar. The VC reads the current selection from the table view
    /// itself via `outlineView.selectedRowIndexes`.
    public var onExtractReadsRequested: (() -> Void)?

    /// Called when the search filter changes.
    ///
    /// The parameter is the set of taxId values currently passing the filter
    /// (including both direct matches and their ancestors), or `nil` when the
    /// filter is cleared. Consumers such as the sunburst chart can use this to
    /// dim excluded taxa.
    public var onFilterChanged: ((Set<Int>?) -> Void)?

    /// Called when the user right-clicks and selects an NCBI link or BLAST.
    public var onNCBITaxonomyRequested: ((TaxonNode) -> Void)?
    public var onNCBIGenBankRequested: ((TaxonNode) -> Void)?
    public var onNCBIPubMedRequested: ((TaxonNode) -> Void)?
    public var onBlastRequested: ((TaxonNode) -> Void)?

    /// Fallback sample ID to show in the "Sample" column when displaying a
    /// single-sample tree (no synthetic sample grouping nodes).
    public var currentSampleID: String?

    // MARK: - Search / Filter

    /// Current free-text filter query. Empty string means no text filter.
    ///
    /// Composes with the per-column header filters: a node is a direct match
    /// only when it satisfies both the query and every active column filter.
    var filterText: String = "" {
        didSet {
            guard filterText != oldValue else { return }
            applyFilter()
        }
    }

    /// The matching rows and their visible context, including a linked selection outside the filter.
    private(set) var filteredNodeIDs: Set<ObjectIdentifier>?
    private(set) var linkedSelectionContext: TaxonNode?

    /// Nodes that directly match the filter (not just ancestors).
    private var directMatchNodeIDs: Set<ObjectIdentifier> = []

    // MARK: - Sort State

    /// Current sort descriptor (nil = default: clade descending).
    private(set) var currentSortKey: String = ColumnID.reads
    private(set) var currentSortAscending: Bool = false

    // MARK: - Per-Column Filters

    /// Per-column filters applied via column header click menus.
    private var columnFilterSet = ColumnFilterSet()

    private var columnFilters: [String: ColumnFilter] {
        columnFilterSet.activeFiltersByColumn()
    }

    /// Original column titles before filter indicators were appended.
    private var originalColumnTitles: [String: String] = [:]

    /// Refreshes the outline view and updates column header filter indicators.
    private func reloadDataAndUpdateFilterIndicators() {
        ColumnFilter.updateColumnTitleIndicators(
            columns: outlineView.tableColumns,
            filters: columnFilters,
            originalTitles: &originalColumnTitles
        )
        applyFilter()
    }

    /// Column type hints — true = numeric, false = text.
    private let columnTypes: [String: Bool] = [
        ColumnID.sample: false,
        ColumnID.name: false,
        ColumnID.rank: false,
        ColumnID.reads: true,
        ColumnID.clade: true,
        ColumnID.bracken: true,
        ColumnID.percent: true,
    ]

    // MARK: - Suppression Flag

    /// When true, programmatic selection changes don't fire the delegate callback.
    /// Prevents infinite loops when syncing selection between sunburst and table.
    private var suppressSelectionCallback = false

    /// Stable selection IDs for sort/filter/tree replacement preservation.
    var selectionIdentities = SelectionIdentityStore<String>()

    // MARK: - Subviews

    private let scrollView = NSScrollView()
    internal let outlineView = TaxonomyOutlineView()
    let searchField = NSSearchField()
    private let countLabel = NSTextField(labelWithString: "")
    private let contentTypographyApplicator = ContentTypographyViewApplicator()
    private var contentTypographyObservation: ContentTypographyViewObservation?

    /// The Bracken column, retained so it can be shown or hidden depending on
    /// whether the loaded tree carries Bracken re-estimated abundances.
    private var brackenColumn: NSTableColumn?

    // MARK: - Column Identifiers

    private enum ColumnID {
        static let sample = "sample"
        static let name = "name"
        static let rank = "rank"
        static let reads = "reads"
        static let clade = "clade"
        static let bracken = "bracken"
        static let percent = "percent"
    }

    // MARK: - Initialization

    public override init(frame: NSRect) {
        super.init(frame: frame)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        setupHeader()
        setupOutlineView()
        setupLayout()
        contentTypographyObservation = ContentTypographyViewObservation(
            applicator: contentTypographyApplicator,
            rootProvider: { [weak self] in self },
            afterApply: { [weak self] in
                self?.layoutSubtreeIfNeeded()
            }
        )
    }

    // MARK: - Setup

    private func setupHeader() {
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "Filter taxa\u{2026}"
        searchField.target = self
        searchField.action = #selector(searchFieldChanged(_:))
        searchField.sendsSearchStringImmediately = true
        searchField.font = .systemFont(ofSize: 12)
        searchField.setAccessibilityLabel("Filter taxa")
        addSubview(searchField)

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        addSubview(countLabel)
    }

    private func setupOutlineView() {
        // Sample column
        let sampleCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ColumnID.sample))
        sampleCol.title = "Sample"
        sampleCol.headerToolTip = "Sample identifier for this classification row."
        sampleCol.minWidth = 90
        sampleCol.width = 130
        sampleCol.sortDescriptorPrototype = NSSortDescriptor(key: ColumnID.sample, ascending: true)
        outlineView.addTableColumn(sampleCol)

        // Name column (flexible width)
        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ColumnID.name))
        nameCol.title = "Taxon Name"
        nameCol.headerToolTip = "Scientific taxon name from the classifier taxonomy tree."
        nameCol.minWidth = 140
        nameCol.width = 200
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: ColumnID.name, ascending: true)
        outlineView.addTableColumn(nameCol)

        // Rank column
        let rankCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ColumnID.rank))
        rankCol.title = "Rank"
        rankCol.headerToolTip = "Taxonomic rank such as domain, family, genus, or species."
        rankCol.width = 70
        rankCol.minWidth = 50
        rankCol.sortDescriptorPrototype = NSSortDescriptor(key: ColumnID.rank, ascending: true)
        outlineView.addTableColumn(rankCol)

        // Reads column -- shows CLADE count (all reads in this taxon + descendants)
        // This is what users expect: "how many reads belong to this group?"
        let readsCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ColumnID.reads))
        readsCol.title = "Reads"
        readsCol.headerToolTip = "Clade read count: reads assigned to this taxon and descendants."
        readsCol.width = 80
        readsCol.minWidth = 50
        readsCol.sortDescriptorPrototype = NSSortDescriptor(key: ColumnID.reads, ascending: false)
        outlineView.addTableColumn(readsCol)

        // Direct column -- shows reads classified directly to this taxon (not descendants)
        let cladeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ColumnID.clade))
        cladeCol.title = "Direct"
        cladeCol.headerToolTip = "Direct read count: reads assigned exactly to this taxon."
        cladeCol.width = 80
        cladeCol.minWidth = 50
        cladeCol.sortDescriptorPrototype = NSSortDescriptor(key: ColumnID.clade, ascending: false)
        outlineView.addTableColumn(cladeCol)

        // Bracken column -- re-estimated abundance, hidden unless Bracken ran.
        let brackenCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ColumnID.bracken))
        brackenCol.title = "Bracken"
        brackenCol.headerToolTip = "Reads re-estimated by Bracken for this taxon."
        brackenCol.width = 85
        brackenCol.minWidth = 55
        brackenCol.sortDescriptorPrototype = NSSortDescriptor(key: ColumnID.bracken, ascending: false)
        brackenCol.isHidden = true
        outlineView.addTableColumn(brackenCol)
        brackenColumn = brackenCol

        // Percent column
        let pctCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ColumnID.percent))
        pctCol.title = "%"
        pctCol.headerToolTip = "Clade reads as a percent of all reads in the sample, unclassified reads included."
        pctCol.width = 55
        pctCol.minWidth = 40
        pctCol.sortDescriptorPrototype = NSSortDescriptor(key: ColumnID.percent, ascending: false)
        outlineView.addTableColumn(pctCol)

        outlineView.outlineTableColumn = nameCol
        // The header draws its arrow from the descriptors, and the rows start sorted by Reads, largest first. The
        // delegate is not set yet, so the table's own order stays as it started (TABLE-SORT-ARROW-FIRST-OPEN).
        outlineView.sortDescriptors = [NSSortDescriptor(key: ColumnID.reads, ascending: false)]
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.menu = buildContextMenu()
        outlineView.usesAlternatingRowBackgroundColors = true
        outlineView.rowHeight = 22
        outlineView.allowsColumnReordering = false
        outlineView.allowsMultipleSelection = true
        outlineView.headerView = NSTableHeaderView()
        outlineView.indentationPerLevel = 16

        // Wire the outline view's keyboard handler to this table view
        outlineView.taxonomyTableView = self

        // Install metadata column controller for dynamic sample metadata columns.
        metadataColumns.standardColumnNames = [
            "Sample", "Taxon Name", "Rank", "Reads", "Direct", "Bracken", "%",
        ]
        metadataColumns.install(on: outlineView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        addSubview(scrollView)
    }

    private func setupLayout() {
        // Use .defaultHigh priority for padding/spacing constraints so they
        // don't conflict with NSAutoresizingMaskLayoutConstraint (required
        // priority) when the NSSplitView container starts at zero size during
        // initial layout. Once the container has real bounds the constraints
        // are always satisfiable.
        let searchTop = searchField.topAnchor.constraint(equalTo: topAnchor, constant: 4)
        let searchLeading = searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)
        let searchHeight = searchField.heightAnchor.constraint(equalToConstant: 24)
        let labelGap = countLabel.leadingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: 8)
        let labelTrailing = countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        let scrollBottom = scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)

        for c in [searchTop, searchLeading, searchHeight, labelGap, labelTrailing, scrollBottom] {
            c.priority = .defaultHigh
        }

        NSLayoutConstraint.activate([
            searchTop,
            searchLeading,
            searchHeight,

            // Count label to the right of the search field.
            countLabel.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            labelGap,
            labelTrailing,

            // Scroll view fills remaining space
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollBottom,
        ])
    }

    // MARK: - Bracken Column Visibility

    /// Shows the Bracken column only when the loaded tree carries at least one
    /// Bracken re-estimated read count. Kraken2-only runs stay unchanged.
    private func updateBrackenColumnVisibility() {
        guard let brackenColumn else { return }
        let hasBracken = tree?.allNodes().contains { $0.brackenReads != nil } ?? false
        brackenColumn.isHidden = !hasBracken
    }

    // MARK: - Data Reload

    private func reloadData() {
        outlineView.reloadData()
        updateCountLabel()

        // The root is invisible. Expand each top-level row to show two levels on load.
        if let root = tree?.root {
            for child in sortedChildren(of: root) { outlineView.expandItem(child) }
        }
        restoreSelectionAfterDisplayedNodesChanged()
    }

    private func updateCountLabel() {
        guard let tree else {
            countLabel.stringValue = ""
            return
        }
        // The table draws the root's children and never the root, which is the stand-in of a pick of several samples or one
        // sample's own root row. The label counts the rows it draws, so for several samples it is the strip's "Taxon rows".
        let filtered = filteredNodeIDs.map { $0.count - ($0.contains(ObjectIdentifier(tree.root)) ? 1 : 0) }
        countLabel.stringValue = Self.countLabelText(filtered: filtered, total: tree.allNodes().count - 1)
    }

    /// The count label's words: "N of M taxon rows" while a filter narrows the table, "M taxon rows" otherwise.
    static func countLabelText(filtered: Int?, total: Int) -> String { filtered.map { "\($0) of \(total) taxon rows" } ?? "\(total) taxon rows" }

    /// A collapsed match needs only the normal expansion. Replace any prior linked selection.
    func revealLinkedSelection(_ node: TaxonNode?) {
        guard linkedSelectionContext !== node else { return }
        if linkedSelectionContext == nil, let node, filteredNodeIDs?.contains(ObjectIdentifier(node)) != false { return }
        applyFilter(revealing: node)
    }

    private func applyFilter(revealing result: TaxonNode? = nil) {
        let query = filterText.trimmingCharacters(in: .whitespaces).lowercased()
        // A filter on a hidden column does not apply. A tree with no Bracken estimate hides that column and its filter mark.
        var columns = columnFilterSet
        if brackenColumn?.isHidden == true { columns.removeFilters(for: ColumnID.bracken) }
        if query.isEmpty && !columns.isActive {
            filteredNodeIDs = nil
            directMatchNodeIDs = []
        } else {
            guard let tree else { return }

            var matches = Set<ObjectIdentifier>()
            var context = Set<ObjectIdentifier>()

            // The root is never drawn, so it is no row to match, and a match on it would list the whole table.
            for node in tree.allNodes() where node !== tree.root {
                // A node is a direct match only when it satisfies BOTH the free-text query and the active column filters.
                let passesQuery = query.isEmpty || nodeMatchesFilter(node: node, query: query)
                let passesColumns = columns.matches { nodeMatchesColumnFilter($0, node: node) }
                guard passesQuery && passesColumns else { continue }

                matches.insert(ObjectIdentifier(node))

                // Include all ancestors so hierarchy context is preserved.
                var parent = node.parent
                while let p = parent {
                    context.insert(ObjectIdentifier(p))
                    parent = p.parent
                }

                // A text match shows its entire clade.
                if !query.isEmpty { insertDescendants(of: node, into: &context) }
            }

            directMatchNodeIDs = matches
            filteredNodeIDs = matches.union(context)
        }

        // A linked selection outside the filter is dimmed context until the next filter change.
        linkedSelectionContext = nil
        if let result, filteredNodeIDs?.contains(ObjectIdentifier(result)) == false {
            filteredNodeIDs?.formUnion(result.pathFromRoot().map(ObjectIdentifier.init))
            linkedSelectionContext = result
        }
        outlineView.reloadData()
        updateCountLabel()
        if linkedSelectionContext != nil { countLabel.stringValue += " · Includes a row outside filters" }
        if result == nil {
            if filteredNodeIDs != nil, let root = tree?.root { expandFilteredNodes(from: root) }
            restoreSelectionAfterDisplayedNodesChanged()
        }

        if let filteredNodeIDs, let tree {
            let visible = tree.allNodes().lazy.filter { filteredNodeIDs.contains(ObjectIdentifier($0)) }
            onFilterChanged?(Set(visible.map(\.taxId)))
        } else { onFilterChanged?(nil) }
    }

    /// Recursively collects every descendant identity of `node`.
    private func insertDescendants(of node: TaxonNode, into set: inout Set<ObjectIdentifier>) {
        for child in node.children {
            set.insert(ObjectIdentifier(child))
            insertDescendants(of: child, into: &set)
        }
    }

    // MARK: - Search

    @objc private func searchFieldChanged(_ sender: NSSearchField) {
        filterText = sender.stringValue
    }

    /// Global filter predicate that matches any visible taxonomy column.
    private func nodeMatchesFilter(node: TaxonNode, query: String) -> Bool {
        let pct = String(format: "%.1f%%", node.fractionClade * 100.0).lowercased()
        if sampleID(for: node).lowercased().contains(query) { return true }
        if node.name.lowercased().contains(query) { return true }
        if node.rank.displayName.lowercased().contains(query) { return true }
        if "\(node.readsClade)".contains(query) { return true }
        if "\(node.readsDirect)".contains(query) { return true }
        if let bracken = node.brackenReads, "\(bracken)".contains(query) { return true }
        if pct.contains(query) { return true }
        return false
    }

    private func expandFilteredNodes(from node: TaxonNode) {
        guard let filtered = filteredNodeIDs else { return }
        if filtered.contains(ObjectIdentifier(node)) {
            outlineView.expandItem(node)
            for child in node.children {
                expandFilteredNodes(from: child)
            }
        }
    }

    // MARK: - Selection Synchronization

    /// Selects and scrolls to the row for the given node.
    ///
    /// Called by the sunburst view to keep the table in sync.
    public func selectAndScrollTo(node: TaxonNode?) {
        selectRowForNode(node)
    }

    private func selectRowForNode(_ node: TaxonNode?) {
        guard let node else {
            selectionIdentities.clear()
            suppressSelectionCallback = true
            outlineView.deselectAll(nil)
            suppressSelectionCallback = false
            return
        }

        // Ensure the path to the node is expanded
        let path = node.pathFromRoot()
        for ancestor in path.dropLast() {
            outlineView.expandItem(ancestor)
        }

        let row = outlineView.row(forItem: node)
        if row >= 0 {
            if let id = selectionIdentity(for: node) {
                selectionIdentities.select([id])
            }
            suppressSelectionCallback = true
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            outlineView.scrollRowToVisible(row)
            suppressSelectionCallback = false
        }
    }

    // MARK: - Expand / Collapse

    /// Expands all items in the outline view.
    ///
    /// Accessible from View > Expand All (Cmd+Shift+Right) and Cmd+Shift+Right
    /// keyboard shortcut when the outline view has focus.
    ///
    /// Uses `expandItem(nil, expandChildren: true)` which tells NSOutlineView
    /// to expand the invisible root and all descendants recursively.
    public func expandAll() {
        guard tree != nil else { return }
        outlineView.expandItem(nil, expandChildren: true)
    }

    /// Collapses all items in the outline view.
    ///
    /// Accessible from View > Collapse All (Cmd+Shift+Left) and Cmd+Shift+Left
    /// keyboard shortcut when the outline view has focus.
    ///
    /// After collapsing, the top-level items (root's children) remain visible
    /// since they are always shown by the outline view.
    public func collapseAll() {
        guard tree != nil else { return }
        outlineView.collapseItem(nil, collapseChildren: true)
    }

    func setColumnFilterComposition(_ composition: ColumnFilterComposition) {
        guard columnFilterSet.composition != composition else { return }
        columnFilterSet.composition = composition
        reloadDataAndUpdateFilterIndicators()
    }

    /// Recursively expands the selected item and all its descendants.
    ///
    /// Triggered by Option+Right Arrow when the outline view has focus.
    public func expandSelectedRecursively() {
        let row = outlineView.selectedRow
        guard row >= 0, let node = outlineView.item(atRow: row) else { return }
        outlineView.expandItem(node, expandChildren: true)
    }

    // MARK: - Sorting

    /// Tests whether a TaxonNode passes a column filter.
    private func nodeMatchesColumnFilter(_ filter: ColumnFilter, node: TaxonNode) -> Bool {
        guard filter.isActive else { return true }
        switch filter.columnId {
        case ColumnID.sample:
            return filter.matchesString(sampleID(for: node))
        case ColumnID.name:
            return filter.matchesString(node.name)
        case ColumnID.rank:
            return filter.matchesString(node.rank.displayName)
        case ColumnID.reads:
            return filter.matchesNumeric(Double(node.readsClade))
        case ColumnID.clade:
            return filter.matchesNumeric(Double(node.readsDirect))
        case ColumnID.bracken:
            // Rows with no Bracken estimate never satisfy a Bracken filter.
            guard let bracken = node.brackenReads else { return false }
            return filter.matchesNumeric(Double(bracken))
        case ColumnID.percent:
            return filter.matchesNumeric(node.fractionClade * 100.0)
        default:
            // Metadata columns
            if filter.columnId.hasPrefix("metadata_"),
               let store = metadataColumns.store {
                let metaCol = String(filter.columnId.dropFirst("metadata_".count))
                let sid = sampleID(for: node)
                if let value = store.records[sid]?[metaCol] {
                    if let num = Double(value) {
                        return filter.matchesNumeric(num)
                    }
                    return filter.matchesString(value)
                }
                return false
            }
            return true
        }
    }

    /// Returns children of a node sorted by the current sort criteria.
    func sortedChildren(of node: TaxonNode) -> [TaxonNode] {
        var children = node.children

        // Apply text search filter
        if let filtered = filteredNodeIDs {
            children = children.filter { filtered.contains(ObjectIdentifier($0)) }
        }

        // Apply sort
        switch currentSortKey {
        case ColumnID.sample:
            children.sort {
                let l = sampleID(for: $0)
                let r = sampleID(for: $1)
                return currentSortAscending
                    ? l.localizedCaseInsensitiveCompare(r) == .orderedAscending
                    : l.localizedCaseInsensitiveCompare(r) == .orderedDescending
            }
        case ColumnID.name:
            children.sort { currentSortAscending
                ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending
            }
        case ColumnID.rank:
            children.sort { currentSortAscending
                ? $0.rank.ringIndex < $1.rank.ringIndex
                : $0.rank.ringIndex > $1.rank.ringIndex
            }
        case ColumnID.reads:
            // "Reads" column shows clade counts
            children.sort { currentSortAscending
                ? $0.readsClade < $1.readsClade
                : $0.readsClade > $1.readsClade
            }
        case ColumnID.clade:
            // "Direct" column shows direct counts
            children.sort { currentSortAscending
                ? $0.readsDirect < $1.readsDirect
                : $0.readsDirect > $1.readsDirect
            }
        case ColumnID.bracken:
            // Rows without a Bracken estimate sort last in both directions.
            children.sort { lhs, rhs in
                switch (lhs.brackenReads, rhs.brackenReads) {
                case let (l?, r?):
                    return currentSortAscending ? l < r : l > r
                case (nil, _?):
                    return false
                case (_?, nil):
                    return true
                case (nil, nil):
                    return false
                }
            }
        case ColumnID.percent:
            children.sort { currentSortAscending
                ? $0.fractionClade < $1.fractionClade
                : $0.fractionClade > $1.fractionClade
            }
        default:
            // Default: clade descending
            children.sort { $0.readsClade > $1.readsClade }
        }

        return children
    }

    // MARK: - Context Menu

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        // Extraction
        menu.addItem(ResultRowCommand.extractReads.makeContextMenuItem(target: nil, action: #selector(contextExtractReads(_:))))

        menu.addItem(.separator())

        // Expand/Collapse
        menu.addItem(withTitle: "Expand",
                     action: #selector(contextExpandItem(_:)),
                     keyEquivalent: "")
        menu.addItem(withTitle: "Expand All Below",
                     action: #selector(contextExpandAllBelow(_:)),
                     keyEquivalent: "")
        menu.addItem(withTitle: "Collapse",
                     action: #selector(contextCollapseItem(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Expand All",
                     action: #selector(expandAllOutlineItems(_:)),
                     keyEquivalent: "")
        menu.addItem(withTitle: "Collapse All",
                     action: #selector(collapseAllOutlineItems(_:)),
                     keyEquivalent: "")

        menu.addItem(.separator())

        // BLAST
        let blastItem = ResultRowCommand.blastVerify.makeContextMenuItem(target: nil, action: #selector(contextBlastReads(_:)))
        blastItem.image = NSImage(systemSymbolName: "bolt.circle", accessibilityDescription: "BLAST")
        menu.addItem(blastItem)

        menu.addItem(.separator())

        // NCBI links, the shared flat items (UX-3E-LABELS section 4)
        menu.addItem(ResultRowCommand.openTaxonomyOnNCBI.makeContextMenuItem(target: nil, action: #selector(contextOpenNCBITaxonomy(_:))))
        menu.addItem(ResultRowCommand.openGenBank.makeContextMenuItem(target: nil, action: #selector(contextOpenNCBIGenBank(_:))))
        menu.addItem(ResultRowCommand.searchPubMed.makeContextMenuItem(target: nil, action: #selector(contextOpenNCBIPubMed(_:))))

        menu.addItem(.separator())

        // Copy
        menu.addItem(ResultRowCommand.copyName.makeContextMenuItem(target: nil, action: #selector(contextCopyName(_:))))

        return menu
    }

    // MARK: - Menu Item Validation

    /// The row a command acts on: the right-clicked row while a context
    /// menu is up, otherwise the selected row (the menu bar and keyboard
    /// route).
    private var commandRow: Int {
        outlineView.clickedRow >= 0 ? outlineView.clickedRow : outlineView.selectedRow
    }

    /// Whether the expand/collapse commands apply to `row`: a leaf offers
    /// neither, a collapsed branch offers the two Expand commands, and an
    /// expanded branch offers Collapse.
    private func canExpand(item: Any) -> Bool {
        outlineView.isExpandable(item) && !outlineView.isItemExpanded(item)
    }

    private func canCollapse(item: Any) -> Bool {
        outlineView.isExpandable(item) && outlineView.isItemExpanded(item)
    }

    private func canExpand(row: Int) -> Bool {
        row >= 0 && outlineView.item(atRow: row).map { canExpand(item: $0) } == true
    }

    private func canCollapse(row: Int) -> Bool {
        row >= 0 && outlineView.item(atRow: row).map { canCollapse(item: $0) } == true
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        // The context menu follows the right-clicked row. The Selection >
        // Table Row items of the menu bar follow the selected row alone, so a
        // stale clicked row from an earlier right-click never answers for them.
        let contextNode = actionableNode(at: commandRow)
        let selectedNode = actionableNode(at: outlineView.selectedRow)

        switch menuItem.action {
        case #selector(contextBlastReads(_:)):
            guard readLevelActionsAvailable else { return false }
            return contextNode != nil && selectedActionableNodesByIdentity().count <= 1
        case #selector(blastVerifySelectedRow(_:)):
            guard readLevelActionsAvailable else { return false }
            return selectedNode != nil && selectedActionableNodesByIdentity().count <= 1
        case #selector(contextOpenNCBITaxonomy(_:)), #selector(contextOpenNCBIGenBank(_:)),
             #selector(contextOpenNCBIPubMed(_:)), #selector(contextCopyName(_:)):
            return contextNode != nil
        case #selector(openSelectedRowTaxonomyOnNCBI(_:)), #selector(openSelectedRowGenBank(_:)),
             #selector(searchPubMedForSelectedRow(_:)), #selector(copySelectedRowName(_:)):
            return selectedNode != nil
        case #selector(contextExtractReads(_:)):
            guard readLevelActionsAvailable else { return false }
            return !selectedActionableNodesByIdentity().isEmpty || contextNode != nil
        case #selector(extractReadsForSelectedRows(_:)):
            guard readLevelActionsAvailable else { return false }
            return !selectedActionableNodesByIdentity().isEmpty
        case #selector(contextExpandItem(_:)), #selector(contextExpandAllBelow(_:)):
            return canExpand(row: commandRow)
        case #selector(contextCollapseItem(_:)):
            return canCollapse(row: commandRow)
        case #selector(expandAllOutlineItems(_:)), #selector(collapseAllOutlineItems(_:)):
            return tree != nil
        default:
            return true
        }
    }

    // MARK: - Row commands

    /// Menu commands use the selection, falling back to the clicked row.
    private func extractReads(targeting row: Int) {
        if selectedActionableNodesByIdentity().isEmpty {
            selectClickedRowForContextMenuIfNeeded(row)
        }
        onExtractReadsRequested?()
    }

    private func copyName(ofRow row: Int) {
        guard let node = actionableNode(at: row) else { return }
        pasteboard.clearContents()
        pasteboard.setString(node.name, forType: .string)
    }

    private func blastReads(ofRow row: Int) {
        guard let node = actionableNode(at: row) else { return }
        selectClickedRowForContextMenuIfNeeded(row)
        onBlastRequested?(node)
    }

    private func expand(row: Int, children: Bool) {
        guard row >= 0, let node = outlineView.item(atRow: row) else { return }
        outlineView.expandItem(node, expandChildren: children)
    }

    private func collapse(row: Int) {
        guard row >= 0, let node = outlineView.item(atRow: row) else { return }
        outlineView.collapseItem(node)
    }

    @objc private func contextExtractReads(_ sender: Any?) {
        extractReads(targeting: commandRow)
    }

    @objc private func contextCopyName(_ sender: Any?) {
        copyName(ofRow: commandRow)
    }

    @objc private func contextExpandItem(_ sender: Any?) {
        expand(row: commandRow, children: false)
    }

    @objc private func contextExpandAllBelow(_ sender: Any?) {
        expand(row: commandRow, children: true)
    }

    @objc private func contextCollapseItem(_ sender: Any?) {
        collapse(row: commandRow)
    }

    /// View > Expand All and the context menu's Expand All.
    @objc public func expandAllOutlineItems(_ sender: Any?) {
        expandAll()
    }

    /// View > Collapse All and the context menu's Collapse All.
    @objc public func collapseAllOutlineItems(_ sender: Any?) {
        collapseAll()
    }

    @objc private func contextBlastReads(_ sender: Any?) {
        blastReads(ofRow: commandRow)
    }

    @objc private func contextOpenNCBITaxonomy(_ sender: Any?) {
        guard let node = actionableNode(at: commandRow) else { return }
        onNCBITaxonomyRequested?(node)
    }

    @objc private func contextOpenNCBIGenBank(_ sender: Any?) {
        guard let node = actionableNode(at: commandRow) else { return }
        onNCBIGenBankRequested?(node)
    }

    @objc private func contextOpenNCBIPubMed(_ sender: Any?) {
        guard let node = actionableNode(at: commandRow) else { return }
        onNCBIPubMedRequested?(node)
    }

    // MARK: - Selection > Table Row (ResultRowMenuActions)

    @objc public func extractReadsForSelectedRows(_ sender: Any?) {
        extractReads(targeting: outlineView.selectedRow)
    }

    @objc public func blastVerifySelectedRow(_ sender: Any?) {
        blastReads(ofRow: outlineView.selectedRow)
    }

    @objc public func copySelectedRowName(_ sender: Any?) {
        copyName(ofRow: outlineView.selectedRow)
    }

    @objc public func openSelectedRowTaxonomyOnNCBI(_ sender: Any?) {
        guard let node = actionableNode(at: outlineView.selectedRow) else { return }
        onNCBITaxonomyRequested?(node)
    }

    @objc public func openSelectedRowGenBank(_ sender: Any?) {
        guard let node = actionableNode(at: outlineView.selectedRow) else { return }
        onNCBIGenBankRequested?(node)
    }

    @objc public func searchPubMedForSelectedRow(_ sender: Any?) {
        guard let node = actionableNode(at: outlineView.selectedRow) else { return }
        onNCBIPubMedRequested?(node)
    }

    // MARK: - Accessibility cell actions

    /// Resolve the row at invocation because expanding or reloading the outline can move it.
    private func accessibilityActions(for cellView: NSView, node: TaxonNode) -> [NSAccessibilityCustomAction] {
        guard actionableNode(node) != nil else { return [] }
        func action(_ name: String, _ body: @escaping @MainActor (TaxonomyTableView, Int) -> Void) -> NSAccessibilityCustomAction {
            AccessibilityCellActions.makeAction(name: name) { [weak self, weak cellView] in
                guard let self, let cellView, let row = AccessibilityCellActions.currentRow(of: cellView) else { return }
                body(self, row)
            }
        }
        var actions: [NSAccessibilityCustomAction] = []
        if readLevelActionsAvailable {
            actions.append(action(ResultRowCommand.extractReads.title) { table, row in
                guard table.readLevelActionsAvailable, let target = table.actionableNode(at: row) else { return }
                table.selectClickedRowForContextMenuIfNeeded(row)
                // A selection callback can rebuild the outline. Only extract the addressed row.
                let selected = table.selectedActionableNodesByIdentity()
                guard table.readLevelActionsAvailable, table.outlineView.selectedRowIndexes == IndexSet(integer: row),
                      table.actionableNode(at: row) === target, selected.count == 1, selected.first === target else { return }
                table.onExtractReadsRequested?()
            })
        }
        if canExpand(item: node) {
            actions.append(action("Expand") { table, row in table.expand(row: row, children: false) })
            actions.append(action("Expand All Below") { table, row in table.expand(row: row, children: true) })
        }
        if canCollapse(item: node) {
            actions.append(action("Collapse") { table, row in table.collapse(row: row) })
        }
        if readLevelActionsAvailable {
            actions.append(action(ResultRowCommand.blastVerify.title) { table, row in table.blastReads(ofRow: row) })
        }
        actions.append(action(ResultRowCommand.openTaxonomyOnNCBI.title) { table, row in
            guard let node = table.actionableNode(at: row) else { return }
            table.onNCBITaxonomyRequested?(node)
        })
        actions.append(action(ResultRowCommand.openGenBank.title) { table, row in
            guard let node = table.actionableNode(at: row) else { return }
            table.onNCBIGenBankRequested?(node)
        })
        actions.append(action(ResultRowCommand.searchPubMed.title) { table, row in
            guard let node = table.actionableNode(at: row) else { return }
            table.onNCBIPubMedRequested?(node)
        })
        actions.append(action(ResultRowCommand.copyName.title) { table, row in table.copyName(ofRow: row) })
        return actions
    }

    /// Reinstalls the cell actions of the row showing `item`, since the
    /// outline keeps the same cell views when a row expands or collapses.
    private func refreshAccessibilityActions(forItem item: Any) {
        guard let node = item as? TaxonNode else { return }
        let row = outlineView.row(forItem: node)
        guard row >= 0 else { return }
        for column in 0..<outlineView.numberOfColumns {
            guard let cell = outlineView.view(atColumn: column, row: row, makeIfNecessary: false) else { continue }
            AccessibilityCellActions.install(accessibilityActions(for: cell, node: node), on: cell)
        }
    }

    public func outlineViewItemDidExpand(_ notification: Notification) {
        if let item = notification.userInfo?["NSObject"] { refreshAccessibilityActions(forItem: item) }
    }

    public func outlineViewItemDidCollapse(_ notification: Notification) {
        if let item = notification.userInfo?["NSObject"] { refreshAccessibilityActions(forItem: item) }
    }

    // MARK: - NSOutlineViewDataSource

    public func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let tree else { return 0 }

        let node: TaxonNode
        if let item = item as? TaxonNode {
            node = item
        } else {
            node = tree.root
        }

        return sortedChildren(of: node).count
    }

    public func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        let node: TaxonNode
        if let item = item as? TaxonNode {
            node = item
        } else {
            node = tree!.root
        }

        return sortedChildren(of: node)[index]
    }

    public func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? TaxonNode else { return false }
        if let filtered = filteredNodeIDs {
            return node.children.contains { filtered.contains(ObjectIdentifier($0)) }
        }
        return !node.children.isEmpty
    }

    public func outlineView(
        _ outlineView: NSOutlineView,
        sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]
    ) {
        guard let descriptor = outlineView.sortDescriptors.first,
              let key = descriptor.key else { return }
        currentSortKey = key
        currentSortAscending = descriptor.ascending
        outlineView.reloadData()
        restoreSelectionAfterDisplayedNodesChanged()
    }

    // MARK: - Column Header Filter Menus

    public func outlineView(_ outlineView: NSOutlineView, didClick tableColumn: NSTableColumn) {
        guard let headerView = outlineView.headerView else { return }
        columnHeaderFilterMenuController.show(for: tableColumn, in: headerView)
    }

    // MARK: - ColumnFilterMenuHost

    public var columnHeaderFilterMenuColumns: [NSTableColumn] { outlineView.tableColumns }

    public func columnHeaderFilterMenu(isNumericColumn columnId: String) -> Bool {
        columnTypes[columnId] ?? false
    }

    public var columnHeaderFilterMenuFilterSet: ColumnFilterSet { columnFilterSet }

    public func columnHeaderFilterMenu(replaceFilterFor columnId: String, with filter: ColumnFilter) {
        columnFilterSet.replaceFilters(for: columnId, with: filter)
    }

    public func columnHeaderFilterMenu(removeFilterFor columnId: String) {
        columnFilterSet.removeFilters(for: columnId)
    }

    public func columnHeaderFilterMenuRemoveAllFilters() {
        columnFilterSet.removeAll()
    }

    public func columnHeaderFilterMenu(setComposition composition: ColumnFilterComposition) {
        columnFilterSet.composition = composition
    }

    public func columnHeaderFilterMenu(sortByKey key: String, ascending: Bool) {
        currentSortKey = key
        currentSortAscending = ascending
        outlineView.reloadData()
        restoreSelectionAfterDisplayedNodesChanged()
    }

    public func columnHeaderFilterMenuFiltersDidChange() {
        reloadDataAndUpdateFilterIndicators()
    }

    public var columnHeaderFilterMenuWindow: NSWindow? { window }
    // MARK: - NSOutlineViewDelegate

    public func outlineView(
        _ outlineView: NSOutlineView,
        viewFor tableColumn: NSTableColumn?,
        item: Any
    ) -> NSView? {
        guard let node = item as? TaxonNode,
              let column = tableColumn else { return nil }
        guard let cell = makeCell(for: node, column: column, in: outlineView) else { return nil }
        AccessibilityCellActions.install(accessibilityActions(for: cell, node: node), on: cell)
        return cell
    }

    private func makeCell(for node: TaxonNode, column: NSTableColumn, in outlineView: NSOutlineView) -> NSView? {
        let colID = column.identifier.rawValue

        switch colID {
        case ColumnID.sample:
            return makeTextCell(text: sampleID(for: node), alignment: .left)
        case ColumnID.name:
            return makeNameCell(for: node)
        case ColumnID.rank:
            return makeTextCell(text: node.rank.displayName, alignment: .center)
        case ColumnID.reads:
            return makeNumberCell(value: node.readsClade)
        case ColumnID.clade:
            return makeNumberCell(value: node.readsDirect)
        case ColumnID.bracken:
            guard let bracken = node.brackenReads else {
                return makeNumberCell(text: "")
            }
            return makeNumberCell(value: bracken)
        case ColumnID.percent:
            return makePercentCell(for: node)
        default:
            // Check for dynamic metadata columns
            if let cell = metadataColumns.cellForColumn(column, in: outlineView, sampleId: sampleID(for: node)) {
                return cell
            }
            return nil
        }
    }

    public func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelectionCallback else { return }

        updateSelectionIdentitiesFromOutlineSelection()
        emitSelectionCallbacks(for: selectedNodesByIdentity())
    }

    func selectedActionableNodesByIdentity() -> [TaxonNode] {
        selectedNodesByIdentity().filter { actionableNode($0) != nil }
    }

    private func updateSelectionIdentitiesFromOutlineSelection() {
        let selected = selectedNodesFromCurrentIndexes()
        let ids = selected.compactMap(selectionIdentity(for:))
        if ids.count == selected.count, !ids.isEmpty {
            selectionIdentities.select(ids)
        } else {
            selectionIdentities.clear()
        }
    }

    func restoreSelectionAfterDisplayedNodesChanged() {
        guard let visibleIDs = visibleSelectionIdentities() else { return }
        let previousIDs = selectionIdentities.selectedIDs
        guard !previousIDs.isEmpty else {
            restoreOutlineSelection([])
            return
        }

        selectionIdentities.removeSelectionsNotVisible(in: visibleIDs)
        restoreOutlineSelection(selectionIdentities.visibleIndexes(in: visibleIDs))
        if selectionIdentities.selectedIDs.isEmpty {
            emitSelectionCallbacks(for: [])
        } else {
            emitSelectionCallbacks(for: selectedNodesByIdentity())
        }
    }

    private func restoreOutlineSelection(_ indexes: IndexSet) {
        suppressSelectionCallback = true
        outlineView.selectRowIndexes(indexes, byExtendingSelection: false)
        suppressSelectionCallback = false
    }

    private func selectedNodesByIdentity() -> [TaxonNode] {
        guard let visible = visibleSelectionNodesAndIdentities(),
              !selectionIdentities.selectedIDs.isEmpty else {
            return selectedNodesFromCurrentIndexes()
        }

        let selectedIDs = selectionIdentities.selectedIDs
        return visible.compactMap { node, identity in
            selectedIDs.contains(identity) ? node : nil
        }
    }

    private func selectedNodesFromCurrentIndexes() -> [TaxonNode] {
        outlineView.selectedRowIndexes.compactMap { row in
            guard row >= 0 else { return nil }
            return outlineView.item(atRow: row) as? TaxonNode
        }
    }

    func visibleSelectionIdentities() -> [String]? {
        visibleSelectionNodesAndIdentities()?.map(\.identity)
    }

    private func visibleSelectionNodesAndIdentities() -> [(node: TaxonNode, identity: String)]? {
        var visible: [(node: TaxonNode, identity: String)] = []
        visible.reserveCapacity(outlineView.numberOfRows)
        for row in 0..<outlineView.numberOfRows {
            guard let node = outlineView.item(atRow: row) as? TaxonNode,
                  let identity = selectionIdentity(for: node) else {
                return nil
            }
            visible.append((node, identity))
        }
        return visible
    }

    func selectionIdentity(for node: TaxonNode) -> String? {
        [
            "kraken2",
            resultIdentity ?? "unknown-result",
            sampleID(for: node),
            String(node.taxId),
            node.rank.code,
            node.name,
        ].joined(separator: "\u{1F}")
    }

    private func actionableNode(_ node: TaxonNode) -> TaxonNode? {
        node.taxId <= 1 ? nil : node
    }

    private func selectClickedRowForContextMenuIfNeeded(_ row: Int) {
        guard let node = actionableNode(at: row) else { return }
        if let id = selectionIdentity(for: node) {
            selectionIdentities.select([id])
            restoreOutlineSelection(IndexSet(integer: row))
            emitSelectionCallbacks(for: [node])
        }
    }

    private func emitSelectionCallbacks(for selectedNodes: [TaxonNode]) {
        if selectedNodes.count == 1, let node = selectedNodes.first {
            selectedNode = node
            onNodeSelected?(node)
        } else if selectedNodes.count > 1 {
            suppressSelectionCallback = true
            _selectedNode = nil
            suppressSelectionCallback = false
            onMultipleNodesSelected?(selectedNodes.count)
        } else {
            selectedNode = nil
            if let root = tree?.root {
                onNodeSelected?(root)
            }
        }
    }

    // MARK: - Cell Factories

    /// Creates a name cell with a phylum-colored indicator dot.
    private func makeNameCell(for node: TaxonNode) -> NSView {
        let cellView = NSTableCellView()
        cellView.identifier = NSUserInterfaceItemIdentifier(ColumnID.name)

        // Colored dot
        let dot = PhylumDotView(frame: NSRect(x: 0, y: 5, width: 8, height: 8))
        dot.color = PhylumPalette.color(for: node)
        dot.translatesAutoresizingMaskIntoConstraints = false

        // Name label
        let textField = NSTextField(labelWithString: node.name)
        textField.font = .systemFont(ofSize: 12)
        textField.lineBreakMode = .byTruncatingTail
        textField.translatesAutoresizingMaskIntoConstraints = false

        // Dim non-matching nodes during filter
        if filteredNodeIDs != nil, !directMatchNodeIDs.contains(ObjectIdentifier(node)) {
            textField.textColor = .tertiaryLabelColor
        } else {
            textField.textColor = .labelColor
        }

        cellView.addSubview(dot)
        cellView.addSubview(textField)
        cellView.textField = textField

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 2),
            dot.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),

            textField.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 4),
            textField.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -2),
            textField.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
        ])

        // Accessibility
        dot.setAccessibilityRole(.image)
        let (phylumIndex, _) = PhylumPalette.phylumInfo(for: node)
        dot.setAccessibilityLabel("Phylum color: slot \(phylumIndex)")

        return cellView
    }

    /// Creates a simple text cell.
    private func makeTextCell(text: String, alignment: NSTextAlignment) -> NSView {
        let cellView = NSTableCellView()
        let textField = NSTextField(labelWithString: text)
        textField.font = .systemFont(ofSize: 12)
        textField.alignment = alignment
        textField.translatesAutoresizingMaskIntoConstraints = false
        cellView.addSubview(textField)
        cellView.textField = textField

        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 2),
            textField.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -2),
            textField.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
        ])

        return cellView
    }

    /// Creates a right-aligned numeric cell.
    private func makeNumberCell(value: Int) -> NSView {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        return makeNumberCell(text: formatter.string(from: NSNumber(value: value)) ?? "\(value)")
    }

    /// Creates a right-aligned numeric cell from pre-formatted text.
    ///
    /// Pass an empty string for columns whose value is absent for a row (for
    /// example the Bracken column on a taxon Bracken did not re-estimate).
    private func makeNumberCell(text: String) -> NSView {
        let cellView = NSTableCellView()
        let textField = NSTextField(labelWithString: text)
        textField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        textField.alignment = .right
        textField.translatesAutoresizingMaskIntoConstraints = false
        cellView.addSubview(textField)
        cellView.textField = textField

        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 2),
            textField.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -2),
            textField.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
        ])

        return cellView
    }

    /// Creates a percent cell with a background bar indicator.
    private func makePercentCell(for node: TaxonNode) -> NSView {
        let percentage = node.fractionClade * 100
        let text = String(format: "%.1f%%", percentage)

        let cellView = NSTableCellView()

        // Background bar
        let barView = NSView()
        barView.translatesAutoresizingMaskIntoConstraints = false
        let barColor = PhylumPalette.color(for: node).withAlphaComponent(0.2)
        barView.layer = CALayer()
        barView.layer?.backgroundColor = barColor.cgColor
        cellView.addSubview(barView)

        // Percentage label
        let textField = NSTextField(labelWithString: text)
        textField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        textField.alignment = .right
        textField.translatesAutoresizingMaskIntoConstraints = false
        cellView.addSubview(textField)
        cellView.textField = textField

        // Bar width proportional to percentage (max 100%)
        let barFraction = min(1.0, max(0.0, CGFloat(node.fractionClade)))

        NSLayoutConstraint.activate([
            barView.leadingAnchor.constraint(equalTo: cellView.leadingAnchor),
            barView.topAnchor.constraint(equalTo: cellView.topAnchor, constant: 1),
            barView.bottomAnchor.constraint(equalTo: cellView.bottomAnchor, constant: -1),
            barView.widthAnchor.constraint(equalTo: cellView.widthAnchor, multiplier: barFraction),

            textField.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 2),
            textField.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -2),
            textField.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
        ])

        return cellView
    }

    /// Returns sample identifier for a taxonomy node in merged multi-sample trees.
    private func sampleID(for node: TaxonNode) -> String {
        var current: TaxonNode? = node
        while let c = current {
            if c.parent?.taxId == 1, c.taxId < 0 {
                return c.name
            }
            current = c.parent
        }
        return currentSampleID ?? ""
    }

    private func actionableNode(at row: Int) -> TaxonNode? {
        guard row >= 0, let node = outlineView.item(atRow: row) as? TaxonNode else { return nil }
        if node.taxId <= 1 { return nil } // Root and synthetic sample grouping rows.
        return node
    }

    #if DEBUG
    /// Test-only: whether the Bracken column is shown for the loaded tree.
    public var testingIsBrackenColumnVisible: Bool {
        brackenColumn.map { !$0.isHidden } ?? false
    }

    /// Test-only: the outline view's configured context menu, exposed so
    /// menu-wiring tests do not need to reach into a private subview.
    public var testingContextMenu: NSMenu? {
        outlineView.menu
    }

    /// Test-only: the words the count label shows now.
    var testingCountLabelText: String { countLabel.stringValue }

    /// Test-only: installs a minimal taxonomy tree so
    /// `outlineView.selectedRowIndexes` can hold a non-empty actionable
    /// selection, then programmatically selects the given indices.
    ///
    /// Used by menu validation tests to exercise `validateMenuItem(_:)`
    /// without needing a full Kraken2 classification result to back the table.
    public func setTestingSelection(indices: [Int]) {
        let rowCount = (indices.max() ?? -1) + 1
        let root = TaxonNode(
            taxId: 1,
            name: "root",
            rank: .root,
            depth: 0,
            readsDirect: 0,
            readsClade: max(rowCount, 1),
            fractionClade: 1,
            fractionDirect: 0,
            parentTaxId: nil
        )
        for index in 0..<max(rowCount, 1) {
            root.addChild(TaxonNode(
                taxId: 10_000 + index,
                name: "taxon-\(index)",
                rank: .species,
                depth: 1,
                readsDirect: 1,
                readsClade: 1,
                fractionClade: 1,
                fractionDirect: 1,
                parentTaxId: root.taxId
            ))
        }
        tree = TaxonTree(root: root, unclassifiedNode: nil, totalReads: max(rowCount, 1))
        outlineView.selectRowIndexes(IndexSet(indices), byExtendingSelection: false)
    }

    /// Test-only: fires `contextExtractReads(_:)` directly so I3 tests can
    /// verify the menu-click wiring without synthesizing AppKit events.
    public func simulateContextMenuExtractReads() {
        contextExtractReads(nil)
    }

    func testingApplyColumnFilter(_ filter: ColumnFilter) {
        columnFilterSet.replaceFilters(for: filter.columnId, with: filter)
        reloadDataAndUpdateFilterIndicators()
    }

    /// Test-only: removes every active column filter.
    func testingClearColumnFilters() {
        columnFilterSet.removeAll()
        reloadDataAndUpdateFilterIndicators()
    }

    /// Test-only: drives the free-text search field the way typing into it
    /// does, so filter composition can be exercised without AppKit events.
    func testingSetFilterText(_ text: String) {
        searchField.stringValue = text
        filterText = text
    }

    /// Test-only: applies a column sort without going through the header menu.
    func testingSortByColumn(_ columnId: String, ascending: Bool) {
        currentSortKey = columnId
        currentSortAscending = ascending
        outlineView.reloadData()
    }

    #endif
}

// MARK: - TaxonomyOutlineView

/// Custom NSOutlineView subclass that intercepts keyboard shortcuts for
/// taxonomy tree navigation.
///
/// Handles:
/// - **Option+Right Arrow**: Expand selected item and all children recursively
/// - **Cmd+Shift+Right Arrow**: Expand all items in the tree
/// - **Cmd+Shift+Left Arrow**: Collapse all items in the tree
///
/// Left Arrow / Right Arrow for expand/collapse of individual items are
/// handled by NSOutlineView's built-in behavior and are not overridden here.
@MainActor
public class TaxonomyOutlineView: NSOutlineView {

    /// Back-reference to the owning table view for expand/collapse operations.
    weak var taxonomyTableView: TaxonomyTableView?

    /// Intercepts keyboard shortcuts for tree navigation.
    ///
    /// This override catches modifier+arrow combinations before they reach
    /// the default NSOutlineView handler. Plain Left/Right arrow keys pass
    /// through to the super implementation for built-in expand/collapse.
    public override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        switch event.keyCode {
        case 124: // Right Arrow
            if modifiers == [.command, .shift] {
                // Cmd+Shift+Right: Expand all
                taxonomyTableView?.expandAll()
                return
            } else if modifiers == .option {
                // Option+Right: Expand selected recursively
                taxonomyTableView?.expandSelectedRecursively()
                return
            }

        case 123: // Left Arrow
            if modifiers == [.command, .shift] {
                // Cmd+Shift+Left: Collapse all
                taxonomyTableView?.collapseAll()
                return
            }

        default:
            break
        }

        super.keyDown(with: event)
    }
}

// MARK: - PhylumDotView

/// A small circular indicator view filled with a phylum color.
@MainActor
final class PhylumDotView: NSView {

    /// The fill color for the dot.
    var color: NSColor = .gray {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let dotPath = NSBezierPath(ovalIn: bounds)
        color.setFill()
        dotPath.fill()
    }
}
