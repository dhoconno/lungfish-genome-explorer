// InspectorResultRouteClearTests+MappingState.swift - A result route takes a mapping result's Summary out
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// INSPECTOR-MAPPING-STATE-STAYS. A result route's start took the bundle's rows out and left the mapping result's
// document state, so a classifier result opened after a mapping result still read `mapping` with the block that says
// to see the viewer in its Summary (declared leak NET-INSPECTOR-DOCUMENT-STAYS in ViewSwitchDeclaredLeaks+MappingResult).

import XCTest
@testable import LungfishApp

extension InspectorResultRouteClearTests {
    func testAResultRouteAfterAMappingResultShowsNoMappingSummary() {
        for route in ["no details", "details"] {
            let inspector = InspectorViewController()
            _ = inspector.view
            inspector.updateMappingDocument(MappingDocumentState(
                title: "reads-mapped", subtitle: nil, summary: nil, sourceData: [], contextRows: [], artifactRows: []))
            XCTAssertNotNil(inspector.viewModel.documentSectionViewModel.mappingDocument, "the mapping route sets it")

            if route == "details" {
                inspector.updateBatchOperationDetails(tool: "TaxTriage", parameters: [:], timestamp: nil, sourceSamples: [])
            } else {
                inspector.clearBatchOperationDetails()
            }

            let summary = inspector.viewModel.documentSectionViewModel
            XCTAssertNil(summary.mappingDocument, "a result route with \(route) keeps the mapping result's Summary")
            XCTAssertFalse(summary.hasAnyContent, "a result route with \(route) shows the mapping result's viewer block")
        }
    }
}
