// FASTQAmpliconsTabView.swift - The Amplicons tab of the FASTQ dataset dashboard
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

/// The Amplicons tab of a Downsample per Amplicon child (plan GUI, Result): the child's `amplicons.tsv` as a table in
/// the plan's columns, a caption that names the unit, and Copy as TSV. The file is read off the main actor
/// (`FASTQAmpliconsTable.load(from:)`), and the tab shows its rows when the read ends.
@MainActor
final class FASTQAmpliconsTabView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    /// The tab's place in the dashboard's middle tabs, after Operations (0) and Reads (1).
    static let segment = 2
    static let title = "Amplicons"
    static let unreadableCaption = "The amplicons table in this bundle could not be read."

    let captionLabel = NSTextField(labelWithString: "")
    let copyButton = NSButton(title: "Copy as TSV", target: nil, action: nil)
    let tableView = NSTableView()
    private let scrollView = NSScrollView()

    /// The table the tab shows, nil before the read ends or when it failed.
    private(set) var table: FASTQAmpliconsTable?
    /// The bundle whose table the tab shows or is reading.
    private(set) var bundleURL: URL?
    private var loadTask: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        configureViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureViews()
    }

    private func configureViews() {
        captionLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        captionLabel.textColor = .secondaryLabelColor
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        copyButton.bezelStyle = .rounded
        copyButton.controlSize = .small
        copyButton.target = self
        copyButton.action = #selector(copyAsTSV(_:))
        copyButton.isEnabled = false
        copyButton.translatesAutoresizingMaskIntoConstraints = false

        for (index, title) in FASTQAmpliconsTable.columnTitles.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("amplicons-\(index)"))
            column.title = title
            column.width = index == 0 ? 180 : 110
            column.minWidth = 60
            if index > 0, index < FASTQAmpliconsTable.columnTitles.count - 1 {
                column.headerCell.alignment = .right
            }
            tableView.addTableColumn(column)
        }
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.setAccessibilityLabel(Self.title)
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(captionLabel)
        addSubview(copyButton)
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            copyButton.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            copyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            captionLabel.centerYAnchor.constraint(equalTo: copyButton.centerYAnchor),
            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            captionLabel.trailingAnchor.constraint(lessThanOrEqualTo: copyButton.leadingAnchor, constant: -8),
            scrollView.topAnchor.constraint(equalTo: copyButton.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// Reads `bundle`'s table off the main actor and shows it. A later bundle supersedes an unfinished read.
    func load(bundle: URL) {
        loadTask?.cancel()
        bundleURL = bundle
        show(nil, caption: "")
        loadTask = Task { [weak self] in
            let loaded: FASTQAmpliconsTable?
            do {
                loaded = try await FASTQAmpliconsTable.load(from: bundle)
            } catch {
                loaded = nil
            }
            guard let self, !Task.isCancelled, self.bundleURL == bundle else { return }
            self.show(loaded, caption: loaded?.caption ?? Self.unreadableCaption)
        }
    }

    /// Stops an unfinished read, as the dashboard does for its other background reads.
    func cancelLoad() {
        loadTask?.cancel()
        loadTask = nil
    }

    private func show(_ loaded: FASTQAmpliconsTable?, caption: String) {
        table = loaded
        captionLabel.stringValue = caption
        copyButton.isEnabled = loaded != nil
        tableView.reloadData()
    }

    /// The text of one cell as the tab shows it.
    func cellText(row: Int, column: Int) -> String? {
        guard let rows = table?.rows, rows.indices.contains(row), rows[row].cells.indices.contains(column) else {
            return nil
        }
        return rows[row].cells[column]
    }

    /// Puts the table's TSV on `pasteboard`. Returns whether there was a table to copy.
    @discardableResult
    func copyTSV(to pasteboard: NSPasteboard) -> Bool {
        guard let table else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(table.tsv, forType: .string)
    }

    @objc func copyAsTSV(_ sender: Any?) {
        copyTSV(to: .general)
    }

    // MARK: - NSTableViewDataSource, NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        table?.rows.count ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn, let column = tableView.tableColumns.firstIndex(of: tableColumn),
              let text = cellText(row: row, column: column) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("amplicons-cell")
        let field = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTextField
            ?? NSTextField(labelWithString: "")
        field.identifier = identifier
        field.stringValue = text
        field.lineBreakMode = .byTruncatingTail
        let isCount = column > 0 && column < FASTQAmpliconsTable.columnTitles.count - 1
        field.alignment = isCount ? .right : .left
        field.font = isCount ? .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular) : .systemFont(ofSize: NSFont.systemFontSize)
        return field
    }
}
