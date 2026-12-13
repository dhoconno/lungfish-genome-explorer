// FASTQDatasetViewController+AmpliconsTab.swift - The dashboard's Amplicons tab comes and goes with amplicons.tsv
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

extension FASTQDatasetViewController {
    /// The Amplicons tab's view, while the dataset's bundle holds `amplicons.tsv`.
    var ampliconsTabView: FASTQAmpliconsTabView? {
        middleContentContainer.subviews.lazy.compactMap { $0 as? FASTQAmpliconsTabView }.first
    }

    /// Adds the Amplicons tab when `bundle` holds `amplicons.tsv` and starts reading the table off the main actor, or
    /// takes the tab away, bringing Operations forward if the tab was in front. The test reads one directory entry, as
    /// the view memory reads the item's attributes, so a kept Amplicons tab finds its segment when the memory applies.
    func configureAmpliconsTab(bundle: URL?) {
        guard let bundle, FASTQAmpliconsTable.isPresent(in: bundle) else {
            removeAmpliconsTab()
            return
        }
        let tab = ampliconsTabView ?? installAmpliconsTabView()
        middleTabControl.segmentCount = FASTQAmpliconsTabView.segment + 1
        middleTabControl.setLabel(FASTQAmpliconsTabView.title, forSegment: FASTQAmpliconsTabView.segment)
        tab.isHidden = middleTabControl.selectedSegment != FASTQAmpliconsTabView.segment
        tab.load(bundle: bundle)
    }

    private func removeAmpliconsTab() {
        guard middleTabControl.segmentCount > FASTQAmpliconsTabView.segment else { return }
        if middleTabControl.selectedSegment == FASTQAmpliconsTabView.segment {
            middleTabControl.selectedSegment = 0
            middleTabChanged(middleTabControl)
        }
        middleTabControl.segmentCount = FASTQAmpliconsTabView.segment
        ampliconsTabView?.cancelLoad()
        ampliconsTabView?.removeFromSuperview()
    }

    private func installAmpliconsTabView() -> FASTQAmpliconsTabView {
        let tab = FASTQAmpliconsTabView()
        tab.translatesAutoresizingMaskIntoConstraints = false
        tab.isHidden = true
        middleContentContainer.addSubview(tab)
        NSLayoutConstraint.activate([
            tab.topAnchor.constraint(equalTo: middleContentContainer.topAnchor),
            tab.leadingAnchor.constraint(equalTo: middleContentContainer.leadingAnchor),
            tab.trailingAnchor.constraint(equalTo: middleContentContainer.trailingAnchor),
            tab.bottomAnchor.constraint(equalTo: middleContentContainer.bottomAnchor),
        ])
        return tab
    }
}
