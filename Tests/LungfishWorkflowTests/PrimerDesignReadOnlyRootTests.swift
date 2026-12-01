import Foundation
import XCTest
@testable import LungfishWorkflow

/// PRIMER-DESIGN-READONLY-CONDA-ROOT. The run lease sat inside the conda root, so a design could not run from a
/// read-only shared root, which is the one place a tool that is already installed can still run from.
final class PrimerDesignReadOnlyRootTests: XCTestCase {
    private func folders() throws -> (root: URL, fallback: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("lease-root-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("shared-root", isDirectory: true)
        let fallback = base.appendingPathComponent("account-storage", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: base)
        }
        return (root, fallback)
    }

    private func locks(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(".environment-mutation-locks").path)
    }

    func testAReadOnlyCondaRootStillGivesTheRunItsLeaseInTheWritableFallback() async throws {
        let (root, fallback) = try folders()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        let lease = try await PrimerDesignManagedRuntime.acquireRunLease(
            root: root, leaseFallback: fallback, environment: "primalscheme3", progress: nil)
        lease.release()
        XCTAssertFalse(locks(in: root), "nothing is written into the read-only root")
        XCTAssertTrue(locks(in: fallback))
    }

    func testAWritableCondaRootKeepsTheLeaseBesideTheInstallersLock() async throws {
        let (root, fallback) = try folders()
        let lease = try await PrimerDesignManagedRuntime.acquireRunLease(
            root: root, leaseFallback: fallback, environment: "primalscheme3", progress: nil)
        lease.release()
        XCTAssertTrue(locks(in: root), "an installer and a run must still meet on one lock")
        XCTAssertFalse(locks(in: fallback))
    }
}
