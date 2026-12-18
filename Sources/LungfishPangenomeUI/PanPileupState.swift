// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO
import Observation

@MainActor @Observable
final class PanPileupState {
    struct Place: Equatable {
        let track: PanGBZ.Track
        let range: ClosedRange<Int>
        var center: Int { range.lowerBound + range.count / 2 }
        var scale: GBZScale {
            GBZScale(track.first...track.last, width: range.count, anchor: center)
        }
        init(_ track: PanGBZ.Track, range: ClosedRange<Int>) {
            self.track = track
            self.range = range
        }
        init(_ track: PanGBZ.Track, anchor: Int, width: Int) {
            self.init(track, range: GBZScale(track.first...track.last, width: min(width, 100_000), anchor: anchor).range)
        }
    }

    private(set) var place: Place?
    private(set) var previous = [Place]()
    private(set) var future = [Place]()
    private var graphPlace: Place?
    var filter = PanPileupFilter()
    var selected: Int? {
        didSet {
            if oldValue != selected { locations = []; targetCopy = nil }
        }
    }
    var layout: PanPileupLayout?
    private var folder: URL?
    private var rendered: Place?
    private var renderedFilter: PanPileupFilter?

    func shows(_ result: URL) -> Bool {
        folder == result && rendered == place && renderedFilter == filter && layout != nil
    }
    var text = ""
    var busy: String?
    var error: String?
    var notice: String?
    private var index: PanPileupIndex?
    var request = UUID()
    private var seeking = false
    private var targetCopy: Int?
    var locations = [PanPileupLocation]()

    var selectedRow: PanPileupWindow.Row? {
        guard let selected else { return nil }
        return layout?.rows.first { $0.id == selected }
    }

    /// Keep the guide coordinates across samples without reusing a read ID or copy index.
    func forNextResult() -> PanPileupState {
        let next = PanPileupState()
        next.graphPlace = graphPlace
        if let place { next.navigate(place) }
        next.filter.minimum = filter.minimum
        next.filter.match = filter.match
        return next
    }

    func enter(_ graph: GBZState) {
        let size = graph.overviewRange?.count ?? graph.span
        let goal: Place
        if let range = graph.overviewRange, size <= 100_000 {
            goal = Place(graph.track, range: range)
        } else {
            goal = Place(graph.track, anchor: graph.position, width: graph.span)
        }
        if goal != graphPlace {
            graphPlace = goal
            navigate(goal)
        }
    }

    func showInGraph(_ graph: GBZState) {
        guard let place, place != graphPlace else { return }
        graph.open(place.track, at: place.center, span: min(place.range.count, 5000))
        graph.frame(place.range)
        graphPlace = place
    }

    func navigate(_ next: Place, remember: Bool = true) {
        if remember, let place, place != next {
            previous = Array(previous.suffix(39)) + [place]
            future.removeAll()
        }
        place = next
        text = "\(next.range.lowerBound)–\(next.range.upperBound)"
        error = nil
        notice = nil
        locations = []
        targetCopy = nil
        seeking = false
        request = UUID()
    }

    func back() {
        guard let last = previous.popLast(), let place else { return }
        future.append(place)
        navigate(last, remember: false)
    }

    func forward() {
        guard let next = future.popLast(), let place else { return }
        previous.append(place)
        navigate(next, remember: false)
    }

    func move(_ scale: GBZScale) {
        guard let place else { return }
        if scale.range.count > 100_000 {
            navigate(Place(place.track, anchor: scale.base(at: 0.5), width: 100_000))
        } else {
            navigate(Place(place.track, range: scale.range))
        }
    }

