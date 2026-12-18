// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import Observation

/// One source of truth for the existing LGE viewer and Selected Item tab.
/// Only the viewer starts archive reads. Closing the inspector never restarts a query.
@MainActor @Observable
final class GBZState {
    let archive: PanGBZ
    let genes: GBZGenes
    struct Location: Hashable {
        let track: PanGBZ.Track
        let base: Int
        let span: Int
    }

    // Retain only the most recent exact scan for a return from Fit.
    var referenceRead: (key: GBZScan, data: PanGBZ.ReferenceStrip)?
    var binWidth = 0
    let cohort = GBZCohortSession()
    var transitResult: GBZTransitResult?
    var transitFit = false
    var transitProfile: (track: PanGBZ.Track, value: GBZProfile)?
    var localStops = false

    var trackBounds: ClosedRange<Int> { track.first...track.last }

    func showBins(_ width: Int) {
        guard [0, 25_000, 100_000].contains(width) else { return }
        if let here, width != binWidth { remember(here) }
        inputError = nil
        binWidth = width
        guard width > 0 else { return }
        localStops = false
        let base = (position - 1) / width
        let start = max(track.first, (base - min(base, 3)) * width + 1)
        overviewRange = start...min(track.last, start + width * 8 - 1)
    }

    /// A wide frame never materializes every local walk. The detail stays
    /// at the chosen reference position, with at least 100 bp of context
    /// for the close-up so zooming to a letter retains neighboring stops.
    func frame(_ range: ClosedRange<Int>, focus: Int? = nil) {
        guard trackBounds.contains(range.lowerBound), trackBounds.contains(range.upperBound) else { return }
        inputError = nil
        let old = here
        let next = range == trackBounds ? nil : range
        defer {
            // If the graph or focus changed, its own history already holds
            // the prior viewport. Record an overview-only gesture once.
            if let old, old == here, overviewRange != next { remember(old) }
            overviewRange = next
            transitFit = next == nil
            localStops = false
        }
        guard range.count <= 5000 else { return }
        let target = focus.flatMap { range.contains($0) ? $0 : nil } ?? (range.lowerBound + (range.count - 1) / 2)
        if let page, page.ruler.range.lowerBound <= range.lowerBound,
           page.ruler.range.upperBound >= range.upperBound, range.count < 100 {
            if target != position { self.focus(target) }
        } else {
            let center = range.lowerBound + (range.count - 1) / 2
            let width = max(100, range.count)
            do {
                let window = try GBZRegion(first: track.first, last: track.last, position: center, span: width, custom: true)
                guard window.range.contains(target) else { return }
                if let page, page.extent.range == window.range || page.requested == window.focused(at: target) {
                    if target != position { self.focus(target) }
                    return
                }
                restoring = nil
                suggesting = false
                requestPage(track, region: window.focused(at: target), base: target)
            } catch { inputError = error.localizedDescription }
        }
    }

    func fit() {
        if let here, !transitFit || overviewRange != nil { remember(here) }
        transitFit = true
        localStops = false
        overviewRange = nil
        inputError = nil
    }

    func preset(_ width: Int) {
        let delta = min(trackBounds.count, width) - 1
        let start = max(track.first, min(track.last - delta, position - delta / 2))
        frame(start...(start + delta), focus: position)
    }

    var showsCatalogue = false
    var overviewRange: ClosedRange<Int>?
    var displaySelection: (() -> Void)?
    private(set) var recent = [Location]()
    private(set) var track: PanGBZ.Track
    private(set) var region: GBZRegion?
    private(set) var generation = UUID()
    private(set) var page: GBZPage?
    private(set) var selection: PanSelection?
    private(set) var snapshot: PangenomeGraphSnapshot?
    private(set) var position: Int
    private(set) var loadError: String?
    private(set) var reducedFrom: Int?
    var reducedWindow: Bool { reducedFrom != nil }
    private var suggesting = false
    // Keep only one prior graph for immediate cancellation. The back and
    // forward lists retain compact replay positions, never decoded graphs.
    private struct Place: Equatable {
        let track: PanGBZ.Track
        let region: GBZRegion
        let base: Int
        let selection: PanSelection
        let reduced: Int?
        let overview: ClosedRange<Int>?
        let bins: Int
        let fit: Bool
        var location: Location { Location(track: track, base: base, span: region.span) }
    }

