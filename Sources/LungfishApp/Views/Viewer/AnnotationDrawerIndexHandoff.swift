// AnnotationDrawerIndexHandoff.swift - How a finished annotation index reaches the annotation drawer
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Phase 3.0 lane DRAWER (DRAWER-INDEX-HANDOFF). Two routes build the search index of a displayed bundle, the
// reload in ViewerViewController+BundleDisplay.swift and the window controller's bundleDidLoad handler in
// MainWindowController.swift. The drawer's own open and create paths hand an index that already ended to a
// drawer made later. Every one of them calls this file, so the routes cannot drift apart again, and a build
// that ends with no table to show says so in words where the drawer would otherwise read "0 annotations".
//
// Phase 3.0 lane DRAWER-ROUTE (WF-6). A drawer made while no index exists has none coming, since both routes that
// build an index assign it in the turn that makes the drawer, so it shows `noIndexYetWords` instead of reading
// "Building annotation index" for good. The building words belong to an index that is really being built.

import AppKit
import LungfishCore
import LungfishIO
import LungfishOperations

/// The words a drawer shows for an index build that ended with nothing to show, and the rule for when.
@MainActor
enum AnnotationDrawerIndexHandoff {
    /// Marks the words in the drawer's view tree, so the next handoff finds them, replaces them or removes them.
    static let noticeIdentifier = NSUserInterfaceItemIdentifier("annotationDrawerIndexNotice")

    /// The widest the words grow before they wrap onto another line.
    private static let noticeMaximumWidth: CGFloat = 520

    /// The words of a drawer that was made with no index. The next index to arrive removes or replaces them.
    static let noIndexYetWords = "No annotations to show for this view."

    /// The words for a bundle whose annotation table could not be built. They offer no Retry button, since
    /// reopening the bundle is what builds the index again. A database a newer version of Lungfish made is fixed by an
    /// update and not by an import, so when every track not in the table is such a database the words say only that, and
    /// when some are the words add the update remedy after the import remedy.
    static func noIndexWords(bundleName: String, missing: [AnnotationTrackInfo] = [], newer: Set<String> = []) -> String {
        let lead = "The annotation table could not be built for \(bundleName), because its annotation database "
        let update = AnnotationDatabase.LeftOutWords.updateRemedy
        if !missing.isEmpty, missing.allSatisfy({ newer.contains($0.id) }) {
            return lead + "was made by a newer version of Lungfish. " + update
        }
        let words = lead + "is missing or cannot be read. Reopen the bundle, and if this repeats, import its annotations again."
        return missing.contains { newer.contains($0.id) } ? words + " " + update : words
    }

    /// Whether the build ended with no table to show. A listed track's annotations are not in the table
    /// (`tracksNotInTable`), and the finished index opened no annotation database and no variant database. A bundle
    /// whose tracks list no annotations and name no database, or whose database opened and holds no rows, is a
    /// legitimate empty drawer.
    static func endedWithNoIndex(_ index: AnnotationSearchIndex, bundle: ReferenceBundle) -> Bool {
        guard !tracksNotInTable(index, bundle: bundle).isEmpty else { return false }
        return index.annotationDatabaseHandles.isEmpty && index.variantDatabaseHandles.isEmpty
    }

    /// DRAWER-PARTIAL-INDEX-SILENT, folding DRAWER-ZERO-ANNOTATIONS-NO-DATABASE. The listed annotation tracks whose
    /// annotations are not in the table: a track that names a database the finished index did not open, and a track
    /// that lists annotations and names no database. An index still building, or built for another bundle, has none.
    static func tracksNotInTable(_ index: AnnotationSearchIndex, bundle: ReferenceBundle) -> [AnnotationTrackInfo] {
        guard !index.isBuilding, index.bundleIdentifier == bundle.manifest.identifier else { return [] }
        let opened = Set(index.annotationDatabaseHandles.map(\.trackId))
        return bundle.manifest.annotations.filter { track in
            !opened.contains(track.id) && (track.databasePath != nil || (track.featureCount ?? 0) > 0)
        }
    }

