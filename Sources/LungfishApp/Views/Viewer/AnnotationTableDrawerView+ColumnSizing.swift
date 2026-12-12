// AnnotationTableDrawerView+ColumnSizing.swift - Size to fit for the columns of the annotation drawer's tables
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Moved out of AnnotationTableDrawerView+TableView.swift with no change to a line (lane VARS3), so that file falls
// back under its row in scripts/ratchets/file-size.baseline.

import AppKit
import SwiftUI
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishOperations
import os.log

extension AnnotationTableDrawerView {

    // MARK: - Column Sizing

    @objc func autoSizeVisibleTableColumns(_ sender: Any?) {
        let columns = tableView.tableColumns
        guard !columns.isEmpty else { return }

        let rowCount = rowCountForAutoSizing()
        let sampledRows = min(rowCount, Self.autoSizeRowSampleLimit)
        let bodyFont = NSFont.systemFont(ofSize: 11)
        let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

        for column in columns {
            autoSize(column: column, sampledRows: sampledRows, bodyFont: bodyFont, headerFont: headerFont)
        }
    }

    @objc func autoSizeSingleColumnFromMenu(_ sender: NSMenuItem) {
        guard let identifier = sender.representedObject as? String,
              let column = tableView.tableColumns.first(where: { $0.identifier.rawValue == identifier }) else { return }

        let rowCount = rowCountForAutoSizing()
        let sampledRows = min(rowCount, Self.autoSizeRowSampleLimit)
        autoSize(
            column: column,
            sampledRows: sampledRows,
            bodyFont: NSFont.systemFont(ofSize: 11),
            headerFont: NSFont.systemFont(ofSize: 11, weight: .semibold)
        )
    }

    func addColumnSizingMenuItems(_ menu: NSMenu, tableColumn: NSTableColumn?) {
        if let tableColumn {
            let displayName = tableColumn.title.isEmpty ? "Column" : tableColumn.title
            let sizeColumnItem = NSMenuItem(
                title: "Size \(displayName) to Fit",
                action: #selector(autoSizeSingleColumnFromMenu(_:)),
                keyEquivalent: ""
            )
            sizeColumnItem.target = self
            sizeColumnItem.representedObject = tableColumn.identifier.rawValue
            menu.addItem(sizeColumnItem)
        }

        let sizeAllItem = NSMenuItem(
            title: "Size All Columns to Fit",
            action: #selector(autoSizeVisibleTableColumns(_:)),
            keyEquivalent: ""
        )
        sizeAllItem.target = self
        menu.addItem(sizeAllItem)
    }

    func rowCountForAutoSizing() -> Int {
        if activeTab == .samples { return displayedSamples.count }
        if activeTab == .variants && activeVariantSubtab == .genotypes { return displayedGenotypes.count }
        return displayedAnnotations.count
    }

    func autoSize(
        column: NSTableColumn,
        sampledRows: Int,
        bodyFont: NSFont,
        headerFont: NSFont
    ) {
        if column.identifier == Self.bookmarkColumn {
            column.width = 28
            return
        }
        if column.identifier == Self.sampleVisibleColumn {
            column.width = 30
            return
        }

        let headerTitle = column.title.isEmpty ? " " : column.title
        var targetWidth = (headerTitle as NSString).size(withAttributes: [.font: headerFont]).width + 16

        if sampledRows > 0 {
            for row in 0..<sampledRows {
                let text = autoSizeCellValueString(for: column.identifier, row: row)
                guard !text.isEmpty else { continue }
                let width = (text as NSString).size(withAttributes: [.font: bodyFont]).width + 12
                if width > targetWidth { targetWidth = width }
            }
        }

        let clamped = min(max(targetWidth, column.minWidth), 700)
        column.width = ceil(clamped)
    }

    func autoSizeCellValueString(for identifier: NSUserInterfaceItemIdentifier, row: Int) -> String {
        if activeTab == .samples {
            guard row < displayedSamples.count else { return "" }
            let sample = displayedSamples[row]
            if identifier == Self.sampleDisplayNameColumn {
                let displayName = sample.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (displayName?.isEmpty == false) ? displayName! : sample.name
            }
            return sampleFilterValue(sample: sample, columnIdentifier: identifier.rawValue)
        }

        if activeTab == .variants && activeVariantSubtab == .genotypes {
            return genotypeCellValueString(for: identifier, row: row)
        }

        guard row < displayedAnnotations.count else { return "" }
        let annotation = displayedAnnotations[row]
        switch identifier {
        case Self.nameColumn, Self.variantIdColumn:
            return annotation.name
        case Self.trackNameColumn:
            return annotationTrackName(for: annotation)
        case Self.trackIdColumn:
            return annotation.trackId
        case Self.callerSettingsColumn:
            return searchIndex?.variantCallerSettings(for: annotation.trackId) ?? "Not recorded"
        case Self.typeColumn, Self.variantTypeColumn:
            return annotation.type
        case Self.chromosomeColumn, Self.variantChromColumn:
            return annotation.chromosome
        case Self.startColumn:
            let displayStart = GenomicCoordinateDisplay.displayStart(annotation.start)
            return numberFormatter.string(from: NSNumber(value: displayStart)) ?? "\(displayStart)"
        case Self.endColumn:
            let displayEnd = GenomicCoordinateDisplay.displayEnd(annotation.end)
            return numberFormatter.string(from: NSNumber(value: displayEnd)) ?? "\(displayEnd)"
        case Self.sizeColumn:
            return formatSize(annotation.end - annotation.start)
        case Self.strandColumn:
            return annotation.strand
        case Self.positionColumn:
            let displayPos = annotation.start + 1
            return numberFormatter.string(from: NSNumber(value: displayPos)) ?? "\(displayPos)"
        case Self.refColumn:
            return annotation.ref ?? ""
        case Self.altColumn:
            return annotation.alt ?? ""
        case Self.qualityColumn:
            if let q = annotation.quality {
                return q < 0 ? "." : String(format: "%.1f", q)
            }
            return "."
        case Self.filterColumn:
            return annotation.filter ?? "."
        case Self.samplesColumn:
            return "\(annotation.sampleCount ?? 0)"
        case Self.sourceColumn:
            return annotation.sourceFile ?? ""
        case Self.codingFeatureColumn:
            return variantCodingFeatureText(for: annotation)
        case Self.consequenceColumn:
            return variantConsequenceText(for: annotation)
        case Self.aaChangeColumn:
            return variantAAChangeText(for: annotation)
        default:
            if identifier.rawValue.hasPrefix("attr_") {
                let attributeKey = String(identifier.rawValue.dropFirst(5))
                return annotation.attributes?[attributeKey] ?? ""
            }
            if identifier.rawValue.hasPrefix("info_") {
                let infoKey = String(identifier.rawValue.dropFirst(5))
                return annotation.infoDict?[infoKey] ?? ""
            }
            return ""
        }
    }

}
