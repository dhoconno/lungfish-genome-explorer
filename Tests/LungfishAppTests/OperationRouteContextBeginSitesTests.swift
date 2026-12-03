// OperationRouteContextBeginSitesTests.swift - Operations begun from a project window carry that window's project
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GitHub issue 37, lane GH37-1 row GH37-ROUTE-SITES. Each project window has its own Operations panel, and a row
// with no route context lists in every panel. These tests hand each begin helper a project's context with a
// recording reporter, and read it back on the recorded row: the eight BLAST launches (BLAST rows run for minutes
// at NCBI, so they are the rows a person most often sees in the wrong window), an AppDelegate menu export and a
// UI-module export. The helpers' own begin calls are held at zero unrouted calls by the unrouted-operation-begin
// ratchet. No network, no tool run.

import XCTest
@testable import LungfishApp
@testable import LungfishCLI
import LungfishCore
import LungfishKit
import LungfishKitTestSupport
import LungfishWorkflow
@testable import LungfishNvdUI

@MainActor
final class OperationRouteContextBeginSitesTests: XCTestCase {
    private let project = URL(fileURLWithPath: "/tmp/gh37/Project A.lungfish", isDirectory: true)
    private let scopeID = UUID()

    private var context: OperationRouteContext {
        OperationRouteContext(projectURL: project, windowStateScopeID: scopeID)
    }

    private let exportInvocation = FASTQReadsExport.invocation(
        bundleURL: URL(fileURLWithPath: "/tmp/gh37/Project A.lungfish/Sample.lungfishfastq"),
        outputURL: URL(fileURLWithPath: "/tmp/gh37/out.fastq.gz"),
        isDerived: false,
        force: true
    )

    func testEveryBlastLaunchBeginsItsRowWithTheProjectsContext() throws {
        let launches: [(String, (RecordingOperationReporter, OperationRouteContext) -> Void)] = [
            ("Assembly", { reporter, context in
                _ = ViewerViewController.beginAssemblyContigBlastVerificationOperation(
                    sourceLabel: "contig 1", routeContext: context, reporter: reporter
                ) { _ in }
            }),
            ("EsViritu", { reporter, context in
                _ = ViewerViewController.beginEsVirituBlastVerificationOperation(
                    taxonName: "Influenza A", routeContext: context, reporter: reporter
                ) { _ in }
            }),
            ("NAO-MGS", { reporter, context in
                _ = ViewerViewController.beginNaoMgsBlastVerificationOperation(
                    taxonName: "Influenza A", taxId: 11320, routeContext: context, reporter: reporter
                ) { _ in }
            }),
            ("NVD", { reporter, context in
                _ = ViewerViewController.beginNvdBlastVerificationOperation(
                    contigName: "NODE_1", classificationName: "Influenza A", taxId: 11320, cliCommand: "lungfish-cli blast submit",
                    routeContext: context, reporter: reporter
                ) { _ in }
            }),
            ("Generic", { reporter, context in
                _ = ViewerViewController.beginGenericBlastVerificationOperation(
                    sourceLabel: "3 sequences", routeContext: context, reporter: reporter
                ) { _ in }
            }),
            ("TaxTriage", { reporter, context in
                _ = ViewerViewController.beginTaxTriageBlastVerificationOperation(
                    taxonName: "Influenza A", routeContext: context, reporter: reporter
                ) { _ in }
            }),
            ("Kraken2", { reporter, context in
                _ = ViewerViewController.beginKraken2BlastVerificationOperation(
                    taxonName: "Riboviria", cliCommand: nil, routeContext: context, reporter: reporter
                ) { _ in }
            }),
            ("12S", { reporter, context in
                _ = ViewerViewController.beginTwelveSUnresolvedBlastOperation(
                    cliArguments: ["lungfish-cli", "fastq", "12s-export-unresolved", "--bundle", "x"],
                    routeContext: context, reporter: reporter
                ) { _ in }
            }),
        ]
        for (name, begin) in launches {
            let reporter = RecordingOperationReporter()
            begin(reporter, context)
            XCTAssertEqual(reporter.items.count, 1, "\(name) began no row")
            XCTAssertEqual(reporter.items.first?.operationType, .blastVerification, "\(name) is not a BLAST row")
            XCTAssertEqual(
                reporter.items.first?.routeContext?.projectURL, project.standardizedFileURL,
                "the \(name) BLAST row names no project, so it lists in every project's Operations panel"
            )
            XCTAssertEqual(reporter.items.first?.routeContext?.windowStateScopeID, scopeID, "\(name) lost the window")
        }
    }

    func testAnAppDelegateMenuExportBeginsItsRowWithTheProjectsContext() async throws {
        let reporter = RecordingOperationReporter()
        let begun = try XCTUnwrap(AppDelegate.beginFASTQBundleExportOperation(
            invocation: exportInvocation,
            runner: CLIViewerExportRunner(cliURLOverride: URL(fileURLWithPath: "/usr/bin/true")),
            routeContext: context,
            reporter: reporter
        ) { _ in })
        _ = await begun.task.value

        XCTAssertEqual(reporter.items.first?.routeContext, context, "the Export FASTQ row names no project")
    }

    func testAUIModuleExportBeginsItsRowWithTheProjectsContext() async throws {
        let reporter = RecordingOperationReporter()
        let begun = try XCTUnwrap(NvdResultViewController.beginNvdContigsExportOperation(
            invocation: exportInvocation,
            runner: CLIViewerExportRunner(cliURLOverride: URL(fileURLWithPath: "/usr/bin/true")),
            routeContext: context,
            reporter: reporter
        ) { _ in })
        _ = await begun.task.value

        XCTAssertEqual(reporter.items.first?.routeContext, context, "the NVD contigs export row names no project")
    }

    func testABeginWithNoContextStaysRouteless() async throws {
        let reporter = RecordingOperationReporter()
        _ = ViewerViewController.beginKraken2BlastVerificationOperation(
            taxonName: "Riboviria", cliCommand: nil, reporter: reporter
        ) { _ in }
        XCTAssertNil(reporter.items.first?.routeContext, "a caller that passes none still begins a row for every panel")
    }
}
