// SalmonIndexAdoptSafetyTests.swift - The adopt route syncs and locks as a build does (lane X3-7)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishWorkflow

/// Each full flush of a held stage, with whether the stage's `uses/` folder was there when it was issued.
private final class StageFlushes: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [(stage: String, usesThere: Bool)] = []

    func note(_ descriptor: Int32) {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return }
        let path = String(cString: buffer)
        // A held stage is `.salmon-<key folder>.creating-<UUID>`. The published folder has no leading dot.
        guard URL(fileURLWithPath: path).lastPathComponent.hasPrefix(".salmon-") else { return }
        let usesThere = FileManager.default.fileExists(atPath: path + "/\(SalmonIndexCache.usesFolderName)")
        lock.withLock { seen.append((path, usesThere)) }
    }

    var all: [(stage: String, usesThere: Bool)] { lock.withLock { seen } }
}

extension SalmonIndexCacheTests {
    // MARK: - RNASEQ-REFSET-STAGE-ROOT-NO-SYNC

    /// `ensure` syncs its stage after the stage's last entry is made, `uses/`, and before the rename publishes it, so a power
    /// cut cannot leave a published index with a missing entry. The adopt route writes the same stage and must do the same.
    /// The files' own `fsync` calls are raw, so the flush of the stage's volume is what a test can see. The hook says that the
    /// flush worked and issues none, since a full flush of a busy volume takes seconds and the test only reads the order.
    func testAnAdoptedIndexIsFlushedAfterItsUsesFolderIsMadeAndBeforeItIsPublished() async throws {
        let (archive, served, set) = try await servedArchive()
        let flushes = StageFlushes()
        let operations = DurableReplace.Operations(fullFlush: { descriptor in
            flushes.note(descriptor)
            return 0
        })
        let outcome = try await DurableReplace.$overrideOperations.withValue(operations) { try await adopt(archive, served) }

        XCTAssertFalse(outcome.reused)
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [outcome.url.lastPathComponent], "the index is published and no stage is left")
        XCTAssertGreaterThan(flushes.all.count, 0, "the stage was flushed while it was written")
        XCTAssertTrue(
            flushes.all.contains { $0.usesThere },
            "no flush of the stage came after its uses folder was made. The flushes were \(flushes.all.map { "uses there \($0.usesThere)" })")
    }

    // MARK: - SALMON-ADOPT-NO-KEY-LOCK

    /// A build takes the exclusive lock of its key and waits for a holder, so two builds of one key never run together. An adopt
    /// of the same key took none. The test holds the lock, starts an adopt and lets go once the adopt says that it waits.
    func testAnAdoptWaitsWhileTheKeyLockIsHeldAndAdoptsOnceItIsLetGo() async throws {
        let (archive, served, set) = try await servedArchive()
        let key = SalmonIndexKey(setID: set.manifest.id, salmonVersion: "2.11.0", k: 31, decoys: .genome)
        try startCapturingStandardError()
        defer { stopCapturingStandardError() }

        let unlock = try await cache().lockKey(key)
        let adopter = cache()
        let adopting = Task {
            try await adopter.adopt(archive: archive, served: served, argv: ["lungfish-cli", "rnaseq", "install-reference"])
        }
        let line = "Another Lungfish run is building the salmon index salmon-2.11.0-k31-genome-decoys of set \(set.manifest.id). "
            + "Waiting for it to finish, then using its index."
        // An adopt that ignores the lock publishes while it is held, which ends this wait too.
        _ = await waitUntil(budget: .standard) {
            self.capturedStandardError().contains(line) || (try? adopter.published(key)) != nil
        }
        let heard = capturedStandardError()
        let publishedWhileHeld = (try? adopter.published(key)) != nil
        unlock()
        let outcome = try await adopting.value

        XCTAssertTrue(heard.contains(line), "the adopt says that it waits. Standard error held \(heard)")
        XCTAssertFalse(publishedWhileHeld, "nothing is published while another run holds the key")
        XCTAssertFalse(outcome.reused, "the adopt publishes the index once the lock is let go")
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [outcome.url.lastPathComponent], "no stage and no lock file is left")
    }
}
