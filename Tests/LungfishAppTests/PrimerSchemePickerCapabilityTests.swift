// PrimerSchemePickerCapabilityTests.swift - The three primer scheme pickers ask PrimerSchemeCapabilities
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishIO
import LungfishWorkflow
@testable import LungfishApp

/// L7 SCHEME-PICKERS. The BAM primer trim picker and the Search & Subsetting picker (one SwiftUI view, `PrimerSchemePickerView`)
/// and the Import FASTQ sheet's popup list only the schemes their reader can use, with the upstream status in each item,
/// deprecated schemes last, and a "Why isn't my scheme listed?" line for the schemes left out. The pin of what each reader can
/// use is `Tests/Fixtures/primer-schemes/capabilities.tsv` (L6), which this suite reads and never changes.
@MainActor
final class PrimerSchemePickerCapabilityTests: XCTestCase {
    private static let builtIn = AmpliconPrimerSchemeResolver.builtInSchemes()
    private static let trimCaption = "Only schemes on one sequence, with a direction for every primer, are listed."

    private static var testsFolder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private static var fixtureScheme: URL {
        testsFolder.appendingPathComponent("Fixtures/primer-schemes/nc045512-only.lungfishprimers", isDirectory: true)
    }

    /// The names of the built-in schemes the table says `consumer` can use (the "yes" rows of its column).
    private func tableYes(_ consumer: PrimerSchemeConsumer) throws -> Set<String> {
        let table = Self.testsFolder.appendingPathComponent("Fixtures/primer-schemes/capabilities.tsv")
        let lines = try String(contentsOf: table, encoding: .utf8).split(whereSeparator: \.isNewline).dropFirst()
        let column = consumer == .downsample ? 1 : 2
        return Set(lines.compactMap { line -> String? in
            let cells = line.split(separator: "\t", omittingEmptySubsequences: false)
            return cells[column] == "yes" ? String(cells[0]) : nil
        })
    }

    private func names(_ schemes: [PrimerSchemeBundle]) -> Set<String> { Set(schemes.map(\.manifest.name)) }

    /// The schemes the shared picker shows under organism headings, from its own section function.
    private func organismSections(_ listing: PrimerSchemePickerListing) -> [(title: String, schemes: [PrimerSchemeBundle])] {
        PrimerSchemePickerView.sections(builtIn: listing.builtIn, projectLocal: listing.project, filter: "", selected: nil)
            .filter { $0.title != PrimerSchemePickerView.projectHeading }
    }

    /// The import sheet's popup, loaded: its scheme items by group, each item with its bundle.
    private func popupGroups(_ controls: FASTQImportAmpliconDownsampleControls,
                             of schemes: [PrimerSchemeBundle]) -> [[(title: String, scheme: PrimerSchemeBundle)]] {
        var groups: [[(title: String, scheme: PrimerSchemeBundle)]] = []
        for item in controls.schemePopup.itemArray {
            if item.isSectionHeader { groups.append([]) }
            guard let folder = item.representedObject as? URL, let scheme = schemes.first(where: { $0.url == folder }),
                  !groups.isEmpty else { continue }
            groups[groups.count - 1].append((item.title, scheme))
        }
        return groups
    }

