// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// Confine AppKit wheel, momentum and magnification handling to the local
/// ruler. A gesture issues exactly one query, after motion settles.
struct GBZPanSurface: NSViewRepresentable {
    enum Input {
        case pan(Double)
        case zoom(Double, anchor: Double)
        case tap(Double)
        case finish
        case cancel
    }
    var inset: CGFloat = 5
    var passVertical = false
    let receive: (Input) -> Void
    func makeNSView(context: Context) -> Pad { Pad(frame: .zero) }
    func updateNSView(_ nsView: Pad, context: Context) { nsView.receive = receive; nsView.inset = inset; nsView.passVertical = passVertical }
    static func dismantleNSView(_ nsView: Pad, coordinator: ()) { nsView.stop() }

    final class Pad: NSView {
        var receive: ((Input) -> Void)?
        private var pending: Task<Void, Never>?
        private var origin: CGFloat?
        private var delta: Double = 0
        private var factor: Double = 1
        private var pivot: Double?
        private var dragged = false
        var passVertical = false
        var inset: CGFloat = 5
        private var width: CGFloat { max(1, bounds.width - 2 * inset) }

        func stop() {
            pending?.cancel()
            pending = nil
            origin = nil
            dragged = false
            delta = 0
            factor = 1
            pivot = nil
        }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        private func x(_ event: NSEvent) -> Double {
            convert(event.locationInWindow, from: nil).x - inset
        }

        override func mouseDown(with event: NSEvent) {
            if pending != nil { receive?(.cancel) }
            stop()
            origin = x(event)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let origin else { return }
            let distance = origin - x(event)
            if abs(distance) >= 3 { dragged = true }
            if dragged { receive?(.pan(distance / width)) }
        }

        override func mouseUp(with event: NSEvent) {
            guard origin != nil else { return }
            if dragged { receive?(.finish) }
            else { receive?(.tap(x(event) / width)) }
            stop()
        }

        private func settle() {
            pending?.cancel()
            pending = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(105)) } catch { return }
                guard let self, window != nil else { return }
                receive?(.finish)
                stop()
            }
        }

        override func scrollWheel(with event: NSEvent) {
            if passVertical && !event.modifierFlags.contains(.option) &&
                abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
                super.scrollWheel(with: event)
                return
            }
            let unit: Double = event.hasPreciseScrollingDeltas ? 1 : 24
            if event.modifierFlags.contains(.option) {
                pivot = pivot ?? x(event) / width
                factor = min(1e10, max(1e-10, factor * exp(event.scrollingDeltaY * unit / 180)))
                receive?(.zoom(factor, anchor: pivot ?? 0.5))
            } else {
                let d = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
                delta -= d * unit / width
                receive?(.pan(delta))
            }
            settle()
        }

        override func magnify(with event: NSEvent) {
            if event.phase == .cancelled { stop(); receive?(.cancel); return }
            pivot = pivot ?? x(event) / width
            factor = min(1e10, max(1e-10, factor * (1 + event.magnification)))
            receive?(.zoom(factor, anchor: pivot ?? 0.5))
            if event.phase == .ended { receive?(.finish); stop() }
            else if event.phase.isEmpty { settle() }
        }

        override func cancelOperation(_ sender: Any?) { stop(); receive?(.cancel) }
    }
}
