// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishKit
import Observation
import SwiftUI

/// Window coordinates and membership come from the archive, including any clipping at a boundary.
struct GBZSharingDisplay: Equatable, Sendable {
    let range: ClosedRange<Int>
    let groups: [[String]]
    let missing: [String]
    let panelSize: Int

    static func defaultWidth(_ bin: Int) -> Int {
        bin == 100_000 ? bin : 25_000
    }

    var interval: String {
        if range.lowerBound == range.upperBound { return "Base " + range.lowerBound.formatted() }
        return "Bases " + range.lowerBound.formatted() + "–" + range.upperBound.formatted()
    }

    var compared: String {
        let count = groups.reduce(0) { $0 + $1.count }
        let unit = panelSize == 1 ? "chromosome copy" : "chromosome copies"
        return "Compared \(count.formatted()) of \(panelSize.formatted()) \(unit)"
    }

    func groupTitle(_ index: Int) -> String {
        let count = groups[index].count
        return "Group \((index + 1).formatted()) · \(count.formatted()) \(count == 1 ? "copy" : "copies")"
    }

    static func spoken(_ label: String) -> String {
        guard let split = label.lastIndex(of: "#") else { return label }
        return String(label[..<split]) + ", copy " + label[label.index(after: split)...]
    }
}

/// The user starts a single comparison. Only that run may update its inspector.
@MainActor @Observable
final class GBZSharingSession {
    @ObservationIgnored private var worker: Task<GBZSharingDisplay, Error>?
    private(set) var pending: UUID?
    private(set) var result: GBZSharingDisplay?
    private(set) var failure: String?

    func start() {
        cancel()
        pending = UUID()
    }

    func cancel() {
        worker?.cancel()
        worker = nil
        pending = nil
        result = nil
        failure = nil
    }

    func check(_ id: UUID, using operation: @escaping @Sendable () throws -> GBZSharingDisplay) async {
        guard pending == id, worker == nil else { return }
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try operation()
        }
        self.worker = worker
        defer {
            if pending == id {
                self.worker = nil
                pending = nil
            }
        }
        do {
            let report = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
            guard pending == id, !Task.isCancelled else { return }
            result = report
        } catch is CancellationError {
            return
        } catch {
            guard pending == id, !Task.isCancelled else { return }
            failure = error.localizedDescription
        }
    }
}

@MainActor
struct GBZLocalSharingView: View {
    let model: GBZState
    @State private var expanded = false
    @State private var chosenWidth: Int?

    private struct Scope: Hashable {
        let generation: UUID
        let track: PanGBZ.Track
        let position: Int
        let width: Int
    }

    var body: some View {
        let width = chosenWidth ?? GBZSharingDisplay.defaultWidth(model.binWidth)
        let scope = Scope(generation: model.generation, track: model.track, position: model.position, width: width)
        DisclosureGroup("Local DNA groups", isExpanded: $expanded) {
            if expanded {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Compare the DNA between two landmarks near base \(scope.position).")
                        .fixedSize(horizontal: false, vertical: true)
                        .modifier(GBZGuideLabel(model: model))
                    Picker("Window", selection: Binding(get: { width }, set: { chosenWidth = $0 })) {
                        Text("1 kb").accessibilityLabel("1 kilobase").tag(1_000)
                        Text("25 kb").accessibilityLabel("25 kilobases").tag(25_000)
                        Text("100 kb").accessibilityLabel("100 kilobases").tag(100_000)
                    }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small)
                    .accessibilityLabel("Reference window size")
                    // Changing the window discards the complete session, including a running task.
                    GBZSharingAction(archive: model.archive, track: scope.track,
                                     position: scope.position, width: width)
                        .id(scope)
                }
                .font(ContentTypographyModel.shared.font(for: .detail))
                .padding(.top, 4)
            }
        }
        .font(ContentTypographyModel.shared.font(for: .body))
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

@MainActor
private struct GBZSharingAction: View {
    let archive: PanGBZ
    let track: PanGBZ.Track
    let position: Int
    let width: Int
    @State private var session = GBZSharingSession()

    var body: some View {
        let request = session.pending
        VStack(alignment: .leading, spacing: 7) {
            if request != nil {
                HStack {
                    ProgressView("Comparing DNA…").controlSize(.small)
                    Button("Cancel") { session.cancel() }
                        .accessibilityLabel("Cancel DNA comparison")
                }
            } else if let result = session.result {
                report(result)
            } else {
                Button("Compare DNA") { session.start() }
                    .help("Group chromosome copies with exactly the same DNA in this window.")
                if let message = session.failure {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }
        .controlSize(.small)
        .task(id: request) {
            guard let request else { return }
            await session.check(request) { [archive, track, position, width] in
                let value = try archive.localSharing(track: track, position: position, width: width)
                return GBZSharingDisplay(range: value.range, groups: value.groups,
                                         missing: value.missing, panelSize: value.panelSize)
            }
        }
        .onDisappear { session.cancel() }
    }

    private func report(_ result: GBZSharingDisplay) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: track.reference + " · " + track.contig)
                Text(verbatim: result.interval).monospacedDigit()
                Text(verbatim: result.compared).fontWeight(.medium)
                if !result.groups.isEmpty {
                    Text(result.groups.count == 1
                         ? "This interval cannot distinguish the compared copies."
                         : "Exact matches here · # indicates the copy number")
                        .help("Groups can change elsewhere. The number after # identifies a chromosome copy.")
                        .foregroundStyle(.secondary)
                    ForEach(result.groups.indices, id: \.self) { index in
                        members(result.groups[index], title: result.groupTitle(index))
                    }
                }
                if !result.missing.isEmpty {
                    members(result.missing, title: "Could not compare · " + result.missing.count.formatted())
                    Text("Try another width to check these copies.")
                        .help("A missing comparison cannot tell you whether DNA is absent.")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .frame(maxHeight: 240)
    }

    private func members(_ labels: [String], title: String) -> some View {
        // Scope row identities to this group. Flattened lists reuse index zero
        // and can leave later groups and unresolved copies with blank rows.
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: title).fontWeight(.medium).padding(.top, 3).accessibilityAddTraits(.isHeader)
            ForEach(labels, id: \.self) { label in
                Text(verbatim: label)
                    .accessibilityLabel(GBZSharingDisplay.spoken(label))
            }
        }
    }
}
