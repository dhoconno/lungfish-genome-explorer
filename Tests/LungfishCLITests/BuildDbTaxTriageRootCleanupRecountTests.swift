// BuildDbTaxTriageRootCleanupRecountTests.swift - A recount of a plain TaxTriage folder keeps the row of the cleanup that deleted top/
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// TT-LEGACY-CLEANUP-ROW-VANISHES-ON-RECOUNT (backlog zero, lane W3B-2). A plain TaxTriage folder, an older run or an import
// that a build up to 14223 rebuilt without `--no-cleanup`, lost `top/`, and its root record is that build's
// `lungfish build-db taxtriage` record, which shows TT-LEGACY-CLEANUP-REMOVES-TOP. Build-db writes its record over that
// root record (`BuildDbCommand+Provenance.swift`, `writeFolderProvenance`), and the app counts such a database again once,
// so the row went at the first recount, though `top/` stays gone. The record beside the database already carried the
// earlier run (lane X5-3, `BuildDbTaxTriageCarriedCleanupTests`).

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class BuildDbTaxTriageRootCleanupRecountTests: XCTestCase {
    private let cleanupRow = "TT-LEGACY-CLEANUP-REMOVES-TOP"
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "build-db-taxtriage-root-cleanup-recount")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The app's recount (`MainSplitViewController+ClassifierDisplay.swift`) keeps the row, and so does the next recount,
    /// whose record carries the run of build 14223.
    func testTheAppsRecountOfAPlainFolderKeepsTheRowOfTheCleanupThatDeletedTop() async throws {
        try await assertARecountKeepsTheRow(["--force", "--no-cleanup"])
    }

    /// A plain `lungfish-cli build-db taxtriage <folder> --force`, which keeps `top/` since TT-m1, keeps the row too.
    func testACommandLineRebuildOfAPlainFolderKeepsTheRowOfTheCleanupThatDeletedTop() async throws {
        try await assertARecountKeepsTheRow(["--force"])
    }

    /// Runs `build-db taxtriage` with `flags` on a folder build 14223 rebuilt with its cleanup, then the app's recount. It
    /// gathers what it reads and asserts after its last run.
    private func assertARecountKeepsTheRow(_ flags: [String], line: UInt = #line) async throws {
        let folder = try plainFolder(named: "taxtriage", ranTheCleanupAt: "Lungfish 2026.11.16 (14223)")
        let before = try shown(folder)

        try await rebuild(folder, flags)
        let afterRecount = try shown(folder)
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: folder))
        try await rebuild(folder, ["--force", "--no-cleanup"])
        let afterNext = try shown(folder)

        XCTAssertEqual([before, afterRecount, afterNext], [[cleanupRow], [cleanupRow], [cleanupRow]],
                       "\(flags): build 14223 ran the cleanup, and top/ is still gone after a recount and the next", line: line)
        XCTAssertEqual(AffectedResults.kind(of: record), .taxTriageLegacyCleanup, "\(flags)", line: line)
        XCTAssertEqual(Array(try XCTUnwrap(record.steps.last).argv.dropFirst()),
                       ["build-db", "taxtriage", folder.path] + flags, "the last step is this recount", line: line)
    }

    /// A root record whose build-db run kept `top/` (`--no-cleanup`) shows no row after a recount either.
    func testARecountOfAPlainFolderWhoseEarlierBuildKeptTopShowsNoRow() async throws {
        let folder = try plainFolder(named: "kept", ranTheCleanupAt: "Lungfish 2026.11.16 (14223)", noCleanup: true)
        let before = try shown(folder)
        try await rebuild(folder, ["--force", "--no-cleanup"])
        XCTAssertEqual([before, try shown(folder)], [[], []], "--no-cleanup kept top/")
    }

    /// A copy of `taxtriage-mini` with no BAMs and no `top/`, whose root record is a `build-db taxtriage <folder> --force`
    /// run of `appVersion`, with `--no-cleanup` when `noCleanup`. No other workflow's record is there.
    private func plainFolder(named name: String, ranTheCleanupAt appVersion: String, noCleanup: Bool = false) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.copyItem(
            at: BuildDbStreamCapture.fixturesFolder.appendingPathComponent("taxtriage-mini", isDirectory: true), to: folder
        )
        try FileManager.default.removeItem(at: folder.appendingPathComponent("minimap2", isDirectory: true))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("top", isDirectory: true))
        let argv = ["lungfish-cli", "build-db", "taxtriage", folder.path, "--force"] + (noCleanup ? ["--no-cleanup"] : [])
        var older = ProvenanceEnvelope.fixture(workflowName: "lungfish build-db taxtriage", argv: argv)
        older.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        if noCleanup { older.options = ProvenanceOptions(explicit: ["noCleanup": .boolean(true)]) }
        try ProvenanceJSON.encoder.encode(older).write(to: folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename))
        return folder
    }

    private func rebuild(_ folder: URL, _ flags: [String]) async throws {
        let command = try BuildDbCommand.TaxTriageSubcommand.parse([folder.path] + flags)
        try await command.run()
    }

    /// The ids of the legacy cleanup rows the folder shows, as the Inspector reads them for a TaxTriage result with the
    /// files beside its root record.
    private func shown(_ folder: URL) throws -> [String] {
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: folder))
        return AffectedResults.rows(for: record, kind: .taxTriage, recordFolder: folder).map(\.backlogID)
            .filter { $0 == cleanupRow }
    }
}
