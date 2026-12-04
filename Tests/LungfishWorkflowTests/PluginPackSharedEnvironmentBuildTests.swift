// PluginPackSharedEnvironmentBuildTests.swift - SINGLE-CELL-PACK-REINSTALL (X10-4, tsv:91)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// A Reinstall of the Single-Cell Analysis pack rebuilt `sc-embed` four times, once for each of its four tools, since the
/// install loop runs one build for each requirement and the four name the same environment and the same bundled lock.
/// Tools that share an environment and one install input build it once. Tools that install different things into one
/// environment still build one after another.
final class PluginPackSharedEnvironmentBuildTests: XCTestCase {
    private actor BuildRecorder {
        private(set) var builds: [(environment: String, reinstall: Bool)] = []
        func record(_ environment: String, _ reinstall: Bool) { builds.append((environment, reinstall)) }
    }

    /// The conda builds one install of `pack` runs. The stand-in builds nothing, so the pack fails its final check, as in
    /// the neighbouring install tests, and the test reads the builds that ran before it.
    private func buildsRun(of pack: PluginPack, reinstall: Bool) async throws -> [(environment: String, reinstall: Bool)] {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("shared-environment-build-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let recorder = BuildRecorder()
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { sandbox.appendingPathComponent("micromamba") },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, environment, reinstall, _ in await recorder.record(environment, reinstall) },
            storageAvailability: { .available(ManagedStorageLocation(rootURL: sandbox)) }
        )
        do {
            try await service.install(pack: pack, reinstall: reinstall, progress: nil)
            XCTFail("The stand-in build makes no environment, so the pack cannot verify")
        } catch let error as PluginPackStatusServiceError {
            guard case .verificationFailed = error else { throw error }
        }
        return await recorder.builds
    }

    private func requirement(_ id: String, installs packages: [String]) -> PackToolRequirement {
        PackToolRequirement(
            id: id, displayName: id, environment: "shared-env", installPackages: packages, executables: [id]
        )
    }

    private func pack(_ requirements: [PackToolRequirement]) -> PluginPack {
        PluginPack(
            id: "shared-env-pack", name: "Shared Environment Pack", description: "Test pack",
            sfSymbol: "wrench.and.screwdriver", packages: [], category: "Testing", requirements: requirements
        )
    }

    func testAReinstallOfTheSingleCellPackBuildsScEmbedOnce() async throws {
        let builds = try await buildsRun(of: .singleCellPack, reinstall: true)
        XCTAssertEqual(builds.map(\.environment), ["sc-embed"], "the four tools built sc-embed \(builds.count) times")
        XCTAssertTrue(builds.allSatisfy(\.reinstall))
    }

    func testAFirstInstallOfTheSingleCellPackBuildsScEmbedOnce() async throws {
        let builds = try await buildsRun(of: .singleCellPack, reinstall: false)
        XCTAssertEqual(builds.map(\.environment), ["sc-embed"], "the four tools built sc-embed \(builds.count) times")
    }

    func testFourToolsOfOneInstallInOneEnvironmentBuildItOnce() async throws {
        let four = (1...4).map { requirement("tool-\($0)", installs: ["shared-lock-input"]) }
        let builds = try await buildsRun(of: pack(four), reinstall: true)
        XCTAssertEqual(builds.count, 1, "four tools of one environment and one input built it \(builds.count) times")
    }

    func testToolsThatInstallDifferentThingsInOneEnvironmentStillBuildSeparately() async throws {
        let two = [requirement("tool-a", installs: ["a"]), requirement("tool-b", installs: ["b"])]
        let builds = try await buildsRun(of: pack(two), reinstall: true)
        XCTAssertEqual(builds.map(\.environment), ["shared-env", "shared-env"])
    }

    func testARequirementWithAManagedDatabaseBuildsAlone() {
        let plain = requirement("plain", installs: ["same"])
        let withDatabase = PackToolRequirement(
            id: "with-db", displayName: "with-db", environment: "shared-env", installPackages: ["same"],
            executables: ["with-db"], managedDatabaseID: "some-database"
        )
        XCTAssertNotNil(plain.sharedBuildKey)
        XCTAssertNil(withDatabase.sharedBuildKey, "a requirement the install does more for after the build must not be merged away")
    }
}
