import AppKit
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishWorkflow

/// Only the painted mark is widened. Selection, export and statistics keep
/// the exact original half-open interval in the annotation database.
struct CoverageLane {
    static let height: CGFloat = 23
    let track: AnnotationTrackInfo
    let label: String
    let color: NSColor

    static func mark(start: CGFloat, end: CGFloat, y: CGFloat, left: CGFloat, right: CGFloat) -> CGRect? {
        guard right - left >= 1, end > left, start < right, end > start else { return nil }
        let x = min(max(left, start), right - 1)
        return CGRect(x: x, y: y + 13, width: max(1, min(end, right) - x), height: 7)
    }

    static func isRegistered(_ track: AnnotationTrackInfo) -> Bool {
        guard track.id.hasPrefix("coverage-"), let separator = track.id.lastIndex(of: "-"),
              separator > track.id.startIndex, track.source != nil else { return false }
        let generation = String(track.id[..<separator])
        return UUID(uuidString: String(generation.dropFirst(9))) != nil &&
            track.path == "annotations/\(generation)/\(track.id).bed"
    }
}

extension SequenceViewerView {
    func configureAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Sequence viewer")
        setAccessibilityIdentifier("sequence-viewer")
    }

    var registeredCoverageTracks: [AnnotationTrackInfo] {
        guard showReads, !alignmentDataProviders.isEmpty, let bundle = currentReferenceBundle else { return [] }
        return bundle.manifest.annotations.filter(CoverageLane.isRegistered)
    }

    /// Keep the ordinary annotation packing and hit-test pool identical.
    var annotationsOutsideCoverageLanes: [SequenceAnnotation] {
        let ids = Set(registeredCoverageTracks.map(\.id))
        guard !ids.isEmpty else { return cachedBundleAnnotations }
        return cachedBundleAnnotations.filter { !ids.contains(annotationTrackID(for: $0)) }
    }

    var coverageLanes: [CoverageLane] {
        guard showAnnotations else { return [] }
        let tracks = registeredCoverageTracks
        guard !tracks.isEmpty else { return [] }
        let active = Set(activeAlignmentProviders().map(\.trackId))
        let state = annotationTrackDisplayState
        return tracks.filter {
            !state.hiddenTrackIDs.contains($0.id) && active.contains($0.source ?? "")
        }.sorted {
            let a = state.order.firstIndex(of: $0.id) ?? Int.max
            let b = state.order.firstIndex(of: $1.id) ?? Int.max
            return a < b
        }.map { track in
            let color: NSColor = track.id.hasSuffix("-high") ? .systemTeal :
                (track.id.hasSuffix("-zero") ? .systemPurple : .systemOrange)
            let name = state.displayNames[track.id] ?? track.name
            let label = [name, track.description].compactMap { $0 }.joined(separator: " · ")
            return CoverageLane(track: track, label: label, color: color)
        }
    }

    private func coverageMark(
        _ annotation: SequenceAnnotation, frame: ReferenceFrame, y: CGFloat
    ) -> CGRect? {
        if let filter = visibleAnnotationTypes, !filter.contains(annotation.type) { return nil }
        if !annotationFilterText.isEmpty, !annotation.name.localizedCaseInsensitiveContains(annotationFilterText) { return nil }
        if let keys = localAnnotationRenderFilterKeys {
            guard let row = annotation.qualifiers["annotation_db_row_id"]?.values.first,
                  keys.contains("\(annotationTrackID(for: annotation)):\(row)") else { return nil }
        }
        return CoverageLane.mark(
            start: frame.screenPosition(for: Double(annotation.start)), end: frame.screenPosition(for: Double(annotation.end)),
            y: y, left: frame.leadingInset, right: CGFloat(frame.pixelWidth) - frame.trailingInset
        )
    }

    func drawCoverageLanes(below rect: CGRect, frame: ReferenceFrame, context: CGContext) -> CGFloat {
        let lanes = coverageLanes
        let top = rect.maxY + coverageToConsensusGap
        guard !lanes.isEmpty else { return top }
        context.saveGState()
        defer { context.restoreGState() }
        var rows: [String: Int] = [:]
        for (i, lane) in lanes.enumerated() {
            let y = top + CGFloat(i) * CoverageLane.height
            rows[lane.track.id] = i
            let label = CGRect(x: frame.leadingInset, y: y,
                               width: max(0, CGFloat(frame.pixelWidth) - frame.trailingInset - frame.leadingInset), height: 13)
            (lane.label as NSString).draw(in: label, withAttributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.labelColor
            ])
        }
        if let tracks = annotationLoad.density(for: annotationViewport(frame: frame, region: Self.visibleRegion(of: frame))) {
            for track in tracks {
                guard let i = rows[track.id] else { continue }
                paintCoverageDensity(track, frame: frame, color: lanes[i].color,
                                     y: top + CGFloat(i) * CoverageLane.height, context: context)
            }
        } else if cachedAnnotationRegion?.chromosome == frame.chromosome {
            for annotation in cachedBundleAnnotations {
                guard let i = rows[annotationTrackID(for: annotation)],
                      let mark = coverageMark(annotation, frame: frame, y: top + CGFloat(i) * CoverageLane.height) else { continue }
                context.setFillColor(lanes[i].color.cgColor)
                context.fill(mark)
                if selectedAnnotation?.id == annotation.id {
                    context.setStrokeColor(NSColor.labelColor.cgColor)
                    context.stroke(mark.insetBy(dx: -0.5, dy: -0.5), width: 1)
                }
            }
        }
        return top + CGFloat(lanes.count) * CoverageLane.height
    }

    func selectCoverageMarkIfNeeded(_ annotation: SequenceAnnotation) {
        guard annotationTrackID(for: annotation).hasPrefix("coverage-"),
              coverageLanes.contains(where: { $0.track.id == annotationTrackID(for: annotation) }),
              annotation.start >= 0, annotation.end > annotation.start else { return }
        selectionRange = annotation.start..<annotation.end
        selectionStartBase = annotation.start
        isUserColumnSelection = true
    }

    func coverageHit(at point: NSPoint, frame: ReferenceFrame) -> SequenceAnnotation? {
        let top = lastRenderedCoverageY + coverageStripHeight + coverageToConsensusGap
        guard point.y >= top, point.y < lastRenderedReadY, cachedAnnotationRegion?.chromosome == frame.chromosome else { return nil }
        let i = Int((point.y - top) / CoverageLane.height)
        let lanes = coverageLanes
        guard lanes.indices.contains(i) else { return nil }
        let y = top + CGFloat(i) * CoverageLane.height
        return cachedBundleAnnotations.first {
            annotationTrackID(for: $0) == lanes[i].track.id && coverageMark($0, frame: frame, y: y)?.contains(point) == true
        }
    }
}
