import XCTest
import LungfishIO
import LungfishWorkflow
@testable import LungfishApp

final class ViralReconWizardSheetTests: XCTestCase {
    /// An imported scheme whose only sequence is NC_045512.2 (L6 SCHEME-CAPS).
    private static var nc045512SchemeURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/primer-schemes/nc045512-only.lungfishprimers")
    }

    /// Each built-in scheme shows its amplicon size and upstream status, validated schemes come first, and deprecated
    /// ones stay listed but come last (VIRALRECON-WIZARD-SCHEMES-NO-STATUS-LABEL).
    func testSchemeListShowsUpstreamStatusAndPutsDeprecatedSchemesLast() async {
        let builtIn = await PrimerSchemeCapabilities.builtInCapabilities(for: .viralRecon)
        let options = ViralReconWizardPrimerOption.listed(builtIn: builtIn, project: [])
        let titles = options.map(\.title)
        XCTAssertEqual(options.count, 21)
        XCTAssertTrue(titles.contains("ARTIC SARS-CoV-2 V5.3.2 · 400 bp · validated"), "\(titles)")
        XCTAssertTrue(titles.contains("artic-sars-cov-2 400 bp v5.4.2 · validated"), "\(titles)")
        let ranks = options.map { PrimerSchemePresentation.statusRank($0.bundle.manifest.catalogue?.status) }
        XCTAssertEqual(ranks, ranks.sorted(), "\(titles)")
        let labels = options.map { PrimerSchemePresentation.statusLabel($0.bundle.manifest.catalogue?.status) ?? "none" }
        XCTAssertEqual(Dictionary(grouping: labels, by: { $0 }).mapValues(\.count),
                       ["validated": 2, "draft, not validated upstream": 3, "deprecated": 13, "none": 3])
        XCTAssertEqual(titles.filter { $0.hasSuffix(" · deprecated") }.count, 13, "\(titles)")
        XCTAssertEqual(titles.suffix(13).filter { $0.hasSuffix(" · deprecated") }.count, 13, "\(titles)")
    }

    /// A project scheme Viral Recon can use is listed with "(Project)" after its title. One it cannot use is named under
    /// "Why isn't my scheme listed?" with the reason (L6 SCHEME-CAPS item 3).
    func testProjectSchemesAreListedOrNamedWithTheReason() async throws {
        let usable = try PrimerSchemeBundle.load(from: Self.nc045512SchemeURL)
        let builtIn = await PrimerSchemeCapabilities.builtInCapabilities(for: .viralRecon)
        let refused = ["bccdc-mpox-3000-v1.0.0", "artic-flu-a-800-v1.0.0", "varvamp-sars-cov-2-700-v1.0.0"]
            .compactMap { name in builtIn.first { $0.scheme.manifest.name == name }?.scheme }
        XCTAssertEqual(refused.count, 3)
        let project = await PrimerSchemeCapabilities.capabilities(of: [usable] + refused, for: .viralRecon)

        let options = ViralReconWizardPrimerOption.listed(builtIn: [], project: project)
        XCTAssertEqual(options.map(\.title), ["NC_045512.2 Only Test (Project)"])
        let hidden = ViralReconWizardSchemeList.hiddenSchemes(project)
        XCTAssertEqual(Set(hidden.map(\.reason)), [
            "Its primers sit on MT903344.1, not MN908947.3.",
            "It covers 8 sequences.",
            "It is drawn on a consensus sequence, not MN908947.3.",
        ])
        XCTAssertEqual(hidden.count, 3)
        XCTAssertEqual(hidden.map(\.name), hidden.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertEqual(ViralReconWizardSchemeList.whyNotListedTitle, "Why isn't my scheme listed?")
        XCTAssertEqual(ViralReconWizardSchemeList.hiddenSchemes([]), [])
        // L6 review UX SF3. The count of left-out schemes is one line in view, beside the link that names them.
        XCTAssertNil(ViralReconWizardSchemeList.leftOutWords(0))
        XCTAssertEqual(ViralReconWizardSchemeList.leftOutWords(1), "1 project scheme is left out.")
        XCTAssertEqual(ViralReconWizardSchemeList.leftOutWords(3), "3 project schemes are left out.")
    }

    func testFourVisibleControlsWhenPlatformDetected() {
        let controls = ViralReconWizardSheet.visibleControls(platformDetected: true)
        XCTAssertEqual(controls, [.inputs, .primerScheme, .minimumMappedReads, .readiness])
    }

    func testPlatformControlAppearsOnlyWhenDetectionFails() {
        let controls = ViralReconWizardSheet.visibleControls(platformDetected: false)
        XCTAssertTrue(controls.contains(.platform))
        XCTAssertEqual(controls.first, .inputs)
    }

    func testNoReferenceOrExecutorControlIsOffered() {
        for detected in [true, false] {
            let controls = ViralReconWizardSheet.visibleControls(platformDetected: detected)
            XCTAssertFalse(controls.contains(.reference))
            XCTAssertFalse(controls.contains(.executor))
        }
    }

    /// A silent default to the first scheme alphabetically trims with the
    /// wrong primers; the picker starts with no selection.
    func testPrimerSchemePickerStartsWithNoSelection() {
        let available = ["file:///schemes/artic-v3", "file:///schemes/artic-v5.3.2", "file:///schemes/midnight"]
        XCTAssertEqual(ViralReconWizardPrimerSelectionPolicy.initialSelection(previous: "", availableIDs: available), "")
        XCTAssertEqual(
            ViralReconWizardPrimerSelectionPolicy.initialSelection(previous: "file:///schemes/midnight", availableIDs: available),
            "file:///schemes/midnight",
            "a scheme the user already chose is kept while it is still on offer"
        )
        XCTAssertEqual(
            ViralReconWizardPrimerSelectionPolicy.initialSelection(previous: "file:///schemes/removed", availableIDs: available),
            "",
            "a choice that is no longer available is not replaced by a guess"
        )
        XCTAssertEqual(ViralReconWizardPrimerSelectionPolicy.initialSelection(previous: "", availableIDs: []), "")
    }

    func testRunStaysBlockedUntilAPrimerSchemeIsChosen() {
        let evaluation = ViralReconWizardReadiness.evaluate(
            ViralReconWizardReadiness.State(
                hasInputFiles: true,
                effectivePlatform: .illumina,
                inputError: nil,
                primerManifest: nil,
                outputRootAvailable: true,
                minimumMappedReads: 1000
            )
        )
        XCTAssertFalse(evaluation.canRun)
        XCTAssertEqual(evaluation.message, "Select a SARS-CoV-2 primer scheme.")
    }

    func testAdvancedFieldParsesKeyValuePairs() {
        let known: Set<String> = ["variant_caller", "min_mapped_reads"]
        let result = ViralReconWizardSheet.parseAdvancedParameters(
            "--variant_caller bcftools --min_mapped_reads 500", knownParameters: known)
        guard case .success(let params) = result else { return XCTFail("expected success") }
        XCTAssertEqual(params["variant_caller"], "bcftools")
        XCTAssertEqual(params["min_mapped_reads"], "500")
    }

    func testAdvancedFieldRejectsUnknownParameterByName() {
        let result = ViralReconWizardSheet.parseAdvancedParameters(
            "--varient_caller bcftools", knownParameters: ["variant_caller"])
        guard case .failure(let message) = result else { return XCTFail("expected failure") }
        XCTAssertTrue(message.contains("varient_caller"), message)
    }

    func testAdvancedFieldRejectsStructuralParameterNamingTheOwningControl() {
        let result = ViralReconWizardSheet.parseAdvancedParameters(
            "--primer_bed /tmp/x.bed", knownParameters: ["primer_bed"])
        guard case .failure(let message) = result else { return XCTFail("expected failure") }
        XCTAssertTrue(message.contains("primer_bed"), message)
    }

    func testEmptyAdvancedFieldSucceeds() {
        let result = ViralReconWizardSheet.parseAdvancedParameters("", knownParameters: [])
        guard case .success(let params) = result else { return XCTFail("expected success") }
        XCTAssertTrue(params.isEmpty)
    }

    // The two Freyja skips are forced by the pipeline's container pin, so the
    // advanced field must not be a way back to them.
    func testAdvancedFieldRejectsTheForcedFreyjaSkips() {
        for name in ["skip_freyja", "skip_freyja_boot"] {
            let result = ViralReconWizardSheet.parseAdvancedParameters(
                "--\(name) false", knownParameters: [name])
            guard case .failure(let message) = result else {
                return XCTFail("expected \(name) to be refused")
            }
            XCTAssertTrue(message.contains(name), message)
        }
    }

    func testAdvancedFieldOverridesTuningKeysTheWizardNoLongerShows() {
        let known: Set<String> = ["skip_fastqc", "max_cpus", "consensus_caller"]
        let result = ViralReconWizardSheet.parseAdvancedParameters(
            "--skip_fastqc true --max_cpus 2 --consensus_caller ivar", knownParameters: known)
        guard case .success(let params) = result else { return XCTFail("expected success") }
        XCTAssertEqual(params["skip_fastqc"], "true")
        XCTAssertEqual(params["max_cpus"], "2")
        XCTAssertEqual(params["consensus_caller"], "ivar")
    }
}
