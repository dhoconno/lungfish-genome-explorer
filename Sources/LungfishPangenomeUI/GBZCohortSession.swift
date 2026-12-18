// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO
import Observation

@MainActor @Observable
final class GBZCohortSession {
    struct Request: Equatable {
        let key: GBZScan
        let feature: GBZGeneHit?
        let sources: GBZCohortLabels.Sources
        @MainActor init(_ model: GBZState) {
            key = model.transitKey
            feature = model.genes.selected.flatMap {
                $0.track == model.track && $0.range.overlaps(model.transitRange) ? $0 : nil
            }
            sources = GBZCohortLabels.Sources(model.genes)
        }
    }

    private(set) var ready: Request?
    private(set) var map: GBZCohortMap?
    private(set) var failure: String?
    private(set) var index: GBZCohortIndex?
    @ObservationIgnored private var annotations: (GBZGeneHit, GBZCohortLabels.Sources, GBZCohortLabels)?
    var comparing = true
    private(set) var unavailable: String?
    var selectedID: String?
    var selectedBlock: Int?
    var pinned = [String]()
    var sortByGroup = false
    private(set) var comparison: GBZComparison?
    var grouped = true
    var acrossGenes = false
    var expanded = Set<String>()

    func prepare(_ graph: GBZGraph) async {
        guard index == nil else { return }
        unavailable = GBZCohortIndex.restriction(graph)
        guard unavailable == nil else { return }
        do {
            index = try await GBZCohortIndex.load(graph)
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    func update(_ request: Request, tracks: [PanGBZ.Track]) async {
        guard let index, request != ready, request.key.range.count <= 100_000 else { return }
        failure = nil
        do {
            try await Task.sleep(for: .milliseconds(45))
            let worker = Task.detached(priority: .userInitiated) {
                let map = try GBZCohortMap.query(index, track: request.key.track, range: request.key.range,
                                       feature: request.feature?.range)
                let comparison = try GBZComparison.make(index: index, map: map)
                return (map, comparison)
            }
            let pair = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            var result = pair.0
            if let feature = request.feature {
                if annotations?.0 != feature || annotations?.1 != request.sources {
                    let match = try await GBZCohortLabels.load(sources: request.sources, tracks: tracks, feature: feature)
                    try Task.checkCancellation()
                    annotations = (feature, request.sources, match)
                }
                for i in result.members.indices {
                    result.members[i].consensus = annotations?.2.summaries[result.members[i].id]
                    result.members[i].labels = annotations?.2.byReference[result.members[i].id]
                }
            }
            if ready?.feature != request.feature { expanded.removeAll() }
            if ready?.key.track != request.key.track {
                selectedID = nil
                pinned.removeAll { $0 == request.key.track.reference }
            }
            selectedBlock = nil
            comparison = pair.1
            map = result
            ready = request
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}