    /// One line for a track whose annotations are not in the table.
    static func trackNotInTableLine(_ track: AnnotationTrackInfo) -> String {
        trackNotInTableLine(track, madeByNewerVersion: false)
    }

    /// One line for a track whose annotations are not in the table, with its cause when its database was made by a newer
    /// version of Lungfish.
    static func trackNotInTableLine(_ track: AnnotationTrackInfo, madeByNewerVersion newer: Bool) -> String {
        guard track.databasePath == nil else {
            return AnnotationDatabase.LeftOutTrack(
                id: track.id, name: track.name, madeByNewerVersion: newer ? true : nil
            ).line(notIn: "table")
        }
        let count = track.featureCount ?? 0
        return "\(track.name): this bundle has no annotation database for its \(count.formatted()) "
            + (count == 1 ? "annotation, so it is not in this table." : "annotations, so they are not in this table.")
    }

    /// The last line under the track lines of a drawer that shows the tracks that did open. Reopening the bundle can
    /// bring back a database that could not be read, but it cannot add one that was never built. No import fixes a database
    /// a newer version of Lungfish made, which an update fixes, so those tracks (`newer`, by id) get the update remedy,
    /// after the import remedy of the others.
    static func tracksNotInTableRemedy(for tracks: [AnnotationTrackInfo], newer: Set<String> = []) -> String {
        let others = tracks.filter { !newer.contains($0.id) }
        let importWords = others.contains { $0.databasePath != nil }
            ? "Reopen the bundle, and if this repeats, import those annotations again."
            : "Import those annotations again."
        guard others.count < tracks.count else { return importWords }
        let update = AnnotationDatabase.LeftOutWords.updateRemedy
        return others.isEmpty ? update : importWords + " " + update
    }

    /// The most tracks a foot line or the no-index words name. A bundle that lists more names the first three and counts
    /// the rest, so the words cannot grow until they squeeze the table (ANNOTATION-DRAWER-FOOT-NOTICE-UNBOUNDED).
    private static let maximumTrackLines = 3

    /// One line for each track that is not in the table, up to three, and one line that counts the rest.
    static func trackLines(for missing: [AnnotationTrackInfo], newer: Set<String> = []) -> [String] {
        var lines = missing.prefix(maximumTrackLines).map { trackNotInTableLine($0, madeByNewerVersion: newer.contains($0.id)) }
        let rest = missing.count - maximumTrackLines
        if rest > 0 {
            lines.append(rest == 1 ? "And 1 more track is not in this table either." : "And \(rest) more tracks are not in this table either.")
        }
        return lines
    }

    /// The words at the foot of a drawer that shows the tracks that did open, or nil when every listed track opened.
    static func missingTracksWords(for missing: [AnnotationTrackInfo], newer: Set<String> = []) -> String? {
        guard !missing.isEmpty else { return nil }
        return (trackLines(for: missing, newer: newer) + [tracksNotInTableRemedy(for: missing, newer: newer)]).joined(separator: "\n")
    }

    /// Marks the track lines of a drawer whose table shows the tracks that did open, at the foot of the drawer.
    static let missingTracksIdentifier = NSUserInterfaceItemIdentifier("annotationDrawerMissingTracksNotice")

    /// The foot line's label. Its height is the height its words need at the width it really has, capped at
    /// `noticeMaximumWidth`. A wrapping label's own height is its words' height at `preferredMaxLayoutWidth`, which stays
    /// at `noticeMaximumWidth` here. So in a pane that left the label 431 pt it held the height of its words at 520 pt and
    /// cut its last line, the remedy (walk row W2, build 14643, W2-FOOTLINE review SF-1). Its width stays the words' own at
    /// that wrap, and never the width it last had, so a pane that widens again gives the room back. Only a change in
    /// width asks for the height again, so layout cannot loop.
    private final class FootLineLabel: NSTextField {
        /// The width the height was last asked for at.
        private var heightWidth: CGFloat = 0

