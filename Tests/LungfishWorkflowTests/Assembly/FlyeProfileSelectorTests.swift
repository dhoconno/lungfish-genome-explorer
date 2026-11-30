import XCTest
import LungfishIO
@testable import LungfishWorkflow

final class FlyeProfileSelectorTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("flye-profile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Pure rule

    func testReadQualityBelowTenSelectsNanoRaw() {
        XCTAssertEqual(FlyeProfileSelector.profileID(forReadQuality: 7.9), "nano-raw")
        XCTAssertEqual(FlyeProfileSelector.profileID(forReadQuality: 9.99), "nano-raw")
    }

    func testReadQualityAtOrAboveTenSelectsNanoHQ() {
        XCTAssertEqual(FlyeProfileSelector.profileID(forReadQuality: 10), "nano-hq")
        XCTAssertEqual(FlyeProfileSelector.profileID(forReadQuality: 12), "nano-hq")
    }

    func testMissingMeasurementFallsBackToNanoHQWithUnavailableBasis() {
        let selection = FlyeProfileSelector.selection(readQuality: nil, basis: .bundleStatistics)
        XCTAssertEqual(selection.profileID, "nano-hq")
        XCTAssertEqual(selection.basis, .unavailable)
        XCTAssertNil(selection.readQuality)
        XCTAssertEqual(selection.caption, "Nano HQ preselected: read quality could not be measured.")
    }

    func testCaptionAndProvenanceBasisNameTheMeasurement() {
        let fromStatistics = FlyeProfileSelector.selection(readQuality: 7.94, basis: .bundleStatistics)
        XCTAssertEqual(fromStatistics.caption, "Nano Raw preselected: read quality Q8 from the bundle's statistics.")
        XCTAssertEqual(
            fromStatistics.provenanceBasis(appliedProfileID: nil),
            "nano-raw preselected from read quality Q8 from the bundle's statistics"
        )
        XCTAssertEqual(
            fromStatistics.provenanceBasis(appliedProfileID: "nano-hq"),
            "nano-hq chosen by the user; nano-raw was preselected from read quality Q8 from the bundle's statistics"
        )

        let sampled = FlyeProfileSelector.selection(readQuality: 12.4, basis: .sampledReads, sampledReadCount: 500)
        XCTAssertEqual(sampled.caption, "Nano HQ preselected: median read quality Q12 from the first 500 reads.")
    }

    // MARK: - Measurements

    func testHistogramQualityAveragesInErrorProbabilitySpace() throws {
        // Half the bases at Q5, half at Q30: the mean error probability is
        // (0.316 + 0.001) / 2, which is Q8, not the arithmetic Q17.5.
        let histogram: [UInt8: Int] = [5: 1_000, 30: 1_000]
        let quality = try XCTUnwrap(FlyeProfileSelector.readQuality(fromQualityHistogram: histogram))
        XCTAssertEqual(quality, 8.0, accuracy: 0.05)
        XCTAssertNil(FlyeProfileSelector.readQuality(fromQualityHistogram: [:]))
    }

    func testPerReadQualityMatchesSeqkitConvention() throws {
        let allQ7 = QualityScore(ascii: String(repeating: "(", count: 50), encoding: .phred33)
        XCTAssertEqual(try XCTUnwrap(FlyeProfileSelector.readQuality(of: allQ7)), 7.0, accuracy: 0.001)
        let allQ12 = QualityScore(ascii: String(repeating: "-", count: 50), encoding: .phred33)
        XCTAssertEqual(try XCTUnwrap(FlyeProfileSelector.readQuality(of: allQ12)), 12.0, accuracy: 0.001)
    }

    func testStatisticsPreferHistogramThenSeqkitMean() {
        let withHistogram = makeStatistics(meanQuality: 12, histogram: [7: 100])
        XCTAssertEqual(FlyeProfileSelector.readQuality(fromStatistics: withHistogram) ?? 0, 7.0, accuracy: 0.001)

        let meanOnly = makeStatistics(meanQuality: 12, histogram: [:])
        XCTAssertEqual(FlyeProfileSelector.readQuality(fromStatistics: meanOnly), 12)

        let empty = makeStatistics(meanQuality: 0, histogram: [:])
        XCTAssertNil(FlyeProfileSelector.readQuality(fromStatistics: empty))
    }

    // MARK: - Input resolution

    func testInputWithoutStatisticsIsSampledFromTheFirstReads() async throws {
        let q7URL = try writeFASTQ(named: "q7.fastq", qualityCharacter: "(", readCount: 20)
        let q7 = await FlyeProfileSelector.select(forInputURL: q7URL)
        XCTAssertEqual(q7.profileID, "nano-raw")
        XCTAssertEqual(q7.basis, .sampledReads)
        XCTAssertEqual(q7.sampledReadCount, 20)
        XCTAssertEqual(try XCTUnwrap(q7.readQuality), 7.0, accuracy: 0.001)

        let q12URL = try writeFASTQ(named: "q12.fastq", qualityCharacter: "-", readCount: 20)
        let q12 = await FlyeProfileSelector.select(forInputURL: q12URL)
        XCTAssertEqual(q12.profileID, "nano-hq")
        XCTAssertEqual(q12.basis, .sampledReads)
    }

    func testSamplingStopsAtTheReadLimit() async throws {
        let url = try writeFASTQ(named: "many.fastq", qualityCharacter: "(", readCount: 40)
        let sampled = try await FlyeProfileSelector.sampledReadQuality(from: url, readLimit: 10)
        XCTAssertEqual(sampled?.readCount, 10)
    }

    func testPersistedStatisticsWinOverTheReadsThemselves() async throws {
        // Reads are Q7, but the bundle's sidecar says Q12: the sidecar is the
        // app's source of truth after import and avoids re-reading the file.
        let url = try writeFASTQ(named: "stats.fastq", qualityCharacter: "(", readCount: 20)
        FASTQMetadataStore.save(
            PersistedFASTQMetadata(computedStatistics: makeStatistics(meanQuality: 12, histogram: [12: 500])),
            for: url
        )

        let selection = await FlyeProfileSelector.select(forInputURL: url)
        XCTAssertEqual(selection.profileID, "nano-hq")
        XCTAssertEqual(selection.basis, .bundleStatistics)
        XCTAssertEqual(try XCTUnwrap(selection.readQuality), 12.0, accuracy: 0.001)
    }

    func testUnreadableInputFallsBackToNanoHQ() async {
        let missing = tempDir.appendingPathComponent("missing.fastq")
        let selection = await FlyeProfileSelector.select(forInputURL: missing)
        XCTAssertEqual(selection.profileID, "nano-hq")
        XCTAssertEqual(selection.basis, .unavailable)
    }

    // MARK: - Reads that carry placeholder scores (QUALITY-BIO ruling F4)

    /// The Fluidigm materializers build their reads from sequence counts and write Q40 on every base. No instrument
    /// measured them, so the selector reads no quality from the reads and the dialog says it could not measure one.
    func testPlaceholderScoresAreNotMeasured() async throws {
        let bundle = try await FluidigmSampleBundleFixture.materialize(
            outputDirectory: tempDir.appendingPathComponent("fluidigm", isDirectory: true),
            workDirectory: tempDir.appendingPathComponent("work-fluidigm", isDirectory: true)
        )
        let reads = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
        for input in [bundle, reads] {
            let selection = await FlyeProfileSelector.select(forInputURL: input)
            XCTAssertEqual(selection.basis, .unavailable, "basis for \(input.lastPathComponent)")
            XCTAssertNil(selection.readQuality, "quality for \(input.lastPathComponent)")
            XCTAssertEqual(selection.profileID, "nano-hq", "the catalog default")
        }
    }

    /// A bundle made before the mark existed holds no field. Its operation (a demultiplex) and its library prep
    /// (Fluidigm Access Array) say its reads were built from counts, so it reads as placeholder all the same.
    func testABundleMadeBeforeTheMarkIsNotMeasured() async throws {
        let bundle = try await FluidigmSampleBundleFixture.materialize(
            outputDirectory: tempDir.appendingPathComponent("fluidigm", isDirectory: true),
            workDirectory: tempDir.appendingPathComponent("work-fluidigm", isDirectory: true)
        )
        try FluidigmSampleBundleFixture.removeMark(from: bundle)

        let selection = await FlyeProfileSelector.select(forInputURL: bundle)
        XCTAssertEqual(selection.basis, .unavailable)
        XCTAssertNil(selection.readQuality)
    }

    // MARK: - Reads that carry no quality scores (ASSEMBLY-CAPTION-PLACEHOLDER-Q, ruling BIO-c)

    /// When nothing was measured, the run record says why the catalog default was preselected, so it reads "because"
    /// where a measurement reads "from" (FLYE-BASIS-WORDS-UNMEASURED). The caption keeps its words.
    func testTheBasisSaysWhyWhenNothingWasMeasured() {
        let selection = FlyeProfileSelector.selection(readQuality: nil, basis: .bundleStatistics)
        XCTAssertEqual(
            selection.provenanceBasis(appliedProfileID: nil),
            "nano-hq preselected because read quality could not be measured"
        )
        XCTAssertEqual(
            selection.provenanceBasis(appliedProfileID: "nano-raw"),
            "nano-raw chosen by the user; nano-hq was preselected because read quality could not be measured"
        )
    }

    /// One score of Q2 or below on every base is the placeholder that reads with no scores carry, not a measured Q2. The
    /// profile stays Nano Raw, the more tolerant mode for reads of unknown quality, and the words say the reads carry no
    /// quality scores.
    func testABundleWhoseStatisticsHoldOnePlaceholderScoreCarriesNoQualityScores() async throws {
        let bundle = tempDir.appendingPathComponent("flat-q2.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let reads = try writeFASTQ(named: "flat-q2.lungfishfastq/reads.fastq", qualityCharacter: "#", readCount: 20)
        FASTQMetadataStore.save(
            PersistedFASTQMetadata(computedStatistics: makeStatistics(meanQuality: 2, histogram: [2: 4_000])),
            for: reads
        )

        for input in [bundle, reads] {
            let selection = await FlyeProfileSelector.select(forInputURL: input)
            XCTAssertEqual(selection.profileID, "nano-raw", "profile for \(input.lastPathComponent)")
            XCTAssertEqual(selection.caption, "Nano Raw preselected: the reads carry no quality scores.")
            XCTAssertEqual(
                selection.provenanceBasis(appliedProfileID: nil),
                "nano-raw preselected because the reads carry no quality scores"
            )
            XCTAssertEqual(
                selection.provenanceBasis(appliedProfileID: "nano-hq"),
                "nano-hq chosen by the user; nano-raw was preselected because the reads carry no quality scores"
            )
        }
    }

    /// Reads with no stored statistics are sampled, and the sampled reads follow the same rule: Q2 on every sampled
    /// base is no measurement. Q3 is a called score and is measured.
    func testSampledReadsThatHoldOnePlaceholderScoreCarryNoQualityScores() async throws {
        let flat = try writeFASTQ(named: "sampled-q2.fastq", qualityCharacter: "#", readCount: 20)
        let selection = await FlyeProfileSelector.select(forInputURL: flat)
        XCTAssertEqual(selection.profileID, "nano-raw")
        XCTAssertEqual(selection.caption, "Nano Raw preselected: the reads carry no quality scores.")

        let q3 = try writeFASTQ(named: "sampled-q3.fastq", qualityCharacter: "$", readCount: 20)
        let measured = await FlyeProfileSelector.select(forInputURL: q3)
        XCTAssertEqual(measured.caption, "Nano Raw preselected: median read quality Q3 from the first 20 reads.")
    }

    // MARK: - Helpers

    private func writeFASTQ(named name: String, qualityCharacter: Character, readCount: Int) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        var text = ""
        for index in 0..<readCount {
            text += "@read\(index)\n"
            text += String(repeating: "ACGT", count: 10) + "\n"
            text += "+\n"
            text += String(repeating: qualityCharacter, count: 40) + "\n"
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func makeStatistics(meanQuality: Double, histogram: [UInt8: Int]) -> FASTQDatasetStatistics {
        FASTQDatasetStatistics(
            readCount: 100,
            baseCount: 4_000,
            meanReadLength: 40,
            minReadLength: 40,
            maxReadLength: 40,
            medianReadLength: 40,
            n50ReadLength: 40,
            meanQuality: meanQuality,
            q20Percentage: 0,
            q30Percentage: 0,
            gcContent: 0.5,
            readLengthHistogram: [40: 100],
            qualityScoreHistogram: histogram,
            perPositionQuality: []
        )
    }
}
