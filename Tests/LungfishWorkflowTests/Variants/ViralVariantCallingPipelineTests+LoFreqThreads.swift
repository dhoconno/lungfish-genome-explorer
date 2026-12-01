// ViralVariantCallingPipelineTests+LoFreqThreads.swift - A LoFreq run records the one thread it ran on
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// LOFREQ-SINGLE-THREAD (X5-4 row 5). `lofreq call` has no thread option, so a call runs on one core whatever the run's
// thread count says, while the caller settings of the record named that count. The caller settings now name the one
// thread. The calls are unchanged.

import XCTest
@testable import LungfishWorkflow

extension ViralVariantCallingPipelineTests {
    /// `makePipeline` asks for two threads. The stand-in LoFreq answers `call` only after `indelqual`, as the other
    /// LoFreq run tests of this class arrange it with `--call-indels`.
    func testALoFreqRunRecordsTheOneThreadItRanOnAndNotTheThreadsItWasAskedFor() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(caller: .lofreq, advancedArguments: ["--call-indels"], toolRunner: toolRunner)

        let result = try await pipeline.run()

        XCTAssertTrue(result.callerParametersJSON.contains("\"threads\":1"), result.callerParametersJSON)
        XCTAssertFalse(result.callerParametersJSON.contains("\"threads\":2"), result.callerParametersJSON)
        let callStep = try XCTUnwrap(result.provenanceSteps.first { $0.toolName == "lofreq" && $0.command.contains("call") })
        XCTAssertFalse(callStep.command.contains("--threads"), "the call is unchanged. \(callStep.command)")
        XCTAssertFalse(callStep.command.contains("--pp-threads"), "the call is unchanged. \(callStep.command)")
    }
}
