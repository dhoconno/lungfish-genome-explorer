// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import SwiftUI

/// Adds an approximate guide location to the comparison prompt. The guide
/// follows the focused base independently of the requested DNA window.
@MainActor
struct GBZGuideLabel: ViewModifier {
    let model: GBZState

    private struct Request: Hashable, Sendable {
        let project: URL
        let track: PanGBZ.Track
        let position: Int

        @concurrent func lookup(_ archive: PanGBZ) async throws -> PanGuideInterval? {
            try Task.checkCancellation()
            return try archive.guideInterval(in: project, track: track, position: position)
        }
    }

    private struct Caption {
        let visible: String
        let spoken: String
        let help: String

        init(_ guide: PanGuideInterval) {
            guard let location = guide.location else {
                self.init(noCall: guide.name, reason: "The guide has no reliable location for this base.")
                return
            }
            let from = location.range.lowerBound.formatted()
            let to = location.range.upperBound.formatted()
            let orientation = location.reverse ? "reverse" : "forward"
            let arrow = location.reverse ? "↶" : "→"
            self.init(
                visible: "≈ \(guide.name) · \(location.chromosome):\(from)–\(to) \(arrow)",
                spoken: "Approximate location on \(guide.name), \(location.chromosome), bases \(from) through \(to), \(orientation) orientation.",
                help: "Approximate guide interval for the selected base, in \(orientation) orientation. The DNA comparison uses its own interval."
            )
        }

        init(noCall name: String, reason: String) {
            self.init(visible: name + " · No call here",
                      spoken: "No guide location for this base on " + name + ".",
                      help: reason)
        }

        private init(visible: String, spoken: String, help: String) {
            self.visible = visible
            self.spoken = spoken
            self.help = help
        }
    }

    @State private var caption: (request: Request, text: Caption)?

    func body(content: Content) -> some View {
        let request = model.genes.project.map {
            Request(project: $0, track: model.track, position: model.position)
        }
        VStack(alignment: .leading, spacing: 3) {
            content
            if let caption, caption.request == request {
                Text(verbatim: caption.text.visible)
                    .foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(caption.text.spoken)
                    .help(caption.text.help)
            }
        }
        .task(id: request) {
            caption = nil
            guard let request else { return }
            do {
                guard let guide = try await request.lookup(model.archive), !Task.isCancelled else { return }
                caption = (request, Caption(guide))
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                caption = (request, Caption(noCall: "Coordinate guide", reason: error.localizedDescription))
            }
        }
        .onDisappear { caption = nil }
    }
}
