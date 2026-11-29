// CondaRootReadOnlyOverrideProbeTests.swift - PROBE-T row 5 (CONDA-ROOT-READONLY-OVERRIDE-IGNORED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// An administrator's shared tool folder that the account can read and not write is a conda root a tool runs from
/// (PROBE-T row 5 ran `micromamba run -n pigz pigz --version` from a chmod 555 root: exit 0). The override is dropped
/// for the default root with no word, because `currentCondaRootURL(environment:)` keeps it only when
/// `ManagedStorageLocation.validateSelection` passes, and that check writes a probe file
/// (`ManagedStorageConfigStore.swift:184-196`, `ManagedStorageLocation.swift:101-103`). Ruling ARCH, red test.
final class CondaRootReadOnlyOverrideProbeTests: XCTestCase {

    func testAReadOnlyCondaRootOverrideIsKept() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("conda-ro-probe-\(UUID().uuidString)", isDirectory: true)
        let home = base.appendingPathComponent("home", isDirectory: true)
        let shared = base.appendingPathComponent("shared-conda", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: shared.appendingPathComponent("envs", isDirectory: true), withIntermediateDirectories: true
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: shared.path)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shared.path)
            try? FileManager.default.removeItem(at: base)
        }
        XCTAssertFalse(FileManager.default.isWritableFile(atPath: shared.path), "the setup is read-only")

        let store = ManagedStorageConfigStore(homeDirectory: home, appIdentity: .preview, environmentProvider: { [:] })
        let resolved = store.currentCondaRootURL(environment: ["LUNGFISH_CONDA_ROOT": shared.path])

        XCTAssertEqual(
            resolved.standardizedFileURL.path,
            shared.standardizedFileURL.path,
            "a read-only shared conda root was dropped for \(resolved.path) with no word"
        )
    }
}