        override var intrinsicContentSize: NSSize {
            var size = super.intrinsicContentSize
            guard frame.width > 0, let cell = cell else { return size }
            let wrapWidth = min(frame.width, AnnotationDrawerIndexHandoff.noticeMaximumWidth)
            let room = NSRect(x: 0, y: 0, width: wrapWidth, height: CGFloat.greatestFiniteMagnitude)
            size.height = cell.cellSize(forBounds: room).height.rounded(.up)
            return size
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            followWidth()
            hideWhileCollapsed()
        }

        override func layout() {
            super.layout()
            followWidth()
            hideWhileCollapsed()
        }

        /// A drawer made as short as it goes is its handle, and the first line of the foot line would print on it
        /// (FOOTLINE-COLLAPSED-SLIVER). A drawer shorter than its chrome and one line leaves the foot line no room under
        /// the chips (FOOTLINE-OVERPRINTS-CHIPS). The foot line hides in both and shows again when the drawer grows. The
        /// no-index words of the same class stay as they were.
        private func hideWhileCollapsed() {
            guard identifier == AnnotationDrawerIndexHandoff.missingTracksIdentifier,
                  let drawer = superview as? AnnotationTableDrawerView, drawer.frame.height > 0, let font else { return }
            let tableTop = drawer.isFlipped
                ? drawer.scrollView.frame.minY : drawer.bounds.maxY - drawer.scrollView.frame.maxY
            let room = drawer.frame.height - tableTop - 4 - 4
            isHidden = drawer.frame.height <= AnnotationDrawerSizing.dividerHeight
                || room < (font.ascender - font.descender).rounded(.up)
        }

        private func followWidth() {
            guard abs(frame.width - heightWidth) >= 0.5 else { return }
            heightWidth = frame.width
            invalidateIntrinsicContentSize()
        }
    }