    private func loadedControls() async -> FASTQImportAmpliconDownsampleControls {
        let controls = FASTQImportAmpliconDownsampleControls()
        await controls.schemeLoad?.value
        return controls
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("picker-capability-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A project scheme bundle with the given BED bytes, on `accession`.
    private func projectScheme(name: String, displayName: String, accession: String, bed: Data) throws -> PrimerSchemeBundle {
        let folder = try temporaryFolder().appendingPathComponent("\(name).lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest = """
        {"schema_version": 1, "name": "\(name)", "display_name": "\(displayName)", "description": "A test scheme.",
         "organism": "Test virus", "reference_accessions": [{"accession": "\(accession)", "canonical": true}],
         "primer_count": 4, "amplicon_count": 2, "source": "test", "version": "0.1.0", "created": "2026-12-14T00:00:00Z"}
        """
        try Data(manifest.utf8).write(to: folder.appendingPathComponent("manifest.json"))
        try bed.write(to: folder.appendingPathComponent("primers.bed"))
        try FileManager.default.copyItem(at: Self.fixtureScheme.appendingPathComponent("PROVENANCE.md"),
                                         to: folder.appendingPathComponent("PROVENANCE.md"))
        return try PrimerSchemeBundle.load(from: folder)
    }

    /// Two sequences, which iVar cannot tell apart (BAM trim refuses it).
    private func severalSequenceScheme() throws -> PrimerSchemeBundle {
        let bed = "MN908947.3\t30\t54\tnCoV_1_LEFT\t1\t+\nMN908947.3\t400\t424\tnCoV_1_RIGHT\t1\t-\n"
            + "MT903344.1\t30\t54\tx_2_LEFT\t2\t+\nMT903344.1\t400\t424\tx_2_RIGHT\t2\t-\n"
        return try projectScheme(name: "two-genomes", displayName: "Two Genomes Test", accession: "MN908947.3", bed: Data(bed.utf8))
    }

    /// A BED that is not text, which the amplicon downsampler's reader cannot take.
    private func unreadableScheme() throws -> PrimerSchemeBundle {
        try projectScheme(name: "not-text", displayName: "Not Text Test", accession: "MN908947.3",
                          bed: Data([0xFF, 0xFE, 0x00, 0xC0, 0x80]))
    }

    // MARK: - The built-in lists

    func testEachPickersBuiltInListEqualsTheTableRowsOfItsColumn() async throws {
        let trimYes = try tableYes(.bamTrim), downsampleYes = try tableYes(.downsample)
        XCTAssertEqual(trimYes.count, 86, "the table has 10 several-sequence schemes that BAM trim cannot use")
        XCTAssertEqual(downsampleYes.count, 96, "every built-in scheme reads with the downsampler's reader")

        let trim = await PrimerSchemePickerListing.load(consumer: .bamTrim, builtIn: Self.builtIn, project: [])
        XCTAssertEqual(names(organismSections(trim).flatMap(\.schemes)), trimYes, "the BAM primer trim picker")
        XCTAssertEqual(names(trim.builtIn), trimYes)

        let search = await PrimerSchemePickerListing.load(consumer: .downsample, builtIn: Self.builtIn, project: [])
        XCTAssertEqual(names(organismSections(search).flatMap(\.schemes)), downsampleYes, "the Search & Subsetting picker")

        let controls = await loadedControls()
        let popup = names(popupGroups(controls, of: Self.builtIn).flatMap { $0.map(\.scheme) })
        XCTAssertEqual(popup, downsampleYes, "the Import FASTQ sheet's picker")
    }

    func testTheTenSchemesBAMTrimLeavesOutAreInTheWhyNotListWithTheirReasons() async throws {
        let trim = await PrimerSchemePickerListing.load(consumer: .bamTrim, builtIn: Self.builtIn, project: [])
        let missing = Self.builtIn.filter { !(try! tableYes(.bamTrim)).contains($0.manifest.name) }
        XCTAssertEqual(missing.count, 10)
        XCTAssertEqual(Set(trim.leftOut.map(\.name)), Set(missing.map(\.manifest.displayName)))
        XCTAssertTrue(trim.leftOut.allSatisfy { $0.reason.hasPrefix("It covers ") && $0.reason.hasSuffix(" sequences.") },
                      "each of the ten says how many sequences it covers")
        XCTAssertEqual(trim.leftOutProjectCount, 0)
        XCTAssertEqual(trim.leftOutWords, "10 built-in schemes are left out.")

        let search = await PrimerSchemePickerListing.load(consumer: .downsample, builtIn: Self.builtIn, project: [])
        XCTAssertTrue(search.leftOut.isEmpty, "every built-in scheme reads with the downsampler's reader")
        XCTAssertNil(search.leftOutWords)
        let several = try severalSequenceScheme()
        let mixed = await PrimerSchemePickerListing.load(consumer: .bamTrim, builtIn: missing, project: [several])
        XCTAssertEqual(mixed.leftOutWords, "10 built-in schemes and 1 project scheme are left out.")
    }

    // MARK: - Status labels and order

    func testEachItemShowsItsStatusLabel() async throws {
        let trim = await PrimerSchemePickerListing.load(consumer: .bamTrim, builtIn: Self.builtIn, project: [])
        let search = await PrimerSchemePickerListing.load(consumer: .downsample, builtIn: Self.builtIn, project: [])
        let controls = await loadedControls()
        let titles: [[String]] = [
            organismSections(trim).flatMap(\.schemes).map(PrimerSchemePickerView.itemTitle(of:)),
            organismSections(search).flatMap(\.schemes).map(PrimerSchemePickerView.itemTitle(of:)),
            popupGroups(controls, of: Self.builtIn).flatMap { $0.map(\.title) },
        ]
        for (index, picker) in titles.enumerated() {
            XCTAssertFalse(picker.isEmpty, "picker \(index) lists schemes")
            XCTAssertTrue(picker.contains { $0.hasSuffix("· validated") }, "picker \(index) shows validated")
            XCTAssertTrue(picker.contains { $0.hasSuffix("· deprecated") }, "picker \(index) shows deprecated")
            XCTAssertTrue(picker.contains { $0.hasSuffix("· draft, not validated upstream") }, "picker \(index) shows draft")
        }
        // Every item whose scheme states a status shows its label.
        for scheme in Self.builtIn {
            guard let label = PrimerSchemePresentation.statusLabel(scheme.manifest.catalogue?.status) else { continue }
            XCTAssertTrue(PrimerSchemePickerView.itemTitle(of: scheme).hasSuffix(label), scheme.manifest.name)
        }
    }

    func testDeprecatedSchemesSortLastInEveryGroupOfEveryPicker() async throws {
        func assertLast(_ schemes: [PrimerSchemeBundle], _ what: String) {
            let ranks = schemes.map { PrimerSchemePresentation.statusRank($0.manifest.catalogue?.status) }
            XCTAssertEqual(ranks, ranks.sorted(), "\(what): deprecated schemes come after the others")
        }
        var sawDeprecatedAfterOther = false
        let trim = await PrimerSchemePickerListing.load(consumer: .bamTrim, builtIn: Self.builtIn, project: [])
        let search = await PrimerSchemePickerListing.load(consumer: .downsample, builtIn: Self.builtIn, project: [])
        for (what, listing) in [("BAM trim", trim), ("Search & Subsetting", search)] {
            for section in organismSections(listing) {
                assertLast(section.schemes, "\(what), \(section.title)")
                let ranks = section.schemes.map { PrimerSchemePresentation.statusRank($0.manifest.catalogue?.status) }
                if ranks.contains(4), ranks.contains(where: { $0 < 4 }) { sawDeprecatedAfterOther = true }
            }
        }
        let controls = await loadedControls()
        for group in popupGroups(controls, of: Self.builtIn) { assertLast(group.map(\.scheme), "import sheet") }
        XCTAssertTrue(sawDeprecatedAfterOther, "a group holds both deprecated and other schemes, so the order is tested")
    }

    // MARK: - Schemes left out

    func testAProjectSchemeThatFailsShowsInTheWhyNotListWithItsReason() async throws {
        let several = try severalSequenceScheme()
        let fine = try PrimerSchemeBundle.load(from: Self.fixtureScheme)

        let trim = await PrimerSchemePickerListing.load(consumer: .bamTrim, builtIn: [], project: [several, fine])
        XCTAssertEqual(names(trim.project), ["nc045512-only"], "the scheme on one sequence is listed")
        XCTAssertEqual(trim.leftOut.map(\.name), ["Two Genomes Test"])
        XCTAssertEqual(trim.leftOut.map(\.reason), ["It covers 2 sequences."])
        XCTAssertEqual(trim.leftOutProjectCount, 1)
        XCTAssertEqual(trim.leftOutWords, "1 project scheme is left out.")

        let unreadable = try unreadableScheme()
        let search = await PrimerSchemePickerListing.load(consumer: .downsample, builtIn: [], project: [unreadable, fine])
        XCTAssertEqual(search.leftOut.map(\.name), ["Not Text Test"])
        let reason = try XCTUnwrap(search.leftOut.first?.reason)
        XCTAssertTrue(reason.contains("primers.bed"), "the reader names the file: \(reason)")
        XCTAssertEqual(search.leftOutProjectCount, 1)
    }

    func testTheImportSheetsPopupLeavesOutAProjectSchemeThatFailsAndSaysWhy() async throws {
        let unreadable = try unreadableScheme()
        let fine = try PrimerSchemeBundle.load(from: Self.fixtureScheme)
        let controls = FASTQImportAmpliconDownsampleControls(builtIn: Array(Self.builtIn.prefix(3)), project: [unreadable, fine])
        await controls.schemeLoad?.value
        let titles = controls.schemePopup.itemTitles
        XCTAssertTrue(titles.contains(PrimerSchemePresentation.title(of: fine)), "the usable project scheme is listed")
        XCTAssertFalse(titles.contains(PrimerSchemePresentation.title(of: unreadable)), "the failing one is not")
        XCTAssertEqual(controls.schemeNote.linkTitle, "Why isn't my scheme listed?")
        XCTAssertEqual(controls.schemeNote.leftOutWords, "1 project scheme is left out.")
        XCTAssertTrue(controls.schemeNote.reasonsText.contains("Not Text Test"))
        XCTAssertTrue(controls.schemeNote.reasonsText.contains("primers.bed"), controls.schemeNote.reasonsText)
    }

    func testTheWhyNotLineIsThereWithNoSchemeLeftOutAndSaysSo() async throws {
        let controls = FASTQImportAmpliconDownsampleControls(builtIn: Array(Self.builtIn.prefix(3)), project: [])
        await controls.schemeLoad?.value
        XCTAssertEqual(controls.schemeNote.linkTitle, "Why isn't my scheme listed?")
        XCTAssertNil(controls.schemeNote.leftOutWords)
        XCTAssertEqual(controls.schemeNote.reasonsText, "Every primer scheme in this project is listed.")
    }

    func testOpeningTheImportSheetsWhyNotLineAsksTheSheetToFitAndSetsTheVoiceOverValue() async throws {
        let controls = await loadedControls()
        var fits = 0
        controls.onValidityChange = { _ in fits += 1 }
        let link = controls.schemeNote.linkButton
        XCTAssertEqual(link.accessibilityValue() as? String, "Collapsed")
        link.performClick(nil)
        XCTAssertEqual(link.accessibilityValue() as? String, "Expanded")
        XCTAssertEqual(fits, 1, "the sheet takes its height from the rows that show, so opening the list asks it to fit")
        link.performClick(nil)
        XCTAssertEqual(link.accessibilityValue() as? String, "Collapsed")
        XCTAssertEqual(fits, 2)
    }

    // MARK: - Words

    func testTheBAMTrimCaptionAndTheRefusalOfAChosenScheme() async throws {
        XCTAssertEqual(PrimerSchemePickerListing.caption(for: .bamTrim), Self.trimCaption)
        XCTAssertNil(PrimerSchemePickerListing.caption(for: .downsample))

        let several = try severalSequenceScheme()
        let refusal = await PrimerSchemePickerListing.chosenSchemeRefusal(several, for: .bamTrim)
        XCTAssertEqual(refusal, "Primer trim cannot use Two Genomes Test. It covers 2 sequences. Choose another scheme.")
        let fine = try PrimerSchemeBundle.load(from: Self.fixtureScheme)
        let none = await PrimerSchemePickerListing.chosenSchemeRefusal(fine, for: .bamTrim)
        XCTAssertNil(none)
    }
}
