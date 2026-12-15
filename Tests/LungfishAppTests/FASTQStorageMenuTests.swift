// FASTQStorageMenuTests.swift - Which rows offer Save Independent Copy and Materialize in Place, and what the Inspector says
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishApp

@MainActor
final class FASTQStorageMenuTests: XCTestCase {
    private func manifest(
        _ payload: FASTQDerivativePayload, root: String = "@/run.lungfishfastq", state: MaterializationState? = nil
    ) -> FASTQDerivedBundleManifest {
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "cutadapt")
        return FASTQDerivedBundleManifest(
            name: "barcode01", parentBundleRelativePath: root, rootBundleRelativePath: root, rootFASTQFilename: "reads.fastq",
            payload: payload, lineage: [operation], operation: operation, cachedStatistics: .empty, pairingMode: .singleEnd,
            materializationState: state
        )
    }

    private static let virtual = FASTQDerivativePayload.demuxedVirtual(
        barcodeID: "barcode01", readIDListFilename: "read-ids.txt", previewFilename: "preview.fastq"
    )

    private func item(_ type: SidebarItemType = .fastqBundle) -> SidebarItem {
        SidebarItem(title: "barcode01", type: type, url: URL(fileURLWithPath: "/tmp/barcode01.lungfishfastq"))
    }

    private func actions(_ items: [SidebarItem], _ manifest: FASTQDerivedBundleManifest?) -> [SidebarItemAction] {
        SidebarViewController.independentCopyActions(for: items, readManifest: { _ in manifest })
    }

    // MARK: - The menu

    func testAVirtualBundleOffersBothCommands() {
        XCTAssertEqual(actions([item()], manifest(Self.virtual)), [.saveIndependentCopy, .materializeInPlace])
        XCTAssertEqual(actions([item()], manifest(.subset(readIDListFilename: "ids.txt"))), [.saveIndependentCopy, .materializeInPlace])
        XCTAssertEqual(actions([item()], manifest(.trim(trimPositionFilename: "t.tsv"))), [.saveIndependentCopy, .materializeInPlace])
    }

    func testAStaleMaterializingStateStillOffersMaterializeInPlace() {
        XCTAssertEqual(actions([item()], manifest(Self.virtual, state: .materializing(taskID: UUID()))),
                       [.saveIndependentCopy, .materializeInPlace], "a crashed run reads as virtual")
    }

    func testABundleThatHoldsItsReadsOffersOnlyTheCopy() {
        XCTAssertEqual(actions([item()], manifest(.full(fastqFilename: "reads.fastq"))), [.saveIndependentCopy])
        XCTAssertEqual(actions([item()], manifest(.fullPaired(r1Filename: "R1.fastq", r2Filename: "R2.fastq"))), [.saveIndependentCopy])
        XCTAssertEqual(actions([item()], manifest(.fullFASTA(fastaFilename: "reads.fasta"))), [.saveIndependentCopy])
    }

    func testAGroupOfBarcodesOffersNeither() {
        XCTAssertEqual(actions([item()], manifest(.demuxGroup(barcodeCount: 12))), [])
    }

    func testOtherRowsAndSelectionsOfSeveralOfferNeither() {
        XCTAssertEqual(actions([item()], nil), [], "an imported bundle has no derived manifest")
        XCTAssertEqual(actions([item(.referenceBundle)], manifest(Self.virtual)), [])
        XCTAssertEqual(actions([item(), item()], manifest(Self.virtual)), [])
        XCTAssertEqual(actions([], manifest(Self.virtual)), [])
    }

    func testTheTitlesAreTitleCaseAndTheCopyTakesAnEllipsis() {
        XCTAssertEqual(SidebarItemAction.saveIndependentCopy.title, "Save Independent Copy\u{2026}")
        XCTAssertEqual(SidebarItemAction.materializeInPlace.title, "Materialize in Place")
        for action in [SidebarItemAction.saveIndependentCopy, .materializeInPlace] {
            XCTAssertEqual(SidebarItemAction.command(for: action.menuSelector), action)
        }
    }

    // MARK: - The Inspector rows

    private func row(_ label: String, _ value: String) -> FASTQStorageInspectorRows.Row {
        FASTQStorageInspectorRows.Row(label: label, value: value)
    }

    func testAVirtualBundleSaysWhichSampleItUsesReadsFrom() {
        XCTAssertEqual(FASTQStorageInspectorRows.row(for: manifest(Self.virtual)), row("Reads from", "run"))
        XCTAssertEqual(FASTQStorageInspectorRows.row(for: manifest(Self.virtual, root: "../../sample1.lungfishfastq")),
                       row("Reads from", "sample1"), "an older path names the root the same way")
        XCTAssertEqual(FASTQStorageInspectorRows.row(for: manifest(Self.virtual, state: .materializing(taskID: UUID()))),
                       row("Reads from", "run"), "a crashed run reads as virtual")
    }

    func testABundleThatHoldsItsReadsSaysSo() {
        XCTAssertEqual(FASTQStorageInspectorRows.row(for: manifest(.full(fastqFilename: "reads.fastq"), root: ".")),
                       row("Reads", "Stored here"))
        XCTAssertEqual(FASTQStorageInspectorRows.row(for: manifest(.fullPaired(r1Filename: "R1.fastq", r2Filename: "R2.fastq"), root: ".")),
                       row("Reads", "Stored here"))
    }

    func testAGroupOfBarcodesShowsNoRow() {
        XCTAssertNil(FASTQStorageInspectorRows.row(for: manifest(.demuxGroup(barcodeCount: 12))))
    }
}
