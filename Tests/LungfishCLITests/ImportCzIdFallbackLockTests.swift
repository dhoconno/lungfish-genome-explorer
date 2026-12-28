// ImportCzIdFallbackLockTests.swift - Cooperative publication on volumes without exclusive rename
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Darwin
import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
import Synchronization
import XCTest
@testable import LungfishCLI

final class ImportCzIdFallbackLockTests: XCTestCase {
    private struct Case: Sendable {
        let project: URL
        let source: URL
        let folder: URL
        let lock: URL
        let bundle: URL

        init(_ root: URL) throws {
            project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
            source = root.appendingPathComponent("input.tsv")
            folder = project.appendingPathComponent("Classifications", isDirectory: true)
            lock = folder.appendingPathComponent(".cz-id-Held-Sample.lock", isDirectory: true)
            bundle = folder.appendingPathComponent("Held-Sample.lungfishtax", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let text = "tax_id\tname\trank\tnt_count\n1\troot\troot\t7\n900000001\tFixture\tspecies\t7\n"
            try Data(text.utf8).write(to: source, options: .withoutOverwriting)
        }

        func run(_ sample: String = "Held Sample", json: Bool = false) async throws {
            let command = try ImportCommand.CzIdSubcommand.parse([
                source.path, "--project", project.path, "--sample-name", sample,
            ] + (json ? ["--format", "json"] : ["--quiet"]))
            try await command.run()
        }

        func entries() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { !$0.hasPrefix("._") }.sorted()
        }
    }

    private final class Trace: Sendable {
        let locks = Mutex<[FileSystemObjectIdentity]>([])
        let cancelled = Mutex(false)

        func observe(_ lock: URL) {
            guard let identity = try? FileSystemObjectIdentity.noFollow(lock) else {
                return XCTFail("No lock during fallback")
            }
            locks.withLock { $0.append(identity) }
        }
    }