    /// Shows `words` at the foot of the drawer under the table, which gives up the room, or removes them when nil.
    static func setMissingTracksNotice(_ words: String?, in drawer: AnnotationTableDrawerView) {
        let existing = drawer.subviews.first { $0.identifier == missingTracksIdentifier } as? NSTextField
        guard let words else {
            existing?.removeFromSuperview()
            return
        }
        if let existing {
            existing.stringValue = words
            existing.toolTip = words
            return
        }
        let label = FootLineLabel(wrappingLabelWithString: words)
        label.identifier = missingTracksIdentifier
        // A drawer too short for every line shows the lines that fit under the chips, and the tooltip holds all of the
        // words (FOOTLINE-OVERPRINTS-CHIPS).
        label.toolTip = words
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = noticeMaximumWidth
        label.translatesAutoresizingMaskIntoConstraints = false
        drawer.addSubview(label)
        // Above the drawer's own pin of the table to its foot, which yields, and below every required constraint, so a
        // collapsed drawer keeps its own layout.
        let tableGivesRoom = drawer.scrollView.bottomAnchor.constraint(lessThanOrEqualTo: label.topAnchor, constant: -4)
        tableGivesRoom.priority = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.defaultHigh.rawValue + 1)
        // The label holds the height its words need one priority above `tableGivesRoom`. At its default of 750 it tied
        // with the table's pin and nothing set its height, so it shrank to 2 pt (walk row W2, build 14643).
        let holdsItsHeight = NSLayoutConstraint.Priority(tableGivesRoom.priority.rawValue + 1)
        label.setContentCompressionResistancePriority(holdsItsHeight, for: .vertical)
        // A drawer made short leaves the label less room than its words need. Its top stops at the table's top, which sits
        // under the search bar and the chips, so its lines never print over them or over the table header, and it shows the
        // lines that fit (FOOTLINE-OVERPRINTS-CHIPS). The floor was the drawer's top, which kept the label's frame and its
        // accessibility frame inside the drawer (the drawer clips what it draws, `masksToBounds`) but let it cover the
        // chrome. This floor outranks the height, so the label gives height up there, and it stays below the host's own
        // 999 height, so a collapsed drawer keeps its frame.
        let staysInDrawer = label.topAnchor.constraint(greaterThanOrEqualTo: drawer.scrollView.topAnchor)
        staysInDrawer.priority = NSLayoutConstraint.Priority(holdsItsHeight.rawValue + 1)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: drawer.scrollView.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(lessThanOrEqualTo: drawer.scrollView.trailingAnchor, constant: -12),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: noticeMaximumWidth),
            label.bottomAnchor.constraint(equalTo: drawer.bottomAnchor, constant: -4),
            tableGivesRoom,
            staysInDrawer,
        ])
    }

    /// Shows `words` centered over the drawer's table, or removes the words when `words` is nil.
    static func setNotice(_ words: String?, in drawer: AnnotationTableDrawerView) {
        let existing = drawer.subviews.first { $0.identifier == noticeIdentifier } as? NSTextField
        guard let words else {
            existing?.removeFromSuperview()
            return
        }
        if let existing {
            existing.stringValue = words
            return
        }
        let label = FootLineLabel(wrappingLabelWithString: words)
        label.identifier = noticeIdentifier
        label.alignment = .center
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = noticeMaximumWidth
        label.translatesAutoresizingMaskIntoConstraints = false
        drawer.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: drawer.scrollView.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: drawer.scrollView.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: drawer.scrollView.leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(lessThanOrEqualTo: drawer.scrollView.trailingAnchor, constant: -20),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: noticeMaximumWidth),
        ])
    }
}

extension ViewerViewController {
    /// The one call both routes that build an index make when the build ends. The viewer takes the index, the
    /// `annotationSearchIndex` observer hands it to a drawer that exists, and the drawer shows its words when the
    /// build left no table to show.
    func completeAnnotationIndexHandoff(_ index: AnnotationSearchIndex, for bundle: ReferenceBundle) {
        annotationSearchIndex = index
        refreshAnnotationIndexNotice(for: index, bundle: bundle)
    }

    /// The call every open, toggle and create of the drawer makes for an index that already ended, so a drawer
    /// made after the build shows the same words as a drawer that was waiting for it. An index still building is
    /// skipped, since the drawer reads its counts the moment it takes the index.
    func attachAnnotationIndexToDrawer(_ index: AnnotationSearchIndex) {
        guard let drawer = annotationDrawerView, !index.isBuilding else { return }
        drawer.setSearchIndex(index)
        refreshAnnotationIndexNotice(for: index, bundle: viewerView.currentReferenceBundle ?? currentReferenceBundle)
    }

    /// The call `configureAnnotationDrawer` makes once the new drawer is in the view tree. The drawer takes the index
    /// that exists, and an index still building leaves it in its loading state until the observer hands it over.
    /// With no index at all the drawer says so, since a build that was going to end has ended in this turn already.
    func populateCreatedAnnotationDrawer() {
        guard let drawer = annotationDrawerView else { return }
        if let index = annotationSearchIndex {
            attachAnnotationIndexToDrawer(index)
        } else {
            drawer.showNoIndexState()
        }
    }

