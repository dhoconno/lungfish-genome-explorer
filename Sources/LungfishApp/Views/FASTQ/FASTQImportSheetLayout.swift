// FASTQImportSheetLayout.swift - The Import FASTQ sheet's rows under its second separator, in one stack
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

/// The rows under the Import FASTQ sheet's second separator, in one vertical stack with leading alignment (lane L3
/// SHEET-STACK). The stack detaches a hidden row, so a hidden row takes no room, the rows that show sit one gap apart and
/// the sheet is as tall as they are. Import sits 20 points under the last row that shows.
///
/// To add a row, build it, with ``labelledRow(_:_:into:)`` when it has a label, and pass it to
/// ``addRow(_:gap:indent:fillsWidth:)`` in the order the rows show. After a change to what shows, or to the height of
/// what shows, call ``update()``. It sets the gap above each row that shows, sizes the sheet to fit and rebuilds the
/// window's key view loop.
@MainActor
final class FASTQImportSheetLayout: NSStackView {
    /// The width of the label column, which the rows above the separator use too.
    static let labelWidth: CGFloat = 130
    /// The space between a row's label and its first control, and between its controls.
    static let labelSpacing: CGFloat = 8
    /// How far in a row starts that belongs to the row above it, as the recipe popup does under its checkbox.
    static let indent: CGFloat = 20
    /// The space between the separator and the first row, and between the last row that shows and Import.
    static let topGap: CGFloat = 12
    static let importGap: CGFloat = 20

    /// A row of the stack. `view` is the arranged subview, which holds `content` when the row is indented.
    private struct Row {
        let view: NSView
        let content: NSView
        let gap: CGFloat
    }

    private var rows: [Row] = []

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        detachesHiddenViews = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// A row with `label` right-aligned in the label column and `controls` after it, built in `row`. A row without a
    /// label starts its controls in the control column, under the controls of the labelled rows.
    @discardableResult
    static func labelledRow(_ label: NSTextField?, _ controls: [NSView], into row: NSStackView = NSStackView()) -> NSStackView {
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = labelSpacing
        row.translatesAutoresizingMaskIntoConstraints = false
        if let label {
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.alignment = .right
            label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            label.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
            row.addArrangedSubview(label)
        } else {
            row.edgeInsets = NSEdgeInsets(top: 0, left: labelWidth + labelSpacing, bottom: 0, right: 0)
        }
        controls.forEach(row.addArrangedSubview)
        return row
    }

    /// Adds `content` as the next row, `gap` points under the row above it that shows. With an `indent` the row starts
    /// that far in from the stack's leading edge and hides while `content` is hidden. With `fillsWidth` the row reaches
    /// the stack's trailing edge, as a wrapping label or a field that takes the rest of the row must.
    func addRow(_ content: NSView, gap: CGFloat, indent: CGFloat = 0, fillsWidth: Bool = false) {
        content.translatesAutoresizingMaskIntoConstraints = false
        var row = content
        if indent > 0 {
            row = NSView()
            row.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(content)
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: row.topAnchor),
                content.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                content.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: indent),
                content.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            ])
        }
        addArrangedSubview(row)
        if fillsWidth { row.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true }
        rows.append(Row(view: row, content: content, gap: gap))
    }

    /// Puts the stack in `sheet` under `separator`, `margin` points in from each side, with `importButton` under it.
    /// `importButton` is already a subview of `sheet`.
    func place(in sheet: NSView, below separator: NSView, margin: CGFloat, above importButton: NSView) {
        // Under Import and Cancel in the subview order, which is the order VoiceOver reads, so it reads the rows first.
        sheet.addSubview(self, positioned: .below, relativeTo: importButton)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: separator.bottomAnchor, constant: Self.topGap),
            leadingAnchor.constraint(equalTo: sheet.leadingAnchor, constant: margin),
            trailingAnchor.constraint(equalTo: sheet.trailingAnchor, constant: -margin),
            importButton.topAnchor.constraint(equalTo: bottomAnchor, constant: Self.importGap),
        ])
    }

    /// Hides each indented row whose content is hidden, puts each row that shows its own gap under the row above it that
    /// shows, sizes the sheet to fit and rebuilds the key view loop. AppKit builds a window's loop once, so a control
    /// that shows later is left out of Tab order unless the loop is built again.
    func update() {
        for row in rows where row.view !== row.content { row.view.isHidden = row.content.isHidden }
        var above: NSView?
        for row in rows where !row.view.isHidden {
            if let above { setCustomSpacing(row.gap, after: above) }
            above = row.view
        }
        fitSheet()
        window?.recalculateKeyViewLoop()
    }

    /// Sizes the sheet, or the window it fills, to the sheet's fitting height at its own width. The window keeps its top
    /// edge, as a sheet grows down from its parent's title bar.
    private func fitSheet() {
        guard let sheet = superview else { return }
        let height = sheet.fittingSize.height
        guard let window, window.contentView === sheet else {
            sheet.setFrameSize(NSSize(width: sheet.frame.width, height: height))
            return
        }
        let content = window.contentRect(forFrameRect: window.frame)
        guard abs(content.height - height) > 0.5 else { return }
        let fitted = NSRect(x: content.minX, y: content.maxY - height, width: content.width, height: height)
        window.setFrame(window.frameRect(forContentRect: fitted), display: window.isVisible)
    }
}
