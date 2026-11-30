import XCTest
import LungfishCore
import LungfishIO
import LungfishWorkflow
@testable import LungfishCLI

final class AssembleProfileResolutionTests: XCTestCase {
    func testLiveEventOutputIsOptInForInteractiveCLI() throws {
        let normal = try AssembleCommand.parse(["reads.fastq"])
        XCTAssertFalse(normal.jsonEvents)
        let gui = try AssembleCommand.parse(["reads.fastq", "--json-events"])
        XCTAssertTrue(gui.jsonEvents)
    }

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("assemble-profile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testExplicitProfileWinsAndCarriesNoBasis() async throws {
        let url = try writeFASTQ(qualityCharacter: "(")
        let resolved = await AssembleCommand.resolveProfile(tool: .flye, explicitProfile: "nano-hq", inputURLs: [url])
        XCTAssertEqual(resolved.profileID, "nano-hq")
        XCTAssertNil(resolved.basis)
    }

    // A window run passes the profile the sheet preselected together with
    // its basis; the basis used to be dropped, so the Inspector had no
    // Profile Basis row for runs started from the window.
    func testExplicitProfileKeepsTheBasisTheAppPassed() async throws {
        let url = try writeFASTQ(qualityCharacter: "(")
        let resolved = await AssembleCommand.resolveProfile(
            tool: .flye, explicitProfile: "nano-raw",
            explicitProfileBasis: "Nano Raw preselected: median read quality Q8 is below Q10",
            inputURLs: [url])
        XCTAssertEqual(resolved.profileID, "nano-raw")
        XCTAssertEqual(resolved.basis, "Nano Raw preselected: median read quality Q8 is below Q10")
    }

    func testFlyeWithoutProfileAppliesTheReadQualityRule() async throws {
        let rawURL = try writeFASTQ(qualityCharacter: "(")
        let raw = await AssembleCommand.resolveProfile(tool: .flye, explicitProfile: nil, inputURLs: [rawURL])
        XCTAssertEqual(raw.profileID, "nano-raw")
        XCTAssertEqual(raw.basis, "nano-raw preselected from median read quality Q7 from the first 12 reads")

        let hqURL = try writeFASTQ(qualityCharacter: "-", name: "hq.fastq")
        let hq = await AssembleCommand.resolveProfile(tool: .flye, explicitProfile: nil, inputURLs: [hqURL])
        XCTAssertEqual(hq.profileID, "nano-hq")
        XCTAssertEqual(hq.basis, "nano-hq preselected from median read quality Q12 from the first 12 reads")
    }

    func testOtherAssemblersKeepTheirPipelineDefault() async throws {
        let url = try writeFASTQ(qualityCharacter: "(")
        let resolved = await AssembleCommand.resolveProfile(tool: .spades, explicitProfile: nil, inputURLs: [url])
        XCTAssertNil(resolved.profileID)
        XCTAssertNil(resolved.basis)
    }

    // ASSEMBLY-FIRST-INPUT-ONLY (ruling BIO-c): the command measures every Flye input, the lowest read quality sets the
    // mode, and the basis names the input that set it and how many were measured.
    func testFlyeMeasuresEveryInputAndTheLowestQualitySetsTheMode() async throws {
        let q14 = try writeFASTQ(qualityCharacter: "/", name: "first_q14.fastq")
        let q8 = try writeFASTQ(qualityCharacter: ")", name: "second_q8.fastq")
        let resolved = await AssembleCommand.resolveProfile(tool: .flye, explicitProfile: nil, inputURLs: [q14, q8])
        XCTAssertEqual(resolved.profileID, "nano-raw")
        XCTAssertEqual(
            resolved.basis,
            "nano-raw preselected from median read quality Q8 from the first 12 reads in second_q8.fastq, the lowest of 2 inputs"
        )
    }

