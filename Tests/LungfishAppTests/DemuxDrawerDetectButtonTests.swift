// DemuxDrawerDetectButtonTests.swift - The Demux tab offers Detect for a dual-index Illumina kit
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2, lane X7-1, row DEMUX-DETECT-HIDDEN-DUAL-INDEX. Choosing a fixed or combinatorial dual-index kit,
// such as TruSeq HT Dual Index, sets the step's symmetry to Asymmetric, and the tab hid Detect whenever the step was
// asymmetric. The hide dates from the exact demultiplexer of the asymmetric PacBio kits. Detect counts an Illumina or
// Element kit from the index in the read names, dual-index kits included, and `lungfish-cli fastq scout --kit
// truseq-ht-dual` does it, so the count was unreachable in the app for the commonest Illumina layout. A kit that
// Detect searches by its bases stays hidden when asymmetric.

import AppKit
import XCTest
import LungfishIO
@testable import LungfishApp

@MainActor
final class DemuxDrawerDetectButtonTests: XCTestCase {
    /// The drawer alone in a window, on the Demux tab. It names a dataset that is never read.
    private func hostedDemuxDrawer() -> FASTQMetadataDrawerView {
        let drawer = FASTQMetadataDrawerView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1237, height: 420), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = drawer
        drawer.configure(
            fastqURL: FileManager.default.temporaryDirectory.appendingPathComponent("x7-1-detect-never-read.fastq"),
            metadata: FASTQDemultiplexMetadata(sampleAssignments: [
                FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: "Saved name", forwardBarcodeID: "bc01"),
            ])
        )
        window.makeKeyAndOrderFront(nil)
        drawer.selectDemuxTab()
        drawer.layoutSubtreeIfNeeded()
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
        }
        return drawer
    }

    private static func views(in view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { views(in: $0) }
    }

    private func control<T: NSView>(_ type: T.Type, labelled label: String, in drawer: NSView) throws -> T {
        try XCTUnwrap(
            Self.views(in: drawer).compactMap { $0 as? T }.first { $0.accessibilityLabel() == label },
            "the Demux tab has no \(label) control"
        )
    }

    /// Picks the kit in the Kit list, as a person does, so the drawer sets the step's symmetry from the kit's pairing.
    private func choose(kit id: String, in drawer: FASTQMetadataDrawerView) throws {
        let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: id), "no built-in kit \(id)")
        let popup = try control(NSPopUpButton.self, labelled: "Step barcode kit", in: drawer)
        popup.selectItem(withTitle: kit.displayName)
        XCTAssertEqual(popup.titleOfSelectedItem, kit.displayName, "the Kit list has no \(kit.displayName)")
        popup.sendAction(popup.action, to: popup.target)
    }

    /// Detect shows for the dual-index Illumina kits, whose count reads the index in the read names. A one-index kit
    /// shows it first, so the check below can tell a hidden button from a scene where nothing shows.
    func testDetectShowsForTheDualIndexIlluminaKits() throws {
        let drawer = hostedDemuxDrawer()
        let detect = try control(NSButton.self, labelled: "Detect barcode matches", in: drawer)
        try choose(kit: "truseq-single-a", in: drawer)
        XCTAssertFalse(detect.isHiddenOrHasHiddenAncestor, "Precondition: Detect shows for a one-index kit")

        for id in ["truseq-ht-dual", "nextera-xt-v2"] {
            let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: id))
            XCTAssertTrue(kit.pairingMode == .fixedDual || kit.pairingMode == .combinatorialDual,
                          "Precondition: \(id) is a dual-index kit, so the step turns asymmetric")
            try choose(kit: id, in: drawer)
            XCTAssertFalse(detect.isHiddenOrHasHiddenAncestor,
                           "Detect is hidden for \(kit.displayName), whose count reads the index in the read names")
        }
    }

    /// A kit that Detect searches by its bases keeps no Detect in an asymmetric step, since the run of such a step is the
    /// exact demultiplexer, which Detect does not mirror.
    func testDetectStaysHiddenForAnAsymmetricBaseSearchKit() throws {
        let drawer = hostedDemuxDrawer()
        let detect = try control(NSButton.self, labelled: "Detect barcode matches", in: drawer)
        try choose(kit: "truseq-single-a", in: drawer)
        XCTAssertFalse(detect.isHiddenOrHasHiddenAncestor, "Precondition: Detect shows for a one-index kit")

        for id in ["pacbio-sequel-16-v3", "pacbio-sequel-96-v2", "pacbio-sequel-384-v1"] {
            let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: id))
            XCTAssertTrue(kit.pairingMode == .fixedDual || kit.pairingMode == .combinatorialDual,
                          "Precondition: \(id) is a dual-index kit, so the step turns asymmetric")
            try choose(kit: id, in: drawer)
            XCTAssertTrue(detect.isHiddenOrHasHiddenAncestor, "Detect shows for \(kit.displayName), which it searches by its bases")
        }
    }
}