    private var back = [Place]()
    private var forward = [Place]()
    private var previousPage: (place: Place, page: GBZPage, snapshot: PangenomeGraphSnapshot?)?
    // Keep the previous view dimmed and noninteractive during IO. Never
    // pair the old selection or graph with a new set of coordinates.
    var mountedPage: GBZPage? { page ?? previousPage?.page }
    var mountedSnapshot: PangenomeGraphSnapshot? { page == nil ? previousPage?.snapshot : snapshot }
    @ObservationIgnored private var superseding = false
    @ObservationIgnored private var recentPage: (track: PanGBZ.Track, page: GBZPage)?
    var mountedTrack: PanGBZ.Track { previousPage?.place.track ?? track }
    var mountedPosition: Int { previousPage?.place.base ?? position }
    var updatingFrom: String? {
        guard let place = previousPage?.place else { return nil }
        let range = place.region.range
        return place.track.reference + " " + place.track.contig + " · " + range.lowerBound.formatted() + "–" + range.upperBound.formatted()
    }
    private var restoring: (place: Place, backward: Bool)?
    private var here: Place? {
        guard let page, let selection else { return nil }
        return Place(track: track, region: page.extent, base: position, selection: selection, reduced: reducedFrom,
                     overview: overviewRange, bins: binWidth, fit: transitFit)
    }
    var canGoBack: Bool { previousPage != nil || (loaded && !back.isEmpty) }
    var canGoForward: Bool { loaded && !forward.isEmpty }

    var text: String
    var inputError: String?
    var graph: GFAGraph? { page?.graph }
    var loaded: Bool { page != nil }
    var span: Int { region?.span ?? 1000 }
    var onReference: Bool {
        guard let page, let selection, selection.pathIndex == page.ruler.pathIndex else { return false }
        return page.ruler.visits.contains { $0.step == selection.stepIndex && $0.bases.contains(position) }
    }

    init(_ archive: PanGBZ, project: URL? = nil, bundle: GBZAnnotationBundle? = nil) {
        genes = GBZGenes(project: project, bundle: bundle)
        self.archive = archive
        track = archive.suggestedTrack
        position = archive.suggestedPosition
        text = String(archive.suggestedPosition)
        recommended()
    }

    func recommended() {
        open(archive.suggestedTrack, at: archive.suggestedPosition, span: 1000, suggestSplit: true)
    }

    func navigate(reference: String, contig: String, position: Int, span: Int = 1000) {
        let matches = archive.tracks.filter {
            $0.reference == reference && $0.contig == contig && $0.first <= position && position <= $0.last
        }
        guard matches.count == 1, let track = matches.first else {
            inputError = matches.isEmpty
                ? "No sequence in this reference covers that position. Check the contig and base range."
                : "Several sequences cover this position. Choose a sequence first, then enter the base alone."
            return
        }
        open(track, at: position, span: span)
    }

    func submit() {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Allele names and feature identifiers can contain several colons
        // and end in digits. Prefer a known contig, even if its name itself
        // contains a colon. Preserve invalid-coordinate errors on that track.
        let prefix = input.lastIndex(of: ":").map { String(input[..<$0]) }
        let namedTrack = prefix.map { name in
            archive.tracks.contains { $0.reference == track.reference && $0.contig == name }
        } ?? false
        let feature = prefix == nil || input.contains("=") || (!namedTrack &&
            (input.contains("*") || prefix?.contains(":") == true || (try? GBZRegion.parse(input, allowOverview: true)) == nil))
        if feature, input.contains(where: { $0.isLetter }), genes.project != nil {
            inputError = nil
            genes.term = input
            if genes.source == nil { genes.choosingSource = true }
            else {
                genes.drawerQuery = UUID()
                genes.searching = true
            }
            return
        }
        do {
            let query = try GBZRegion.parse(text, allowOverview: true)
            localStops = false
            if let range = query.interval {
                let contig = query.contig ?? track.contig
                guard let match = archive.tracks.first(where: {
                    $0.reference == track.reference && $0.contig == contig &&
                    $0.first <= range.lowerBound && $0.last >= range.upperBound
                }) else { throw PanError("Choose a range within one contig of the selected reference.") }
                if range.count > 5000 {
                    open(match, at: query.position, span: reducedFrom ?? span)
                    overviewRange = range
                } else {
                    open(match, at: query.position, span: range.count)
                    overviewRange = range
                }
            } else if let contig = query.contig {
                navigate(reference: track.reference, contig: contig, position: query.position, span: reducedFrom ?? span)
            } else {
                open(track, at: query.position, span: reducedFrom ?? span)
            }
        } catch { inputError = error.localizedDescription }
    }

