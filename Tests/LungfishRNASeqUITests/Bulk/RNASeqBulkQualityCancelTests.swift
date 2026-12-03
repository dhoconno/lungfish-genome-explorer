// RNASeqBulkQualityCancelTests.swift - The bulk view stops a quality pass that it no longer shows (RNASEQ-BULK-QUALITY-PASS-NO-CANCEL)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A pass reads the result again off the main actor and holds a copy of it. A second show and the end of the model's life
// both tell the running pass to stop, and the pass looks at that between its steps. The pass of these tests waits on a
// semaphore that the test lets go, so no test waits on the clock for a pass, and the waits that remain poll through
// `waitUntil` on a named budget.

import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqBulkQualityCancelTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-bulk-cancel") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// A quality read that a test holds until it lets go, and that notes whether its task was told to stop by then.
    private final class HeldPass: @unchecked Sendable {
        private let gate = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var started = false
        private var finished = false
        private var toldToStop = false

        var hasStarted: Bool { lock.withLock { started } }
        var hasFinished: Bool { lock.withLock { finished } }
        var wasToldToStop: Bool { lock.withLock { toldToStop } }

        func read(_ bundleURL: URL) -> RNASeqBulkQualityState {
            lock.withLock { started = true }
            gate.wait()
            lock.withLock {
                toldToStop = Task.isCancelled
                finished = true
            }
            return .loading
        }

        func letGo() { gate.signal() }
    }

    @MainActor
    private func shownResult() throws -> (result: RNASeqResult, url: URL) {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        guard case .loaded(let result) = RNASeqResultSurface.read(url) else {
            throw NSError(domain: "RNASeqBulkQualityCancelTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "the fixture did not load"])
        }
        return (result, url)
    }

    /// Quick clicks through large results piled up passes, since a show only cancelled the task that waited for the pass.
    @MainActor
    func testASecondShowTellsTheFirstPassToStop() async throws {
        let (result, url) = try shownResult()
        let held = HeldPass()
        let model = RNASeqBulkModel()
        model.qualityReader = { held.read($0) }
        model.show(result: result, bundleURL: url)
        let started = await waitUntil(budget: .lookup) { held.hasStarted }
        XCTAssertTrue(started, "the first pass never started")

        model.qualityReader = { RNASeqBulkModel.readQuality($0) }
        model.show(result: result, bundleURL: url)
        held.letGo()
        let finished = await waitUntil(budget: .lookup) { held.hasFinished }
        XCTAssertTrue(finished, "the first pass never ended")
        XCTAssertTrue(held.wasToldToStop, "the second show left the first pass to run to its end")

        await model.qualityRead()
        guard case .loaded(let quality) = model.quality else { return XCTFail("the second pass gave \(model.quality)") }
        XCTAssertEqual(quality.samples.rows.map { $0[0] }, ["S1", "S2", "S3"], "the numbers shown are the second pass's")
    }

    /// The person left, so nothing waits for the pass, and a model that is gone leaves no pass running.
    @MainActor
    func testTheEndOfTheModelsLifeTellsThePassToStop() async throws {
        let (result, url) = try shownResult()
        let held = HeldPass()
        var model: RNASeqBulkModel? = RNASeqBulkModel()
        model?.qualityReader = { held.read($0) }
        model?.show(result: result, bundleURL: url)
        let started = await waitUntil(budget: .lookup) { held.hasStarted }
        XCTAssertTrue(started, "the pass never started")

        model = nil
        held.letGo()
        let finished = await waitUntil(budget: .lookup) { held.hasFinished }
        XCTAssertTrue(finished, "the pass never ended")
        XCTAssertTrue(held.wasToldToStop, "the pass of a model that was released was left to run to its end")
    }

    /// The pass looks at the cancel between its steps, as `rnaseq quality` runs them, and returns no numbers when it was told
    /// to stop.
    func testAPassThatWasToldToStopReadsNoNumbers() async throws {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        let outcome = await Task.detached { () -> RNASeqBulkQualityState in
            withUnsafeCurrentTask { $0?.cancel() }
            return RNASeqBulkModel.readQuality(url)
        }.value
        guard case .loading = outcome else { return XCTFail("a pass that was told to stop went on to read its numbers") }
    }
}