    func testTheBasisNamesTheLowestInputWhereverItSits() async throws {
        let q14 = try writeFASTQ(qualityCharacter: "/", name: "a_q14.fastq")
        let q8 = try writeFASTQ(qualityCharacter: ")", name: "b_q8.fastq")
        let q12 = try writeFASTQ(qualityCharacter: "-", name: "c_q12.fastq")
        let middle = await AssembleCommand.resolveProfile(tool: .flye, explicitProfile: nil, inputURLs: [q14, q8, q12])
        XCTAssertEqual(middle.profileID, "nano-raw")
        XCTAssertEqual(
            middle.basis,
            "nano-raw preselected from median read quality Q8 from the first 12 reads in b_q8.fastq, the lowest of 3 inputs"
        )
        let first = await AssembleCommand.resolveProfile(tool: .flye, explicitProfile: nil, inputURLs: [q8, q14])
        XCTAssertEqual(first.profileID, "nano-raw")
        XCTAssertTrue(first.basis?.contains("in b_q8.fastq, the lowest of 2 inputs") == true, "\(String(describing: first.basis))")
    }

    func testInputsThatAreAllAtOrAboveQ10StayNanoHQAndNameTheLowest() async throws {
        let q14 = try writeFASTQ(qualityCharacter: "/", name: "a_q14.fastq")
        let q12 = try writeFASTQ(qualityCharacter: "-", name: "b_q12.fastq")
        let resolved = await AssembleCommand.resolveProfile(tool: .flye, explicitProfile: nil, inputURLs: [q14, q12])
        XCTAssertEqual(resolved.profileID, "nano-hq")
        XCTAssertEqual(
            resolved.basis,
            "nano-hq preselected from median read quality Q12 from the first 12 reads in b_q12.fastq, the lowest of 2 inputs"
        )
    }

    // An input that cannot be measured is named and sets nothing, so an empty first file does not force the default.
    func testAnInputThatCannotBeMeasuredIsNamedAndSetsNothing() async throws {
        let empty = tempDir.appendingPathComponent("empty.fastq")
        try "".write(to: empty, atomically: true, encoding: .utf8)
        let q8 = try writeFASTQ(qualityCharacter: ")", name: "second_q8.fastq")
        let resolved = await AssembleCommand.resolveProfile(tool: .flye, explicitProfile: nil, inputURLs: [empty, q8])
        XCTAssertEqual(resolved.profileID, "nano-raw")
        XCTAssertEqual(
            resolved.basis,
            "nano-raw preselected from median read quality Q8 from the first 12 reads in second_q8.fastq, and empty.fastq could not be measured and set nothing"
        )
    }

    func testProvenanceRecordsTheResolvedProfileAndItsBasis() throws {
        let inputURL = try writeFASTQ(qualityCharacter: "(")
        let contigsURL = tempDir.appendingPathComponent("assembly.fasta")
        try ">contig_1\nACGTACGTACGT\n".write(to: contigsURL, atomically: true, encoding: .utf8)

        let result = AssemblyResult(
            tool: .flye,
            readType: .ontReads,
            contigsPath: contigsURL,
            graphPath: nil,
            logPath: nil,
            assemblerVersion: "2.9.6",
            commandLine: "flye --nano-raw reads.fastq --out-dir out --threads 8",
            outputDirectory: tempDir,
            statistics: try AssemblyStatisticsCalculator.compute(from: contigsURL),
            wallTimeSeconds: 40
        )
        try result.save(to: tempDir)

        let basis = "nano-raw preselected from read quality Q8 from the bundle's statistics"
        let request = AssemblyRunRequest(
            tool: .flye,
            readType: .ontReads,
            inputURLs: [inputURL],
            projectName: "demo",
            outputDirectory: tempDir,
            threads: 8,
            selectedProfileID: "nano-raw",
            profileSelectionBasis: basis
        )

        let sidecarURL = try AssembleCommand.writeProvenance(
            request: request,
            result: result,
            originalInputURLs: [inputURL],
            executionInputURLs: [inputURL],
            argv: ["lungfish-cli", "assemble", inputURL.path, "--assembler", "flye"],
            startedAt: Date(timeIntervalSince1970: 100),
            endedAt: Date(timeIntervalSince1970: 140),
            writer: ProvenanceWriter(signingProvider: nil)
        )

        let envelope = try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: Data(contentsOf: sidecarURL))
        XCTAssertEqual(envelope.options.resolvedDefaults["profile"], .string("nano-raw"))
        XCTAssertEqual(envelope.options.resolvedDefaults["profileBasis"], .string(basis))
    }

    private func writeFASTQ(qualityCharacter: Character, name: String = "reads.fastq") throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        var text = ""
        for index in 0..<12 {
            text += "@read\(index)\n\(String(repeating: "ACGT", count: 10))\n+\n\(String(repeating: qualityCharacter, count: 40))\n"
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