    func open(_ track: PanGBZ.Track, at position: Int, span: Int, suggestSplit: Bool = false) {
        do {
            let request = try GBZRegion(first: track.first, last: track.last, position: position, span: span, custom: true)
            text = String(position)
            inputError = nil
            suggesting = suggestSplit
            if let page, self.track == track, region == request || page.requested == request {
                focus(suggestSplit ? page.ruler.suggestedBase(near: position) : position)
                return
            }
            restoring = nil
            requestPage(track, region: request, base: position)
        } catch { inputError = error.localizedDescription }
    }

    private func requestPage(_ track: PanGBZ.Track, region: GBZRegion, base: Int) {
        if let hit = genes.selected, hit.track != track || !hit.range.contains(base) { genes.clearGene() }
        superseding = page == nil && previousPage != nil && loadError == nil
        if let page, let here {
            previousPage = (here, page, snapshot)
        }
        if self.track != track { overviewRange = nil; transitFit = false }
        self.track = track
        self.region = region
        position = base
        text = String(base)
        inputError = nil
        retry()
    }

    func goBack() {
        genes.clearGene()
        if previousPage != nil {
            // Failed or interrupted requests never consume a history entry.
            cancel()
        } else if let target = back.last {
            revisit(target, backward: true)
        }
    }

    func goForward() {
        genes.clearGene()
        if let target = forward.last { revisit(target, backward: false) }
    }

    private func revisit(_ target: Place, backward: Bool) {
        guard let here, let page else { return }
        suggesting = false
        restoring = (target, backward)
        if target.track != track || target.region != page.extent {
            requestPage(target.track, region: target.region, base: target.base)
            return
        }
        remember(here)
        selection = target.selection
        reducedFrom = target.reduced
        position = target.base
        text = String(position)
        inputError = nil
        loadError = nil
    }

    /// Advance history only after the destination is available. A gap or
    /// cancellation preserves the last selection and both history stacks.
    private func remember(_ place: Place) {
        if let restoring {
            overviewRange = restoring.place.overview
            binWidth = restoring.place.bins
            transitFit = restoring.place.fit
            if restoring.backward {
                _ = back.popLast()
                forward.append(place)
            } else {
                _ = forward.popLast()
                back.append(place)
            }
            self.restoring = nil
        } else {
            forward.removeAll()
            back.append(place)
            if back.count > 100 { back.removeFirst() }
        }
    }

    func retry() {
        generation = UUID()
        loadError = nil
        reducedFrom = nil
        selection = nil
        page = nil
        snapshot = nil
    }

    func cancel() {
        guard !loaded else { return }
        generation = UUID()
        restoring = nil
        guard let (prior, saved, details) = previousPage else {
            loadError = "Stopped reading this region. Choose another position or try again."
            return
        }
        previousPage = nil
        overviewRange = prior.overview
        binWidth = prior.bins
        transitFit = prior.fit
        track = prior.track
        position = prior.base
        text = String(position)
        region = saved.extent
        reducedFrom = prior.reduced
        suggesting = false
        loadError = nil
        inputError = nil
        page = saved
        selection = prior.selection
        snapshot = details?.key == prior.selection ? details : nil
    }