    func testExistingFallbackLockSurvivesAndReleaseAllowsRetry() async throws {
        let root = try TestTempDirectory.make(prefix: "czid-lock").standardizedFileURL
        defer { TestTempDirectory.cleanup(root) }
        let test = try Case(root)
        let fm = FileManager.default
        try fm.createDirectory(at: test.lock, withIntermediateDirectories: false)
        let owner = try FileSystemObjectIdentity.noFollow(test.lock)
        let capture = try ImportStreamCapture.Scratch()
        defer { capture.remove() }
        let message = "A CZ-ID import lock already exists for this sample. "
            + "Wait for other imports to finish, then retry. "
            + "If the lock persists, keep this project intact and import into a new project."
        try await PortableRename.simulatingUnsupportedFlags {
            let quiet = try await ImportStreamCapture.capture(in: capture) { try await test.run() }
            XCTAssertEqual((quiet.thrown as? ExitCode)?.rawValue, 4)
            XCTAssertTrue(quiet.standardOutput.isEmpty)
            XCTAssertEqual(quiet.standardError, ["Error: \(message)"])
            XCTAssertEqual(try FileSystemObjectIdentity.noFollow(test.lock), owner)

            let json = try await ImportStreamCapture.capture(in: capture) { try await test.run(json: true) }
            XCTAssertEqual((json.thrown as? ExitCode)?.rawValue, 4)
            XCTAssertTrue(json.standardError.isEmpty)
            let rows = try json.standardOutput.map { line in
                try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            }
            XCTAssertTrue(rows.allSatisfy { $0["schemaVersion"] as? Int == 2 })
            let events = try rows.map { try XCTUnwrap($0["event"] as? String) }
            XCTAssertEqual(events.first, "start")
            XCTAssertEqual(events.last, "failed")
            XCTAssertTrue(events.dropFirst().dropLast().allSatisfy { $0 == "progress" || $0 == "log" })
            XCTAssertEqual(rows.last?["error"] as? String, message)
            XCTAssertEqual(try test.entries(), [test.lock.lastPathComponent])
            XCTAssertTrue(PortableRename.recoverInterruptedSwaps(underProject: test.project).isEmpty)
            try await test.run("Other")
        }
        XCTAssertEqual(try test.entries(), [test.lock.lastPathComponent, "Other.lungfishtax"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: test.lock.path), [])
        guard try FileSystemObjectIdentity.noFollow(test.lock) == owner else {
            return XCTFail("The import replaced another publisher's lock")
        }
        // Only the simulated owner releases its own empty lock.
        try fm.moveItem(at: test.lock, to: root.appendingPathComponent("released", isDirectory: true))

        let trace = Trace()
        let normal = PortableRename.Operations.unsupportedFlags
        var observed = normal
        observed.createDirectoryReservation = { parent, leaf, mode in
            if String(cString: leaf) == test.bundle.lastPathComponent { trace.observe(test.lock) }
            return normal.createDirectoryReservation(parent, leaf, mode)
        }
        observed.ordinaryRename = { parent, leaf, destination, name in
            if String(cString: name) == test.bundle.lastPathComponent { trace.observe(test.lock) }
            return normal.ordinaryRename(parent, leaf, destination, name)
        }
        try await PortableRename.$overrideOperations.withValue(observed) { try await test.run() }
        let held = trace.locks.withLock { $0 }
        XCTAssertEqual(held.count, 2)
        XCTAssertEqual(held.first, held.last)
        XCTAssertEqual(try test.entries(), ["Held-Sample.lungfishtax", "Other.lungfishtax"])
        let saved = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: test.bundle))
        XCTAssertEqual(saved.status, .completed)
    }

    func testReservationPermissionFailureDoesNotBlameAnExistingLock() async throws {
        let root = try TestTempDirectory.make(prefix: "czid-denied").standardizedFileURL
        defer { TestTempDirectory.cleanup(root) }
        let test = try Case(root)
        let capture = try ImportStreamCapture.Scratch()
        defer { capture.remove() }
        let normal = PortableRename.Operations.unsupportedFlags
        let trace = Trace()
        var denied = normal
        denied.createDirectoryReservation = { parent, name, mode in
            if String(cString: name) == test.bundle.lastPathComponent {
                trace.observe(test.lock)
                errno = EACCES
                return -1
            }
            return normal.createDirectoryReservation(parent, name, mode)
        }
        let output = try await PortableRename.$overrideOperations.withValue(denied) {
            try await ImportStreamCapture.capture(in: capture) { try await test.run() }
        }
        XCTAssertEqual(trace.locks.withLock { $0.count }, 1)
        XCTAssertEqual((output.thrown as? ExitCode)?.rawValue, 4)
        XCTAssertEqual(output.standardError, [
            "Error: Could not publish the CZ-ID result. Check the Classifications folder and its permissions.",
        ])
        XCTAssertEqual(try test.entries(), [])
    }

    func testCancellationBeforeFallbackReservationLeavesNameAvailable() async throws {
        let root = try TestTempDirectory.make(prefix: "czid-cancel-lock").standardizedFileURL
        defer { TestTempDirectory.cleanup(root) }
        let test = try Case(root)
        let normal = PortableRename.Operations.unsupportedFlags
        let trace = Trace()
        var interrupted = normal
        interrupted.nativeRename = { parent, leaf, destination, name, flags in
            if flags == UInt32(RENAME_EXCL) && String(cString: name) == test.bundle.lastPathComponent {
                withUnsafeCurrentTask { $0?.cancel() }
                trace.cancelled.withLock { $0 = Task.isCancelled }
            }
            // Preserve the real simulated ENOTSUP, including errno.
            return normal.nativeRename(parent, leaf, destination, name, flags)
        }
        interrupted.createDirectoryReservation = { parent, leaf, mode in
            if String(cString: leaf) == test.bundle.lastPathComponent {
                XCTFail("Reserved a public name after cancellation")
            }
            return normal.createDirectoryReservation(parent, leaf, mode)
        }
        do {
            try await PortableRename.$overrideOperations.withValue(interrupted) { try await test.run() }
            XCTFail("Expected cancellation before reservation")
        } catch let code as ExitCode {
            XCTAssertEqual(code.rawValue, 125)
        }
        XCTAssertTrue(trace.cancelled.withLock { $0 })
        XCTAssertFalse(Task.isCancelled)
        XCTAssertEqual(try test.entries(), [])
        let prior = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: test.project))
        XCTAssertEqual(prior.status, .cancelled)
        XCTAssertEqual(prior.exitStatus, 125)
        try await PortableRename.simulatingUnsupportedFlags { try await test.run() }
        XCTAssertEqual(try test.entries(), [test.bundle.lastPathComponent])
        let saved = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: test.bundle))
        XCTAssertEqual(saved.status, .completed)
        XCTAssertNotEqual(saved.id, prior.id)
        XCTAssertEqual(try ProvenanceEnvelopeReader.loadCanonical(from: test.project)?.id, prior.id)
    }
}
