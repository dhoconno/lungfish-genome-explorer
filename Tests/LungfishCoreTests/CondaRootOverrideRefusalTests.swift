// CondaRootOverrideRefusalTests.swift - CONDA-ROOT-OVERRIDE-OTHER-REFUSALS-SILENT (X10-4, tsv:362)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// A `LUNGFISH_CONDA_ROOT` that `validateCondaRootSelection` refuses for a space, for nesting in a project or the app, or
/// for a parent that is not a folder is dropped for the default conda root, and nothing said why (the storage root
/// override logs its reason in the same file). The drop stays, since no tool runs from such a root. The store keeps the
/// reason, so `currentCondaRootURL(environment:)` can say it and a caller can ask for it.
final class CondaRootOverrideRefusalTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("conda-root-refusal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: base.appendingPathComponent("home", isDirectory: true), withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func makeStore() -> ManagedStorageConfigStore {
        ManagedStorageConfigStore(
            homeDirectory: base.appendingPathComponent("home", isDirectory: true),
            appIdentity: .preview,
            environmentProvider: { [:] }
        )
    }

    /// The override is refused with `reason` and the default conda root is used.
    private func assertDropped(
        _ path: String, for reason: ManagedStorageLocation.ValidationError,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let store = makeStore()
        let environment = ["LUNGFISH_CONDA_ROOT": path]
        XCTAssertEqual(
            store.condaRootOverrideRefusal(environment: environment), reason,
            "the override \(path) was dropped with no reason kept", file: file, line: line
        )
        XCTAssertEqual(
            store.currentCondaRootURL(environment: environment).standardizedFileURL.path,
            store.currentLocation(environment: [:]).condaRootURL.standardizedFileURL.path,
            "a refused override still falls back to the default conda root", file: file, line: line
        )
    }

    func testARootWithASpaceKeepsItsReason() {
        assertDropped(base.appendingPathComponent("shared volume/conda", isDirectory: true).path, for: .containsSpaces)
    }

    func testARootInsideAProjectKeepsItsReason() {
        assertDropped(
            base.appendingPathComponent("Study.lungfish/conda", isDirectory: true).path, for: .nestedInsideProject
        )
    }

    func testARootInsideTheAppKeepsItsReason() {
        assertDropped(
            base.appendingPathComponent("Lungfish.app/Contents/conda", isDirectory: true).path,
            for: .nestedInsideAppBundle
        )
    }

    func testARootWhoseParentIsNotAFolderKeepsItsReason() throws {
        let file = base.appendingPathComponent("not-a-folder")
        try Data("x".utf8).write(to: file)
        assertDropped(file.appendingPathComponent("sub/conda", isDirectory: true).path, for: .unreachable)
    }

    func testAKeptOrAbsentOverrideHasNoRefusal() throws {
        let store = makeStore()
        let shared = base.appendingPathComponent("shared-conda", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        XCTAssertNil(store.condaRootOverrideRefusal(environment: [:]))
        XCTAssertNil(store.condaRootOverrideRefusal(environment: ["LUNGFISH_CONDA_ROOT": "  "]))
        XCTAssertNil(store.condaRootOverrideRefusal(environment: ["LUNGFISH_CONDA_ROOT": shared.path]))
        XCTAssertEqual(
            store.currentCondaRootURL(environment: ["LUNGFISH_CONDA_ROOT": shared.path]).standardizedFileURL.path,
            shared.standardizedFileURL.path
        )
    }
}