    func load(_ id: UUID, prepareViewer: Bool = false) async {
        guard let region, generation == id, !loaded, loadError == nil else { return }
        do {
            // A single gesture commits once. Repeated menu/keyboard commands
            // can supersede an outstanding read, so coalesce only those bursts.
            if superseding {
                try await Task.sleep(for: .milliseconds(55))
                guard generation == id, !Task.isCancelled else { return }
            }
            let result: GBZPage
            if let cached = recentPage, cached.track == track,
               cached.page.extent == region || cached.page.requested == region {
                result = cached.page
            } else {
                result = try await GBZPage.fetch(archive, track: track, region: region)
            }
            guard generation == id, !Task.isCancelled else { return }
            let target: Int
            let key: PanSelection
            if let prior = restoring?.place {
                guard result.extent == prior.region, result.ruler.range.contains(prior.base),
                      result.graph.accepts(prior.selection) else {
                    throw PanError("The previous visit is unavailable. Choose another position or go back.")
                }
                target = prior.base
                key = prior.selection
                reducedFrom = prior.reduced
            } else {
                target = suggesting ? result.ruler.suggestedBase(near: region.position) : region.position
                guard let anchor = result.ruler.selection(at: target, in: result.graph) else {
                    throw PanError("No reference step covers this base. Choose another position.")
                }
                var focus = anchor
                if let prior = previousPage, prior.place.track == track, prior.place.base == target,
                   prior.place.selection.pathIndex == prior.page.ruler.pathIndex,
                   prior.place.selection.segmentID == anchor.segmentID, !prior.place.selection.reverse {
                    focus.branch = prior.place.selection.branch
                    if !result.graph.accepts(focus) { focus = anchor }
                }
                key = focus
                reducedFrom = result.extent.span != region.span ? region.span : nil
            }
            // Publish a complete detail frame in one transaction. Avoid rendering
            // a second loading view between the ruler and the matching routes.
            let ready = prepareViewer ? try await PangenomeGraphSnapshot.query(result.graph, key) : nil
            guard generation == id, !Task.isCancelled else { return }
            if let previous = previousPage?.place {
                remember(previous)
                recent.removeAll { $0 == previous.location }
                recent.insert(previous.location, at: 0)
                if recent.count > 20 { recent.removeLast() }
            }
            self.region = result.extent
            position = target
            if text == String(region.position) { text = String(target) }
            // A single bounded previous result, including a dense fallback. Cache
            // a reduced result against its exact, original request.
            recentPage = nil
            if let previousPage, previousPage.page.graph.paths.count <= 6000,
               previousPage.page.graph.paths.reduce(0, { $0 + $1.steps.count }) <= 262_144,
               previousPage.page.graph.segments.reduce(0, { $0 + ($1.sequence?.utf8.count ?? 0) }) <= 2_000_000 {
                recentPage = (previousPage.place.track, previousPage.page)
            }
            previousPage = nil
            page = result
            selection = key
            snapshot = ready
        } catch {
            guard generation == id, !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }

    func inspect(_ key: PanSelection?, generation id: UUID) async {
        guard generation == id, let graph, let key, key == selection, snapshot?.key != key else { return }
        do {
            let prior = snapshot?.focus == graph.focus(key) ? snapshot?.subway?.routes : nil
            let next = try await PangenomeGraphSnapshot.query(graph, key, preserving: prior ?? [])
            guard !Task.isCancelled, generation == id, selection == key else { return }
            snapshot = next
        } catch {
            guard !Task.isCancelled, generation == id, selection == key else { return }
            loadError = error.localizedDescription
        }
    }

    func select(_ value: PanSelection) {
        genes.clearGene()
        guard let page, page.graph.accepts(value) else { return }
        // Never project a walk on another assembly onto the reference axis.
        var base = position
        if value.pathIndex == page.ruler.pathIndex, let step = value.stepIndex,
           let hit = page.ruler.visits.first(where: { $0.step == step }),
           !hit.bases.contains(position) {
            base = hit.bases.lowerBound
        }
        choose(value, at: base)
    }

    func focus(_ base: Int) {
        guard let page, let target = page.ruler.selection(at: base, in: page.graph) else { return }
        if let hit = genes.selected, !hit.range.contains(base) { genes.clearGene() }
        choose(target, at: base)
    }

    private func choose(_ value: PanSelection, at base: Int) {
        if let here, value != here.selection || here.base != base { remember(here) }
        position = base
        text = String(base)
        inputError = nil
        selection = value
        displaySelection?()
    }

    func pan(towardEnd: Bool) {
        guard let region else { return }
        open(track, at: region.nextPosition(towardEnd: towardEnd, first: track.first, last: track.last), span: span)
    }
}
