// SPDX-License-Identifier: MIT

import Foundation
@testable import LungfishPangenomeUI
import Testing

struct GBZLocalSharingViewTests {
    private static let example = GBZSharingDisplay(
        range: 9...83, groups: [["Atlas#0", "Birch#0"], ["Birch#1"]], missing: ["Cedar#0"], panelSize: 4
    )

    @Test func selectedBinProvidesTheInitialWidth() {
        #expect(GBZSharingDisplay.defaultWidth(25_000) == 25_000)
        #expect(GBZSharingDisplay.defaultWidth(100_000) == 100_000)
        #expect(GBZSharingDisplay.defaultWidth(0) == 25_000)
        #expect(GBZSharingDisplay.defaultWidth(7_000) == 25_000)
    }

    @Test func actualRangeAndDenominatorIncludeSingletonsAndUnresolvedCopies() {
        let report = Self.example
        #expect(report.interval == "Bases 9–83")
        #expect(report.compared == "Compared 3 of 4 chromosome copies")
        #expect(report.groupTitle(0) == "Group 1 · 2 copies")
        #expect(report.groupTitle(1) == "Group 2 · 1 copy")
        #expect(report.missing == ["Cedar#0"])
        #expect(GBZSharingDisplay.spoken("Atlas#0") == "Atlas, copy 0")
        #expect(GBZSharingDisplay.spoken("sample#with#hash#2") == "sample#with#hash, copy 2")
    }

    @Test func noCallsStaySeparateFromTheComparison() {
        let report = GBZSharingDisplay(range: 11...11, groups: [], missing: ["Atlas#0"], panelSize: 1)
        #expect(report.compared == "Compared 0 of 1 chromosome copy")
        #expect(report.interval == "Base 11")
        #expect(report.groups.isEmpty)
    }

    @MainActor @Test func onlyAnExplicitCurrentRequestCanPublish() async throws {
        let session = GBZSharingSession()
        #expect(session.pending == nil)
        session.start()
        let old = try #require(session.pending)
        session.cancel()
        session.start()
        let new = try #require(session.pending)
        await session.check(old) { Self.example }
        #expect(session.pending == new)
        #expect(session.result == nil)
        await session.check(new) { Self.example }
        #expect(session.result == Self.example)
        #expect(session.pending == nil)
        session.cancel()
        #expect(session.result == nil)
    }

    @MainActor @Test func aRunningComparisonCannotPublishAfterAnotherStarts() async throws {
        let session = GBZSharingSession()
        let (signal, ready) = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        session.start()
        let old = try #require(session.pending)
        let checking = Task {
            await session.check(old) {
                ready.yield(())
                ready.finish()
                _ = gate.wait(timeout: .now() + 5)
                #expect(Task.isCancelled)
                return Self.example
            }
        }
        for await _ in signal { break }
        session.start()
        let current = try #require(session.pending)
        gate.signal()
        await checking.value
        #expect(session.pending == current)
        #expect(session.result == nil)
        #expect(session.failure == nil)
    }

    @MainActor @Test func localizedFailureAndCancellationDoNotLeaveAnOldResult() async throws {
        struct Unavailable: LocalizedError {
            var errorDescription: String? { "Choose another interval." }
        }
        let session = GBZSharingSession()
        session.start()
        let start = try #require(session.pending)
        await session.check(start) { Self.example }
        session.start()
        #expect(session.result == nil)
        let failed = try #require(session.pending)
        await session.check(failed) { throw Unavailable() }
        #expect(session.failure == "Choose another interval.")
        session.start()
        let cancelled = try #require(session.pending)
        await session.check(cancelled) { throw CancellationError() }
        #expect(session.pending == nil)
        #expect(session.result == nil)
        #expect(session.failure == nil)
    }
}