    /// A drawer with no table shows the no-index words over it with one line for each track under them. A drawer that
    /// shows the tracks that did open names each one that did not at its foot.
    private func refreshAnnotationIndexNotice(for index: AnnotationSearchIndex, bundle: ReferenceBundle?) {
        guard let drawer = annotationDrawerView else { return }
        let missing = bundle.map { AnnotationDrawerIndexHandoff.tracksNotInTable(index, bundle: $0) } ?? []
        let newer = Set(index.leftOutAnnotationTracks.filter { $0.madeByNewerVersion == true }.map(\.id))
        guard let bundle, AnnotationDrawerIndexHandoff.endedWithNoIndex(index, bundle: bundle) else {
            AnnotationDrawerIndexHandoff.setNotice(nil, in: drawer)
            AnnotationDrawerIndexHandoff.setMissingTracksNotice(
                AnnotationDrawerIndexHandoff.missingTracksWords(for: missing, newer: newer), in: drawer
            )
            return
        }
        AnnotationDrawerIndexHandoff.setMissingTracksNotice(nil, in: drawer)
        AnnotationDrawerIndexHandoff.setNotice(
            ([AnnotationDrawerIndexHandoff.noIndexWords(bundleName: bundle.manifest.name, missing: missing, newer: newer)]
                + AnnotationDrawerIndexHandoff.trackLines(for: missing, newer: newer)).joined(separator: "\n"),
            in: drawer
        )
    }
}

extension ViewerViewController {
    /// The step the drawer takes for `delta` from View > Make Drawer Taller or Shorter. A shorter step stops at the height
    /// that shows the foot line whole, and a drawer already at that height or under it takes none
    /// (DRAWER-SHORTEST-FOOTLINE-CUT).
    func annotationDrawerStep(_ delta: CGFloat, in drawer: AnnotationTableDrawerView) -> CGFloat {
        guard delta < 0, let floor = drawer.shortestStepHeight, let height = annotationDrawerHeightConstraint?.constant else {
            return delta
        }
        return min(0, max(delta, floor - height))
    }

    /// Whether View > Make Drawer Shorter has a step left. The embedded drawer of a reference viewport answers for the host.
    /// An open drawer stops at its shortest step height, which is its handle when it shows no foot line. A closed drawer
    /// opens on the press, so the item stays on for it.
    var annotationDrawerCanStepShorter: Bool {
        if let viewport = drawerOwningReferenceViewport { return viewport.activeSequenceViewerController.annotationDrawerCanStepShorter }
        guard isAnnotationDrawerOpen, let drawer = annotationDrawerView,
              let height = annotationDrawerHeightConstraint?.constant else { return true }
        return height > (drawer.shortestStepHeight ?? AnnotationDrawerSizing.dividerHeight) + 0.5
    }

    /// Whether View > Make Drawer Taller (`taller`) or Make Drawer Shorter has a step to take.
    func offersDrawerHeightStep(taller: Bool) -> Bool {
        offersResizableAnnotationDrawer && (taller || annotationDrawerCanStepShorter)
    }
}

extension AnnotationTableDrawerView {
    /// The shortest height View > Make Drawer Shorter takes the drawer to while it shows a foot line: the chrome above the
    /// table, the gap over the foot line, the foot line at the height its words need at the width it has, and the gap under
    /// it. The chrome keeps its height in a short drawer, so the table's top is read from the layout. Nil when the drawer
    /// shows no foot line (DRAWER-SHORTEST-FOOTLINE-CUT).
    var shortestStepHeight: CGFloat? {
        guard let label = subviews.first(where: { $0.identifier == AnnotationDrawerIndexHandoff.missingTracksIdentifier }) else {
            return nil
        }
        let tableTop = isFlipped ? scrollView.frame.minY : bounds.maxY - scrollView.frame.maxY
        return tableTop + 4 + label.intrinsicContentSize.height + 4
    }

    /// The state of a drawer that no index has reached and none is building. It ends the loading state, empties the
    /// table through the entry for a drawer with no index, and shows `noIndexYetWords` where the table would be. The
    /// next index to arrive replaces all of it through `setSearchIndex` and the notice step of the handoff.
    func showNoIndexState() {
        setAnnotations([])
        AnnotationDrawerIndexHandoff.setNotice(AnnotationDrawerIndexHandoff.noIndexYetWords, in: self)
    }
}
