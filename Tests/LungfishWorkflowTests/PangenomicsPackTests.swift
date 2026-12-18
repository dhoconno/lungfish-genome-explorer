// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishWorkflow

final class PangenomicsPackTests: XCTestCase {
    func testOnlyVGRequiresALocalBuild() throws {
        let pack = try XCTUnwrap(PluginPack.builtInPack(id: "pangenomics"))
        let lock = try ManagedToolLock.loadFromBundle()
        XCTAssertEqual(pack.installEnvironmentNames, ["vg", "gfatools", "minigraph", "odgi"])
        XCTAssertEqual(pack.packages, pack.installEnvironmentNames)
        XCTAssertEqual(pack.localVGRequirement?.version, "1.79.0")
        XCTAssertEqual(pack.localVGRequirement?.installPackages, [])
        XCTAssertNil(lock.packageSpec(forEnvironment: "vg"))
        XCTAssertEqual(lock.packTools.filter { $0.localBinary == true }.map(\.id), ["pangenomics/vg"])
        for requirement in pack.toolRequirements {
            let spec = try XCTUnwrap(lock.packTool(packID: pack.id, id: requirement.id))
            XCTAssertEqual(requirement.version, spec.version)
            XCTAssertEqual(requirement.executables, spec.executables)
            XCTAssertEqual(requirement.license, spec.license)
            XCTAssertEqual(requirement.sourceURL, spec.sourceUrl)
            XCTAssertNotNil(requirement.smokeTest)
            if requirement.id != "vg" {
                XCTAssertEqual(requirement.installPackages, [try XCTUnwrap(spec.packageSpec)])
            }
        }
    }

    func testVGDoesNotFallBackToCondaOrAnUnregisteredExecutable() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let manager = CondaManager(rootPrefix: root)
        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, _, _, _ in XCTFail("Unexpected conda install") },
            storageAvailability: { .available(.init(rootURL: root)) })
        let file = root.appendingPathComponent("envs/vg/bin/vg")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        let status = await service.status(for: .pangenomicsPack)
        XCTAssertEqual(status.state, .needsInstall)
        XCTAssertTrue(try XCTUnwrap(status.toolStatuses.first { $0.id == "vg" }).needsReinstall)
        do {
            try await service.install(pack: .pangenomicsPack, reinstall: false, progress: nil)
            XCTFail("Missing local build accepted")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("--vg-binary"))
        }
        do {
            try await service.installLocalVG(from: file)
            XCTFail("Shell script accepted")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("arm64"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testBadLibraryInventoryRollsBackTheEntireReplacement() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let service = PluginPackStatusService(
            condaManager: CondaManager(rootPrefix: root),
            storageAvailability: { .available(.init(rootURL: root)) })
        let previous = root.appendingPathComponent("envs/vg/previous")
        let input = root.appendingPathComponent("dist/bin/vg")
        for file in [previous, input] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try Data("original".utf8).write(to: previous)
        // A header gets past the architecture check. The invalid inventory must stop the install before launch.
        try Data([0xcf, 0xfa, 0xed, 0xfe, 12, 0, 0, 1, 0, 0, 0, 0, 2, 0, 0, 0]).write(to: input)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: input.path)
        let pin = try ManagedVG.digest(input)
        try JSONEncoder().encode(["bin/vg": pin, "lib/../outside.dylib": pin])
            .write(to: root.appendingPathComponent("dist/manifest.json"))
        do {
            try await service.installLocalVG(from: input)
            XCTFail("Traversal accepted")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Invalid file list"), error.localizedDescription)
        }
        XCTAssertEqual(try Data(contentsOf: previous), Data("original".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("envs/vg/bin/vg").path))
    }

    func testLocalBuildCannotBeExportedInAnOfflinePack() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let output = root.appendingPathComponent("export")
        do {
            _ = try await CondaOfflinePackService().exportPack(
                pack: .pangenomicsPack, condaRoot: root, output: output, commandLine: [])
            XCTFail("Local build was exported")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("local Apple Silicon"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
}