    func submit() {
        guard let place else { return }
        do {
            let input = try GBZRegion.parse(text, allowOverview: true)
            let range = input.interval ?? input.position...input.position
            guard input.contig == nil || input.contig == place.track.contig,
                  range.lowerBound >= place.track.first, range.upperBound <= place.track.last,
                  range.upperBound - range.lowerBound < 100_000 else {
                throw PanError("Choose up to 100,000 bases within this sequence.")
            }
            if let interval = input.interval { navigate(Place(place.track, range: interval)) }
            else { navigate(Place(place.track, anchor: input.position, width: place.range.count)) }
        } catch { notice = error.localizedDescription }
    }

    func focus(_ feature: GBZGeneHit) {
        guard feature.track.reference == place?.track.reference else { return }
        selected = nil
        let center = feature.range.lowerBound + (feature.range.count - 1) / 2
        let span = min(100_000, feature.range.count)
        navigate(Place(feature.track, anchor: center, width: max(100, span + span / 4)))
    }

    func findReads() {
        seeking = true
        targetCopy = nil
        filter = PanPileupFilter()
        request = UUID()
    }

    func locate(_ copy: Int) {
        targetCopy = copy
        seeking = false
        request = UUID()
    }

    func reveal(_ location: PanPileupLocation) {
        navigate(Place(location.track, anchor: location.range.lowerBound + location.range.count / 2,
                       width: max(place?.range.count ?? 0, min(100_000, location.range.count + 40))))
    }

    func update(archive: PanGBZ, entry: PanReadMappingCatalog.Entry<PanReadMappingRecord>) async {
        guard let place else { return }
        if folder != entry.folder {
            if folder != nil {
                index = nil
                layout = nil
                selected = nil
                filter.copy = nil
            }
            folder = entry.folder
        }
        let token = request
        let criteria = filter
        busy = index == nil ? "Indexing graph alignments…" : "Loading reads…"
        error = nil
        notice = nil
        locations = []
        defer { if request == token && !Task.isCancelled { busy = nil } }
        do {
            let source: PanPileupIndex
            if let index { source = index }
            else {
                source = try await PanPileupIndex.load(folder: entry.folder, record: entry.record, archive: archive)
                try Task.checkCancellation()
                guard folder == entry.folder, token == request else { return }
                index = source
            }
            if let targetCopy, let selected {
                let hits = try await source.locations(of: selected, on: targetCopy, archive: archive)
                try Task.checkCancellation()
                guard folder == entry.folder, token == request, self.selected == selected else { return }
                self.targetCopy = nil
                if hits.count == 1, let hit = hits.first { reveal(hit); return }
                locations = hits
                if hits.isEmpty { notice = "No indexed guide contains this complete alignment on that copy." }
            }
            if seeking {
                var base: Int?
                do {
                    base = try await source.firstCoveredBase(archive: archive, track: place.track)
                } catch {
                    try Task.checkCancellation()
                    guard folder == entry.folder, token == request else { return }
                    notice = error.localizedDescription
                }
                try Task.checkCancellation()
                guard folder == entry.folder, token == request else { return }
                seeking = false
                if let base { navigate(Place(place.track, anchor: base, width: 1000)); return }
                if notice == nil {
                    notice = place.track.last - place.track.first >= 2_000_000
                        ? "No reads found near the start of this guide. Find reads searches up to the first 2 million bases. Enter a range to look farther along."
                        : "No reads found in the search area. Enter a range or try another guide."
                }
            }
            let window: PanPileupWindow
            if rendered == place, let layout { window = layout.window }
            else { window = try await source.project(archive: archive, track: place.track, range: place.range) }
            let next = try await PanPileupLayout.make(window, index: source, filter: criteria)
            try Task.checkCancellation()
            guard folder == entry.folder, token == request, criteria == filter else { return }
            layout = next
            rendered = place
            renderedFilter = criteria
            if selectedRow == nil { selected = nil }
        } catch {
            guard !Task.isCancelled, folder == entry.folder, token == request else { return }
            if targetCopy != nil && shows(entry.folder) { notice = error.localizedDescription }
            else { self.error = error.localizedDescription; layout = nil }
            targetCopy = nil
            seeking = false
        }
    }
}
