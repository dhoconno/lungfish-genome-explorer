// AssemblySheetPickRunTriggerTests.swift - A pick in the Assembly dialog never starts a run
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X10-5 (ASSEMBLY-SHEET-PICK-MAY-START-RUN). The Assembly sheet runs `performRun()` on any change of
// `embeddedRunTrigger`. A Run click raises the trigger, and the dialog used to set it back to 0 on every later pick of a tool or
// category. After a Run click that left the dialog open (a request the sheet could not build, or a lock that refused it) the
// next pick, the sheet's own picker included, changed the trigger again and the sheet ran with no click.

import XCTest
@testable import LungfishApp

@MainActor
final class AssemblySheetPickRunTriggerTests: XCTestCase {
    /// An Assembly dialog on a spades pick, after one Run click that left the dialog open.
    private func makeStateAfterARunClick() -> (state: FASTQOperationDialogState, triggerAfterTheClick: Int) {
        let state = FASTQOperationDialogState(
            initialCategory: .assembly,
            selectedInputURLs: [URL(fileURLWithPath: "/tmp/sample.lungfishfastq")]
        )
        state.selectTool(.spades)
        state.prepareForRun()
        return (state, state.embeddedRunTrigger)
    }

    func testARunClickRaisesTheTriggerByOne() {
        let (state, triggerAfterTheClick) = makeStateAfterARunClick()
        XCTAssertEqual(triggerAfterTheClick, 1, "the Run click is the one change of the trigger that starts a run")
        XCTAssertEqual(state.selectedToolID, .spades)
    }

    /// The route of the sheet's own picker: `onToolChange` calls `assemblyToolPicked`, and the sheet is not rebuilt, so it still
    /// watches the trigger.
    func testAPickInTheSheetAfterARunClickLeavesTheTriggerWhereTheClickPutIt() {
        let (state, triggerAfterTheClick) = makeStateAfterARunClick()

        state.assemblyToolPicked(.megahit)

        XCTAssertEqual(state.selectedToolID, .megahit)
        XCTAssertEqual(
            state.embeddedRunTrigger, triggerAfterTheClick,
            "a pick in the sheet moved the run trigger, and the sheet runs on any change of it"
        )
    }

    func testAPickInTheListAfterARunClickLeavesTheTriggerWhereTheClickPutIt() {
        let (state, triggerAfterTheClick) = makeStateAfterARunClick()

        state.selectTool(.skesa)

        XCTAssertEqual(state.selectedToolID, .skesa)
        XCTAssertEqual(
            state.embeddedRunTrigger, triggerAfterTheClick,
            "a pick in the list moved the run trigger, and a sheet that is still on screen runs on any change of it"
        )
    }

    func testAPickOfACategoryAfterARunClickLeavesTheTriggerWhereTheClickPutIt() {
        let (state, triggerAfterTheClick) = makeStateAfterARunClick()

        state.selectCategory(.assembly)
        XCTAssertEqual(
            state.embeddedRunTrigger, triggerAfterTheClick,
            "a second click on the category the dialog is on moved the run trigger"
        )

        state.selectCategory(.mapping)
        XCTAssertEqual(
            state.embeddedRunTrigger, triggerAfterTheClick,
            "a click on another category moved the run trigger"
        )
    }

    /// A second Run click still starts a run: the trigger rises again.
    func testASecondRunClickRaisesTheTriggerAgain() {
        let (state, triggerAfterTheClick) = makeStateAfterARunClick()

        state.assemblyToolPicked(.megahit)
        state.prepareForRun()

        XCTAssertEqual(state.embeddedRunTrigger, triggerAfterTheClick + 1)
    }
}
