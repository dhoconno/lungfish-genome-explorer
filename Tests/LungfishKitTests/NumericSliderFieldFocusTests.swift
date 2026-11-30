// NumericSliderFieldFocusTests.swift - A value written while the field has focus shows at once (VS-RESET-FOCUS-FIELD)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import XCTest
import LungfishTestSupport
@testable import LungfishKit

/// What a hosted field binds, as the Inspector's view model binds Track Height.
@MainActor
private final class SliderFocusModel: ObservableObject {
    @Published var value: Double
    /// The value the host last drew, which the host sets from its own `onChange` after it drew the value.
    @Published var drawnValue: Double
    /// Set by the test to move focus to the second field, as a click away or Tab does.
    @Published var moveFocusAway = false
    /// Set by the host once the second field has focus, which is after the slider field lost it.
    @Published var otherFieldHasFocus = false

    init(value: Double) {
        self.value = value
        self.drawnValue = value
    }
}

/// The slider field beside a second text field that can take its focus.
private struct HostedSliderField: View {
    @ObservedObject var model: SliderFocusModel
    var inline = false
    @FocusState private var otherFocused: Bool
    @State private var otherText = ""

    var body: some View {
        VStack(spacing: 8) {
            if inline {
                InlineNumericSliderField(
                    accessibilityTitle: "Track Height", value: $model.value, in: 5...100, step: 1, suffix: "pt")
            } else {
                NumericSliderField("Track Height", value: $model.value, in: 5...100, step: 1, suffix: "pt")
            }
            TextField("Other", text: $otherText)
                .focused($otherFocused)
        }
        .padding(12)
        .frame(width: 320)
        .onChange(of: model.value) { _, drawn in
            model.drawnValue = drawn
        }
        .onChange(of: model.moveFocusAway) { _, move in
            if move { otherFocused = true }
        }
        .onChange(of: otherFocused) { _, focused in
            model.otherFieldHasFocus = focused
        }
    }
}

@MainActor
final class NumericSliderFieldFocusTests: XCTestCase {
    private var window: NSWindow?

    override func setUp() async throws {
        _ = NSApplication.shared
    }

    override func tearDown() async throws {
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }

    /// Hosts the field in a window and returns its text field once SwiftUI has drawn it, the one that shows `text`.
    private func host(_ model: SliderFocusModel, fieldShowing text: String, inline: Bool = false) throws -> NSTextField {
        let hosting = NSHostingView(rootView: HostedSliderField(model: model, inline: inline))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 344, height: 120), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        self.window = window

        var found: NSTextField?
        let drawn = waitUntilOnRunLoop(budget: .standard) {
            hosting.layoutSubtreeIfNeeded()
            found = Self.textFields(in: hosting).first { $0.isEditable && $0.stringValue == text }
            return found != nil
        }
        XCTAssertTrue(drawn, "the hosted field draws a text field that shows \"\(text)\"\n\(Self.dump(hosting))")
        return try XCTUnwrap(found)
    }

    private static func textFields(in view: NSView) -> [NSTextField] {
        let own = (view as? NSTextField).map { [$0] } ?? []
        return own + view.subviews.flatMap { textFields(in: $0) }
    }

    private static func dump(_ view: NSView, depth: Int = 0) -> String {
        let field = (view as? NSTextField).map { " editable=\($0.isEditable) value=\"\($0.stringValue)\"" } ?? ""
        let own = String(repeating: " ", count: depth * 2) + String(describing: type(of: view)) + field
        return ([own] + view.subviews.map { dump($0, depth: depth + 1) }).joined(separator: "\n")
    }

    /// What the field shows, from its editor while a person is in it.
    private func shownText(_ field: NSTextField) -> String {
        field.currentEditor()?.string ?? field.stringValue
    }

    /// Puts the person in the field and waits until SwiftUI has taken the focus in. SwiftUI reads a focus change in its
    /// next update, so a value written at once would reach the field before its focus did. One drawn change after the
    /// person arrived is an update that follows the focus change.
    private func enter(_ field: NSTextField, model: SliderFocusModel) {
        XCTAssertEqual(window?.makeFirstResponder(field), true, "the field takes focus")
        XCTAssertNotNil(field.currentEditor(), "the person is in the field")
        model.value = 36
        XCTAssertTrue(waitUntilOnRunLoop(budget: .standard) { model.drawnValue == 36 }, "the host drew a change")
    }

    func testAValueWrittenWhileTheFieldHasFocusShowsAtOnce() throws {
        let model = SliderFocusModel(value: 35)
        let field = try host(model, fieldShowing: "35")
        enter(field, model: model)

        // Reset to Defaults writes the default into the binding while the field keeps focus.
        model.value = 20

        XCTAssertTrue(waitUntilOnRunLoop(budget: .standard) { self.shownText(field) == "20" },
                      "the field shows the reset value 20, found \"\(shownText(field))\"")
    }

    func testAResetWhileTheFieldHasFocusIsNotWrittenBackWhenFocusLeaves() throws {
        let model = SliderFocusModel(value: 35)
        let field = try host(model, fieldShowing: "35")
        enter(field, model: model)

        model.value = 20
        XCTAssertTrue(waitUntilOnRunLoop(budget: .standard) { model.drawnValue == 20 },
                      "the host drew the reset value")

        model.moveFocusAway = true
        XCTAssertTrue(waitUntilOnRunLoop(budget: .standard) { model.otherFieldHasFocus },
                      "focus moved to the second field, so the slider field lost it")

        XCTAssertEqual(model.value, 20, "the focus loss does not write the field's old text back over the reset")
        XCTAssertEqual(shownText(field), "20")
    }

    // The single-row variant has the same two paths (W5-3 review SF1), so the same two tests run on it.

    func testAValueWrittenWhileTheInlineFieldHasFocusShowsAtOnce() throws {
        let model = SliderFocusModel(value: 35)
        let field = try host(model, fieldShowing: "35", inline: true)
        enter(field, model: model)

        // Reset to Defaults writes the default into the binding while the field keeps focus.
        model.value = 20

        XCTAssertTrue(waitUntilOnRunLoop(budget: .standard) { self.shownText(field) == "20" },
                      "the inline field shows the reset value 20, found \"\(shownText(field))\"")
    }

    func testAResetWhileTheInlineFieldHasFocusIsNotWrittenBackWhenFocusLeaves() throws {
        let model = SliderFocusModel(value: 35)
        let field = try host(model, fieldShowing: "35", inline: true)
        enter(field, model: model)

        model.value = 20
        XCTAssertTrue(waitUntilOnRunLoop(budget: .standard) { model.drawnValue == 20 },
                      "the host drew the reset value")

        model.moveFocusAway = true
        XCTAssertTrue(waitUntilOnRunLoop(budget: .standard) { model.otherFieldHasFocus },
                      "focus moved to the second field, so the inline field lost it")

        XCTAssertEqual(model.value, 20, "the focus loss does not write the inline field's old text back over the reset")
        XCTAssertEqual(shownText(field), "20")
    }
}
