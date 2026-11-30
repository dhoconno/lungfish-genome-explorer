// AnnotationDrawerWriteGuardPinTests.swift - Every write path of the annotation drawer asks the project's write gate
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W5-4 (DRAWER-WRITE-GUARD-UNPINNED). The drawer changes a bundle's variant database in five places,
// the deletion of variants, the import of sample metadata, the edit of a sample's display name, the edit of a metadata
// value and the deletion of a metadata column. Each place opens with `canWriteVariantDatabaseOutputs`, which refuses
// the write in a window that is read only. No test read those ten calls, so a change that dropped one would have
// passed the unit tier. This pin reads the three source files, as `OperationRoutingTests` reads the routes of the
// app delegate, and counts the guard of each place.

import XCTest

final class AnnotationDrawerWriteGuardPinTests: XCTestCase {
    /// The drawer files that write variant data or sample metadata, and for each place the number of guards it holds,
    /// by the name the refusal gives the person. The counts add up to the ten calls outside the definition.
    private static let guards: [(file: String, workflow: String, calls: Int)] = [
        ("AnnotationTableDrawerView+DeleteAndSampleData.swift", "Variant deletion", 4),
        ("AnnotationTableDrawerView+SampleMetadata.swift", "Sample metadata import", 2),
        ("AnnotationTableDrawerView+SampleMetadata.swift", "Sample display name edit", 1),
        ("AnnotationTableDrawerView+SampleMetadata.swift", "Sample metadata edit", 1),
        ("AnnotationTableDrawerView+SampleVisibility.swift", "Sample metadata column deletion", 2),
    ]

    /// The text of a source file of the drawer.
    private static func source(of file: String, from path: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(path)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/LungfishApp/Views/Viewer/\(file)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// The lines of `source` that open with the guard of `workflow`, called on `self` or not.
    private static func guardCount(in source: String, workflow: String) -> Int {
        let plain = "guard canWriteVariantDatabaseOutputs(workflowName: \"\(workflow)\") else"
        let viaSelf = "guard self.canWriteVariantDatabaseOutputs(workflowName: \"\(workflow)\") else"
        return source.components(separatedBy: "\n").filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix(plain) || trimmed.hasPrefix(viaSelf)
        }.count
    }

    /// Each place holds the number of guards it had when the pin was written. A guard that is dropped, or that is no
    /// longer a `guard ... else`, leaves the count short.
    func testEveryWritePathOfTheDrawerHoldsItsGuard() throws {
        for entry in Self.guards {
            let found = Self.guardCount(in: try Self.source(of: entry.file), workflow: entry.workflow)
            XCTAssertEqual(
                found, entry.calls,
                "\(entry.file) holds \(found) guards for \"\(entry.workflow)\" and the drawer needs \(entry.calls), so a write "
                    + "in a read-only window is not refused where the guard was dropped"
            )
        }
    }

    /// The three files hold ten calls and no other, so a new call without its place in the table above fails here and
    /// is added to the table.
    func testTheThreeFilesHoldExactlyTenCallsOfTheGuard() throws {
        var total = 0
        for file in Set(Self.guards.map(\.file)).sorted() {
            total += try Self.source(of: file).components(separatedBy: "canWriteVariantDatabaseOutputs(").count - 1
        }
        XCTAssertEqual(Self.guards.map(\.calls).reduce(0, +), 10, "the table lists ten guards")
        XCTAssertEqual(total, 10, "the three drawer files hold \(total) calls of canWriteVariantDatabaseOutputs and the pin lists ten")
    }

    /// The count sees a dropped guard. One guard of the variant deletion is cut from the real source in memory, and the
    /// count of the pin falls from four to three, the red that dropping the line from the file gives.
    func testTheCountFallsWhenOneGuardIsDropped() throws {
        let source = try Self.source(of: "AnnotationTableDrawerView+DeleteAndSampleData.swift")
        let guardLine = "guard canWriteVariantDatabaseOutputs(workflowName: \"Variant deletion\") else { return }"
        let range = try XCTUnwrap(source.range(of: guardLine), "the first guard of the variant deletion is not where the pin reads it")
        var dropped = source
        dropped.removeSubrange(range)
        XCTAssertEqual(Self.guardCount(in: source, workflow: "Variant deletion"), 4)
        XCTAssertEqual(Self.guardCount(in: dropped, workflow: "Variant deletion"), 3)
    }
}
