import XCTest
import ArgumentParser
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow
@testable import LungfishCore
@testable import LungfishIO

final class VariantsCommandTests: XCTestCase {
    private var tempDir: URL!
    /// A bundle whose manifest names the `aln-1` track. `variants call`
    /// resolves `--alignment-track` against the manifest before the runtime's
    /// preflight runs, so the call tests point `--bundle` here.
    private var callBundleURL: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VariantsCommandTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        callBundleURL = try makeBundleOnDisk(
            withPrimerTrimSidecar: false,
            at: tempDir.appendingPathComponent("Call.lungfishref", isDirectory: true)
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testVariantsCommandNameAndHelp() {
        XCTAssertEqual(VariantsCommand.configuration.commandName, "variants")
        XCTAssertTrue(VariantsCommand.helpMessage().contains("call"))
        XCTAssertTrue(VariantsCommand.helpMessage().contains("extract-sample"))
        XCTAssertTrue(VariantsCommand.helpMessage().contains("query"))
    }

    func testExtractSampleSubcommandWritesSingleSampleVCFAndProvenance() async throws {
        let bundleURL = try makeVariantBundleFixture()
        let outputURL = tempDir.appendingPathComponent("NA12878.vcf")
        let command = try VariantsCommand.ExtractSampleSubcommand.parse([
            "extract-sample",
            bundleURL.path,
            "--sample", "NA12878",
            "--output", outputURL.path,
            "--quiet",
        ])

        try await command.executeForTesting()

        let vcf = try String(contentsOf: outputURL, encoding: .utf8)
        XCTAssertTrue(vcf.contains("#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tNA12878"))
        XCTAssertFalse(vcf.contains("NA12879"))
        XCTAssertTrue(vcf.contains("rs100"))
        XCTAssertTrue(vcf.contains("rs300"))

        let provenanceURL = ProvenanceRecorder.fileSidecarURL(for: outputURL)
        let run = try ProvenanceEnvelopeReader.decodeCanonical(Data(contentsOf: provenanceURL)).legacyWorkflowRun()
        XCTAssertEqual(try BareRunWriterParity.strictFindings(sidecar: provenanceURL), [])
        XCTAssertEqual(run.name, "lungfish variants extract-sample")
        XCTAssertEqual(run.steps.first?.toolName, "lungfish variants extract-sample")
        XCTAssertEqual(run.steps.first?.exitCode, 0)
        XCTAssertEqual(run.steps.first?.outputs.first?.path, outputURL.path)
        XCTAssertEqual(run.parameters["sample"]?.stringValue, "NA12878")
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: outputURL.deletingLastPathComponent().appendingPathComponent(ProvenanceRecorder.provenanceFilename).path
            ),
            "Standalone variant exports should use a file-specific sidecar, not an ambiguous directory-level record."
        )
    }

    func testQuerySubcommandFiltersWithSmartFilter() async throws {
        let bundleURL = try makeVariantBundleFixture()
        let outputURL = tempDir.appendingPathComponent("filtered.vcf")
        let command = try VariantsCommand.QuerySubcommand.parse([
            "query",
            bundleURL.path,
            "--filter", "Sample[NA12878].GT=1/1",
            "--output", outputURL.path,
            "--quiet",
        ])

        try await command.executeForTesting()

        let vcf = try String(contentsOf: outputURL, encoding: .utf8)
        XCTAssertTrue(vcf.contains("#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tNA12878\tNA12879"))
        XCTAssertTrue(vcf.contains("rs100"))
        XCTAssertFalse(vcf.contains("rs200"))
        XCTAssertTrue(vcf.contains("rs300"))

        let provenanceURL = ProvenanceRecorder.fileSidecarURL(for: outputURL)
        let run = try ProvenanceEnvelopeReader.decodeCanonical(Data(contentsOf: provenanceURL)).legacyWorkflowRun()
        XCTAssertEqual(try BareRunWriterParity.strictFindings(sidecar: provenanceURL), [])
        XCTAssertEqual(run.name, "lungfish variants query")
        XCTAssertEqual(run.steps.first?.toolName, "lungfish variants query")
        XCTAssertEqual(run.parameters["filter"]?.stringValue, "Sample[NA12878].GT=1/1")
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: outputURL.deletingLastPathComponent().appendingPathComponent(ProvenanceRecorder.provenanceFilename).path
            ),
            "Standalone variant exports should use a file-specific sidecar, not an ambiguous directory-level record."
        )
    }

    func testExtractSampleDoesNotPublishVCFWhenProvenanceWriteFails() async throws {
        let bundleURL = try makeVariantBundleFixture()
        let outputURL = tempDir.appendingPathComponent("blocked-sample.vcf")
        let provenanceURL = ProvenanceRecorder.fileSidecarURL(for: outputURL)
        try FileManager.default.createDirectory(at: provenanceURL, withIntermediateDirectories: true)
        let command = try VariantsCommand.ExtractSampleSubcommand.parse([
            "extract-sample",
            bundleURL.path,
            "--sample", "NA12878",
            "--output", outputURL.path,
            "--quiet",
        ])

        await XCTAssertThrowsErrorAsync(try await command.executeForTesting())

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: outputURL.path),
            "A final sample VCF must not be published when provenance cannot be written."
        )
    }

    func testQueryDoesNotPublishVCFWhenProvenanceWriteFails() async throws {
        let bundleURL = try makeVariantBundleFixture()
        let outputURL = tempDir.appendingPathComponent("blocked-query.vcf")
        let provenanceURL = ProvenanceRecorder.fileSidecarURL(for: outputURL)
        try FileManager.default.createDirectory(at: provenanceURL, withIntermediateDirectories: true)
        let command = try VariantsCommand.QuerySubcommand.parse([
            "query",
            bundleURL.path,
            "--filter", "Sample[NA12878].GT=1/1",
            "--output", outputURL.path,
            "--quiet",
        ])

        await XCTAssertThrowsErrorAsync(try await command.executeForTesting())

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: outputURL.path),
            "A final query VCF must not be published when provenance cannot be written."
        )
    }

    func testCallSubcommandParsesBundleAlignmentAndCaller() throws {
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", "/tmp/Test.lungfishref",
            "--alignment-track", "aln-1",
            "--caller", "lofreq",
            "--advanced-options", #"--call-indels --tag "sample 1""#,
            "--format", "json",
        ])

        XCTAssertEqual(command.bundlePath, "/tmp/Test.lungfishref")
        XCTAssertEqual(command.alignmentTrackID, "aln-1")
        XCTAssertEqual(command.caller, "lofreq")
        XCTAssertEqual(command.advancedOptions, #"--call-indels --tag "sample 1""#)
        XCTAssertEqual(command.globalOptions.outputFormat, .json)
    }

    func testCallSubcommandPassesAdvancedOptionsToRuntime() async throws {
        let capture = CapturedVariantRequest()
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "lofreq",
            "--advanced-options", #"--call-indels --tag "sample 1""#,
            "--format", "json",
        ])
        let runtime = try makeRuntime(onPreflight: { request in
            capture.request = request
        })
        var lines: [String] = []

        _ = try await command.executeForTesting(runtime: runtime) { lines.append($0) }

        XCTAssertEqual(capture.request?.advancedArguments, ["--call-indels", "--tag", "sample 1"])
    }

    // The Call Variants dialog ticks the iVar primer-trim box itself when the
    // track's BAM carries Lungfish's primer-trim provenance sidecar. The CLI
    // reads the same record, so `--ivar-primer-trimmed` is only needed for a
    // BAM trimmed elsewhere.
    func testCallSubcommandReadsThePrimerTrimRecordForIVarWithoutTheFlag() async throws {
        let bundleURL = try makeBundleOnDisk(withPrimerTrimSidecar: true)
        let capture = CapturedVariantRequest()
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", bundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "ivar",
            "--format", "json",
        ])
        let runtime = try makeRuntime(onPreflight: { request in
            capture.request = request
        })
        var lines: [String] = []

        _ = try await command.executeForTesting(runtime: runtime) { lines.append($0) }

        XCTAssertEqual(capture.request?.ivarPrimerTrimConfirmed, true)
        let logMessages = lines.compactMap(decodeCLIEvent).compactMap { event -> String? in
            if case .log(_, let message) = event { return message }
            return nil
        }
        let attested = logMessages.first { $0.contains("Primer-trimmed by Lungfish on") }
        XCTAssertNotNil(attested, "the CLI should report the record it read, in the dialog's words: \(lines)")
        XCTAssertTrue(attested?.contains("using ARTIC v4.1.") == true, attested ?? "")
    }

    func testCallSubcommandStillRequiresTheFlagForIVarWithoutARecord() async throws {
        let bundleURL = try makeBundleOnDisk(withPrimerTrimSidecar: false)
        let capture = CapturedVariantRequest()
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", bundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "ivar",
            "--format", "json",
        ])
        let runtime = try makeRuntime(onPreflight: { request in
            capture.request = request
        })

        _ = try await command.executeForTesting(runtime: runtime) { _ in }

        XCTAssertEqual(capture.request?.ivarPrimerTrimConfirmed, false)
    }

    func testResolveIvarPrimerTrimAttestationKeepsTheFlagAndIgnoresOtherCallers() throws {
        let bundleURL = try makeBundleOnDisk(withPrimerTrimSidecar: true)

        let explicit = VariantsCommand.CallSubcommand.resolveIvarPrimerTrimAttestation(
            bundleURL: bundleURL, alignmentTrackID: "aln-1", caller: .ivar, explicitlyConfirmed: true
        )
        XCTAssertTrue(explicit.confirmed)
        XCTAssertNil(explicit.message, "an explicit flag needs no attestation message")

        let lofreq = VariantsCommand.CallSubcommand.resolveIvarPrimerTrimAttestation(
            bundleURL: bundleURL, alignmentTrackID: "aln-1", caller: .lofreq, explicitlyConfirmed: false
        )
        XCTAssertFalse(lofreq.confirmed)

        let unknownTrack = VariantsCommand.CallSubcommand.resolveIvarPrimerTrimAttestation(
            bundleURL: bundleURL, alignmentTrackID: "missing", caller: .ivar, explicitlyConfirmed: false
        )
        XCTAssertFalse(unknownTrack.confirmed)
    }

    private func makeBundleOnDisk(withPrimerTrimSidecar: Bool, at location: URL? = nil) throws -> URL {
        let bundleURL = location ?? tempDir.appendingPathComponent("OnDisk.lungfishref", isDirectory: true)
        let bamURL = bundleURL.appendingPathComponent("alignments/sample.sorted.bam")
        try FileManager.default.createDirectory(at: bamURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("bam".utf8).write(to: bamURL)
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "OnDisk",
            identifier: "bundle.ondisk",
            source: SourceInfo(organism: "Virus", assembly: "TestAssembly", database: "Test"),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln-1",
                    name: "Sample BAM",
                    format: .bam,
                    sourcePath: "alignments/sample.sorted.bam",
                    indexPath: "alignments/sample.sorted.bam.bai"
                )
            ]
        )
        try manifest.save(to: bundleURL)
        if withPrimerTrimSidecar {
            let provenance = BAMPrimerTrimProvenance(
                operation: "primer-trim",
                primerScheme: BAMPrimerTrimProvenance.PrimerSchemeRef(
                    bundleName: "ARTIC v4.1",
                    bundleSource: "bundled",
                    bundleVersion: "4.1",
                    canonicalAccession: "MN908947.3"
                ),
                sourceBAMRelativePath: "alignments/source.bam",
                ivarVersion: "1.4.4",
                ivarTrimArgs: ["-e"],
                timestamp: Date(timeIntervalSince1970: 1_700_000_000)
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(provenance).write(to: PrimerTrimProvenanceLoader.sidecarURL(forBAMAt: bamURL))
        }
        return bundleURL
    }

    func testCallSubcommandAcceptsBcftoolsCallerAndPassesRequestToRuntime() async throws {
        let capture = CapturedVariantRequest()
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "bcftools",
            "--extra-args", "-P 0.001",
            "--format", "json",
        ])
        let runtime = try makeRuntime(onPreflight: { request in
            capture.request = request
        })

        _ = try await command.executeForTesting(runtime: runtime) { _ in }

        XCTAssertEqual(capture.request?.caller.rawValue, "bcftools")
        XCTAssertEqual(capture.request?.advancedArguments, ["-P", "0.001"])
        XCTAssertNil(capture.request?.ploidy, "Omitting --ploidy leaves the pipeline to derive it from the bundle")
    }

    func testCallSubcommandPassesExplicitPloidyToRuntime() async throws {
        let capture = CapturedVariantRequest()
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "bcftools",
            "--ploidy", "2",
            "--format", "json",
        ])
        let runtime = try makeRuntime(onPreflight: { request in
            capture.request = request
        })

        _ = try await command.executeForTesting(runtime: runtime) { _ in }

        XCTAssertEqual(capture.request?.ploidy, .diploid)
    }

    func testCallSubcommandRejectsPloidyInExtraArgsForBcftools() async throws {
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "bcftools",
            "--extra-args", "--ploidy 1",
            "--format", "json",
        ])
        let runtime = try makeRuntime(onPreflight: { _ in })

        do {
            _ = try await command.executeForTesting(runtime: runtime) { _ in }
            XCTFail("Expected --ploidy in --extra-args to be rejected")
        } catch let error as ValidationError {
            XCTAssertEqual(error.message, VariantCallingPloidy.reservedExtraArgumentMessage)
        }
    }

    func testCallSubcommandRejectsPloidyOutsideOneOrTwoAndForOtherCallers() async throws {
        let runtime = try makeRuntime(onPreflight: { _ in })

        let badValue = try VariantsCommand.CallSubcommand.parse([
            "call", "--bundle", callBundleURL.path, "--alignment-track", "aln-1",
            "--caller", "bcftools", "--ploidy", "3", "--format", "json",
        ])
        do {
            _ = try await badValue.executeForTesting(runtime: runtime) { _ in }
            XCTFail("Expected --ploidy 3 to be rejected")
        } catch let error as ValidationError {
            XCTAssertTrue(error.message.contains("1 (haploid) or 2 (diploid)"), error.message)
        }

        let wrongCaller = try VariantsCommand.CallSubcommand.parse([
            "call", "--bundle", callBundleURL.path, "--alignment-track", "aln-1",
            "--caller", "lofreq", "--ploidy", "2", "--format", "json",
        ])
        do {
            _ = try await wrongCaller.executeForTesting(runtime: runtime) { _ in }
            XCTFail("Expected --ploidy to be rejected for LoFreq")
        } catch let error as ValidationError {
            XCTAssertTrue(error.message.contains("applies only to --caller bcftools"), error.message)
        }
    }

    func testCallSubcommandAcceptsClair3CallerAndModel() async throws {
        let capture = CapturedVariantRequest()
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "clair3",
            "--medaka-model", "r1041_e82_400bps_sup_v5.0.0",
            "--extra-args", "--enable_phasing",
            "--format", "json",
        ])
        let runtime = try makeRuntime(onPreflight: { request in
            capture.request = request
        })

        _ = try await command.executeForTesting(runtime: runtime) { _ in }

        XCTAssertEqual(capture.request?.caller.rawValue, "clair3")
        XCTAssertEqual(capture.request?.medakaModel, "r1041_e82_400bps_sup_v5.0.0")
        XCTAssertEqual(capture.request?.advancedArguments, ["--enable_phasing"])
    }

    func testCallSubcommandPassesPlatformThroughForClair3() async throws {
        let capture = CapturedVariantRequest()
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "clair3",
            "--platform", "hifi",
            "--format", "json",
        ])
        let runtime = try makeRuntime(onPreflight: { request in
            capture.request = request
        })

        _ = try await command.executeForTesting(runtime: runtime) { _ in }

        XCTAssertEqual(capture.request?.platform, .hifi)
        XCTAssertNil(capture.request?.medakaModel, "Clair3 no longer needs a model name; the platform default is used")
    }

    func testCallSubcommandRejectsUnknownPlatformAndPlatformForShortReadCallers() async throws {
        let unknown = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "clair3",
            "--platform", "iontorrent",
            "--format", "json",
        ])
        let runtime = try makeRuntime()
        do {
            _ = try await unknown.executeForTesting(runtime: runtime) { _ in }
            XCTFail("Expected an unknown --platform to be rejected")
        } catch let error as ValidationError {
            XCTAssertTrue(error.message.contains("ont, hifi, ilmn"), error.message)
        }

        let wrongCaller = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "lofreq",
            "--platform", "ont",
            "--format", "json",
        ])
        do {
            _ = try await wrongCaller.executeForTesting(runtime: runtime) { _ in }
            XCTFail("Expected --platform to be rejected for LoFreq")
        } catch let error as ValidationError {
            XCTAssertTrue(error.message.contains("applies only to --caller medaka or clair3"), error.message)
        }
    }

    func testPhaseSubcommandDryRunWritesCommandPlanAndProvenance() async throws {
        let reference = try write("ref.fa", contents: ">chr1\nACGT\n", in: tempDir)
        let bam = try write("sample.bam", contents: "bam-bytes", in: tempDir)
        let outputVCF = tempDir.appendingPathComponent("phased.vcf.gz")
        let outputDir = tempDir.appendingPathComponent("phase-plan", isDirectory: true)
        let command = try VariantsCommand.PhaseSubcommand.parse([
            "phase",
            "--reference", reference.path,
            "--bam", bam.path,
            "--output-vcf", outputVCF.path,
            "--output-dir", outputDir.path,
            "--threads", "4",
            "--extra-gatk-args", "--sample-ploidy 1",
            "--extra-whatshap-args", "--ignore-read-groups",
        ])
        var lines: [String] = []

        try await command.executeForTesting { lines.append($0) }

        let planURL = outputDir.appendingPathComponent("phased-variant-command-plan.json")
        let provenanceURL = outputDir.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let planJSON = try String(contentsOf: planURL, encoding: .utf8)
        let provenance = try decodeProvenance(at: provenanceURL)

        XCTAssertTrue(lines.contains { $0.contains("gatk HaplotypeCaller") })
        XCTAssertTrue(lines.contains { $0.contains("whatshap phase") })
        XCTAssertTrue(planJSON.contains(#""workflowName" : "lungfish variants phase""#))
        XCTAssertTrue(planJSON.contains("whatshap phase"))
        XCTAssertEqual(provenance.name, "lungfish variants phase")
        XCTAssertEqual(provenance.parameters["packIDs"]?.stringValue, "gatk-core,phasing")
        XCTAssertEqual(provenance.steps.first?.outputs.first?.path, planURL.path)
        // A dry run plans two outputs and does not create them, so they have no checksum or size.
        XCTAssertEqual(
            try BareRunWriterParity.strictFindings(
                sidecar: provenanceURL,
                knownGaps: ["Missing checksum or size for 2 file descriptors: gatk-unphased.vcf.gz, phased.vcf.gz."]
            ),
            []
        )
    }

    func testPhaseSubcommandExecuteRecordsToolStepsAndFinalOutputChecksums() async throws {
        let reference = try write("ref.fa", contents: ">chr1\nACGT\n", in: tempDir)
        let bam = try write("sample.bam", contents: "bam-bytes", in: tempDir)
        let outputVCF = tempDir.appendingPathComponent("phased.vcf.gz")
        let outputDir = tempDir.appendingPathComponent("phase-execute", isDirectory: true)
        let command = try VariantsCommand.PhaseSubcommand.parse([
            "phase",
            "--execute",
            "--reference", reference.path,
            "--bam", bam.path,
            "--output-vcf", outputVCF.path,
            "--output-dir", outputDir.path,
            "--threads", "2",
        ])
        var executedCommands: [PhasedVariantCommand] = []
        let runtime = VariantsCommand.PhaseRuntime { phaseCommand in
            executedCommands.append(phaseCommand)
            switch phaseCommand.executable {
            case "gatk":
                let outputPath = try XCTUnwrap(argument(after: "-O", in: phaseCommand.arguments))
                try "unphased-vcf\n".write(to: URL(fileURLWithPath: outputPath), atomically: true, encoding: .utf8)
            case "whatshap":
                let outputPath = try XCTUnwrap(argument(after: "-o", in: phaseCommand.arguments))
                try "phased-vcf\n".write(to: URL(fileURLWithPath: outputPath), atomically: true, encoding: .utf8)
            default:
                XCTFail("Unexpected phased variant command: \(phaseCommand.executable)")
            }
            return VariantsCommand.PhaseToolResult(
                stdout: "\(phaseCommand.executable) stdout",
                stderr: "\(phaseCommand.executable) stderr",
                exitCode: 0
            )
        }
        var lines: [String] = []

        try await command.executeForTesting(runtime: runtime) { lines.append($0) }

        let planURL = outputDir.appendingPathComponent("phased-variant-command-plan.json")
        let unphasedVCF = outputDir.appendingPathComponent("gatk-unphased.vcf.gz")
        let provenance = try decodeProvenance(at: outputDir.appendingPathComponent(ProvenanceRecorder.provenanceFilename))
        XCTAssertEqual(executedCommands.map(\.executable), ["gatk", "whatshap"])
        XCTAssertTrue(lines.contains("Phased variant calling complete."))

        let gatkStep = try XCTUnwrap(provenance.steps.first { $0.toolName == "gatk" })
        XCTAssertEqual(gatkStep.exitCode, 0)
        XCTAssertNotNil(gatkStep.wallTime)
        XCTAssertEqual(gatkStep.stderr, "gatk stderr")
        XCTAssertTrue(gatkStep.command.contains("HaplotypeCaller"))
        XCTAssertTrue(gatkStep.outputs.contains { output in
            output.path == unphasedVCF.path
                && output.sha256 != nil
                && (output.sizeBytes ?? 0) > 0
        })

        let whatsHapStep = try XCTUnwrap(provenance.steps.first { $0.toolName == "whatshap" })
        XCTAssertEqual(whatsHapStep.exitCode, 0)
        XCTAssertNotNil(whatsHapStep.wallTime)
        XCTAssertEqual(whatsHapStep.stderr, "whatshap stderr")
        XCTAssertTrue(whatsHapStep.command.contains("phase"))
        XCTAssertTrue(whatsHapStep.outputs.contains { output in
            output.path == outputVCF.path
                && output.sha256 != nil
                && (output.sizeBytes ?? 0) > 0
        })

        XCTAssertEqual(provenance.steps.last?.toolName, "lungfish variants phase")
        XCTAssertTrue(provenance.steps.last?.outputs.contains { $0.path == planURL.path } == true)
        XCTAssertEqual(
            try BareRunWriterParity.strictFindings(
                sidecar: outputDir.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
            ),
            []
        )
    }

    func testCallSubcommandKeepsAdvancedOptionsAliasForExistingScripts() throws {
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "bcftools",
            "--advanced-options", "--ploidy 1",
            "--format", "json",
        ])

        XCTAssertEqual(command.advancedOptions, "--ploidy 1")
    }

    func testCallSubcommandEmitsRunCompleteJSON() async throws {
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "lofreq",
            "--format", "json",
        ])
        let runtime = try makeRuntime()
        var lines: [String] = []

        _ = try await command.executeForTesting(runtime: runtime) { lines.append($0) }

        XCTAssertTrue(lines.contains { $0.contains(#""event":"complete""#) })
        XCTAssertTrue(lines.contains { $0.contains("trackID=vc-1") })
    }

    func testImportCompleteJSONOmitsTransientDatabasePath() async throws {
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "lofreq",
            "--format", "json",
        ])
        let runtime = try makeRuntime()
        var lines: [String] = []

        _ = try await command.executeForTesting(runtime: runtime) { lines.append($0) }

        let events = lines.compactMap(decodeCLIEvent)

        // The "importComplete" step (staging SQLite import) becomes a plain
        // `.log` line: its transient staging database path must never appear
        // anywhere on the wire, only the final attached database path in the
        // terminal `.complete` event's outputs.
        for event in events {
            if case let .log(_, message) = event {
                XCTAssertFalse(message.contains(".sqlite"), "Transient staging database path leaked into a log line: \(message)")
            }
        }

        guard case let .complete(outputs, message)? = events.last else {
            return XCTFail("Expected a terminal complete event")
        }
        XCTAssertFalse(outputs.isEmpty, "runComplete must report the final database/VCF/tabix paths")
        XCTAssertTrue(message?.contains("trackID=") == true)
    }

    func testCallSubcommandUsesSystemTempStagingForBundlePathsWithSpaces() async throws {
        let spacedBundleURL = tempDir
            .appendingPathComponent("Project With Spaces.lungfish", isDirectory: true)
            .appendingPathComponent("Downloads", isDirectory: true)
            .appendingPathComponent("NC_045512.lungfishref", isDirectory: true)
        _ = try makeBundleOnDisk(withPrimerTrimSidecar: false, at: spacedBundleURL)
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", spacedBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "lofreq",
            "--format", "json",
        ])
        let capture = CapturedVariantStaging()
        let runtime = try makeRuntime { context in
            capture.root = context.stagingRoot
            capture.marker = ProjectTempDirectory.readMarker(from: context.stagingRoot)
        }
        var lines: [String] = []

        _ = try await command.executeForTesting(runtime: runtime) { lines.append($0) }

        let stagingRoot = try XCTUnwrap(capture.root)
        XCTAssertFalse(stagingRoot.path.contains("Project With Spaces.lungfish"))
        XCTAssertEqual(capture.marker?.policy, .systemOnly)
        XCTAssertTrue(lines.contains { $0.contains(#""event":"complete""#) })
    }

    func testCallSubcommandEmitsRunFailedJSON() async throws {
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "medaka",
            "--format", "json",
        ])
        let runtime = VariantsCommand.Runtime(
            preflight: { _ in
                throw BAMVariantCallingPreflightError.medakaRequiresModelMetadata
            },
            runPipeline: { _, _, _ in
                XCTFail("Pipeline should not run when preflight fails")
                fatalError("unreachable")
            },
            importSQLite: { _, _ in
                XCTFail("Import should not run when preflight fails")
                fatalError("unreachable")
            },
            attachTrack: { _ in
                XCTFail("Attach should not run when preflight fails")
                fatalError("unreachable")
            }
        )
        var lines: [String] = []

        await XCTAssertThrowsErrorAsync(
            try await command.executeForTesting(runtime: runtime) { lines.append($0) }
        )

        XCTAssertTrue(lines.contains { $0.contains(#""event":"failed""#) })
        XCTAssertTrue(lines.contains { $0.contains("Medaka requires ONT model metadata") })
    }

    // MARK: - The stream and the result of a call (Phase 2.6 lane C6)

    /// The event stream of a call, step by step. A step before the caller workflow is a log line,
    /// the caller workflow reports its own progress, and the completion names `[database, vcf,
    /// tbi]` in that order, which an app that finds a file by its place reads.
    func testCallEmitsItsStepsInOrderAndCompletesWithItsOutputsInVersion1Order() async throws {
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", callBundleURL.path,
            "--alignment-track", "aln-1",
            "--caller", "lofreq",
            "--format", "json",
        ])
        let runtime = try makeRuntime(onRunPipeline: { context in
            context.emitStageProgress(0.45, "Running LoFreq")
        })
        var lines: [String] = []

        _ = try await command.executeForTesting(runtime: runtime) { lines.append($0) }

        let decoder = CLIEventLineDecoder()
        let events = try lines.map { try XCTUnwrap(try decoder.decode(line: $0), $0) }
        let name = "Sample BAM \u{2022} LoFreq"
        XCTAssertEqual(events, [
            .start(message: "Starting LoFreq variant calling"),
            .log(level: .info, message: "Checking bundle and alignment inputs"),
            .log(level: .info, message: "Preflight checks passed"),
            .log(level: .info, message: "Running caller workflow"),
            .progress(fraction: 0.45, message: "Running LoFreq"),
            .log(level: .info, message: "Caller workflow completed"),
            .log(level: .info, message: "Importing normalized variants into SQLite"),
            .log(level: .info, message: "Imported 2 variants into SQLite"),
            .log(level: .info, message: "Attaching variant track to bundle"),
            .log(level: .info, message: "trackID=vc-1 trackName=\(name): Attached variant track \(name)"),
            .complete(
                outputs: [
                    tempDir.appendingPathComponent("variants.db").path,
                    tempDir.appendingPathComponent("variants.vcf.gz").path,
                    tempDir.appendingPathComponent("variants.vcf.gz.tbi").path,
                ],
                message: "trackID=vc-1 trackName=\(name)"
            ),
        ])
    }

    /// With the real attach service, the called VCF lands in the bundle's `variants` folder with
    /// its index and database, its track is in the manifest, and the record that describes it is
    /// the one a lookup from the VCF finds.
    func testTheCalledVCFReachesItsBundleTrackAndManifestEntryWithItsRecordFound() async throws {
        let bundle = try makeAttachableBundle()
        let staged = try makeStagedArtifacts()
        let command = try VariantsCommand.CallSubcommand.parse([
            "call",
            "--bundle", bundle.path,
            "--alignment-track", "aln-1",
            "--caller", "lofreq",
            "--name", "Sample LoFreq",
            "--format", "json",
        ])
        let manifest = try BundleManifest.load(from: bundle)
        let runtime = VariantsCommand.Runtime(
            preflight: { _ in
                BAMVariantCallingPreflightResult(
                    manifest: manifest,
                    alignmentTrack: manifest.alignments[0],
                    genome: try XCTUnwrap(manifest.genome),
                    alignmentURL: bundle.appendingPathComponent("alignments/sample.sorted.bam"),
                    alignmentIndexURL: bundle.appendingPathComponent("alignments/sample.sorted.bam.bai"),
                    referenceFASTAURL: bundle.appendingPathComponent("genome/sequence.fa.gz"),
                    referenceFAIURL: bundle.appendingPathComponent("genome/sequence.fa.gz.fai"),
                    bamReferenceSequences: [
                        SAMParser.ReferenceSequence(name: "chr1", length: 20, md5: nil, assembly: nil, uri: nil, species: nil)
                    ],
                    referenceNameMap: ["chr1": "chr1"],
                    contigValidation: .exactMatch
                )
            },
            runPipeline: { _, _, _ in
                ViralVariantCallingPipelineResult(
                    normalizedVCFURL: staged.vcfURL,
                    stagedVCFGZURL: staged.vcfGZURL,
                    stagedTabixURL: staged.tbiURL,
                    referenceFASTAURL: bundle.appendingPathComponent("genome/sequence.fa.gz"),
                    referenceFASTASHA256: "reference-sha",
                    callerVersion: "2.1.5",
                    callerParametersJSON: #"{"caller":"lofreq"}"#
                )
            },
            importSQLite: { _, _ in
                VariantSQLiteImportResult(
                    databaseURL: staged.dbURL,
                    variantCount: 2,
                    didResumeIndexBuild: false,
                    didResumeMaterialization: false
                )
            },
            attachTrack: { request in
                try await BundleVariantTrackAttachmentService().attach(request: request)
            }
        )
        var lines: [String] = []

        _ = try await command.executeForTesting(runtime: runtime) { lines.append($0) }

        let decoder = CLIEventLineDecoder()
        let completion = try XCTUnwrap(try lines.last.flatMap { try decoder.decodeLine($0) })
        guard case let .complete(outputs, message)? = completion.event else {
            return XCTFail("Expected a terminal complete event")
        }
        let trackID = try XCTUnwrap(
            message?.split(separator: " ").first { $0.hasPrefix("trackID=") }.map { String($0.dropFirst("trackID=".count)) }
        )
        let variants = bundle.appendingPathComponent("variants", isDirectory: true)
        let databaseURL = variants.appendingPathComponent("\(trackID).db")
        let vcfURL = variants.appendingPathComponent("\(trackID).vcf.gz")
        let tabixURL = variants.appendingPathComponent("\(trackID).vcf.gz.tbi")
        XCTAssertEqual(outputs, [databaseURL.path, vcfURL.path, tabixURL.path], "The order a version 1 runner reads")
        for url in [databaseURL, vcfURL, tabixURL] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) is in the bundle")
        }
        for url in [staged.vcfGZURL, staged.tbiURL, staged.dbURL] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) was moved out of staging")
        }

        let track = try XCTUnwrap(BundleManifest.load(from: bundle).variants.first { $0.id == trackID })
        XCTAssertEqual(track.name, "Sample LoFreq")
        XCTAssertEqual(track.path, "variants/\(trackID).vcf.gz")
        XCTAssertEqual(track.indexPath, "variants/\(trackID).vcf.gz.tbi")
        XCTAssertEqual(track.databasePath, "variants/\(trackID).db")
        XCTAssertEqual(track.variantCount, 2)
        XCTAssertEqual(VariantDatabase.metadataValue(at: databaseURL, key: "source_alignment_track_id"), "aln-1")

        let found = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: vcfURL), "The record of the called VCF is found")
        XCTAssertEqual(found.sidecarURL.lastPathComponent, "\(trackID).lungfish-provenance.json")
        XCTAssertTrue(
            found.envelope.steps.flatMap(\.outputs).contains { $0.path == vcfURL.path },
            "The record names the VCF in the bundle as an output"
        )

        // The completion types the same three files in the same order, and each names the record.
        XCTAssertEqual(completion.artifacts.map(\.path), outputs)
        XCTAssertEqual(completion.artifacts.map(\.role), ["variants-database", "variants", "variants-index"])
        XCTAssertEqual(completion.artifacts.map(\.kind), ["variant-database", "vcf", "tbi"])
        XCTAssertEqual(
            completion.artifacts.map(\.provenancePath),
            Array(repeating: found.sidecarURL.path, count: 3),
            "Each artifact names the record that the lookup from the VCF finds"
        )
    }

    /// Sweep 2026-11-28 lane P1. A call that names its alignment track by display name passes the preflight, which
    /// resolves the name, and the attach step must then reach that same track in the manifest. The caller steps are
    /// stand-ins and the attach is the real service. The walk saw `Alignment track was not found in the bundle
    /// manifest: <display name>` at `Attaching variant track to bundle`.
    func testACallByDisplayNameAttachesToTheTrackThePreflightResolved() async throws {
        let (bundle, track) = try await callAttachingToAlignmentTrack(named: "Sample BAM")

        let database = bundle.appendingPathComponent(try XCTUnwrap(track.databasePath))
        XCTAssertEqual(VariantDatabase.metadataValue(at: database, key: "source_alignment_track_id"), "aln-1")
        XCTAssertEqual(VariantDatabase.metadataValue(at: database, key: "source_alignment_track_name"), "Sample BAM")
    }

    /// The same call by the track's identifier, which the app always sends, as the control of the test above.
    func testACallByIdentifierAttachesToThatTrack() async throws {
        let (bundle, track) = try await callAttachingToAlignmentTrack(named: "aln-1")

        let database = bundle.appendingPathComponent(try XCTUnwrap(track.databasePath))
        XCTAssertEqual(VariantDatabase.metadataValue(at: database, key: "source_alignment_track_id"), "aln-1")
    }

    /// Runs `variants call` on `makeAttachableBundle()` with `--alignment-track` set to `requested`, through the real
    /// attach service, and returns the bundle with the variant track the call added. The stand-in preflight finds the
    /// track by the identifier it is given, as the real one does.
    private func callAttachingToAlignmentTrack(named requested: String) async throws -> (bundle: URL, track: VariantTrackInfo) {
        let bundle = try makeAttachableBundle()
        let staged = try makeStagedArtifacts()
        let manifest = try BundleManifest.load(from: bundle)
        let genome = try XCTUnwrap(manifest.genome)
        let command = try VariantsCommand.CallSubcommand.parse([
            "call", "--bundle", bundle.path, "--alignment-track", requested,
            "--caller", "lofreq", "--name", "Sample LoFreq", "--format", "json",
        ])
        let runtime = VariantsCommand.Runtime(
            preflight: { request in
                BAMVariantCallingPreflightResult(
                    manifest: manifest,
                    alignmentTrack: try XCTUnwrap(manifest.alignments.first { $0.id == request.alignmentTrackID }),
                    genome: genome,
                    alignmentURL: bundle.appendingPathComponent("alignments/sample.sorted.bam"),
                    alignmentIndexURL: bundle.appendingPathComponent("alignments/sample.sorted.bam.bai"),
                    referenceFASTAURL: bundle.appendingPathComponent("genome/sequence.fa.gz"),
                    referenceFAIURL: bundle.appendingPathComponent("genome/sequence.fa.gz.fai"),
                    bamReferenceSequences: [
                        SAMParser.ReferenceSequence(name: "chr1", length: 20, md5: nil, assembly: nil, uri: nil, species: nil)
                    ],
                    referenceNameMap: ["chr1": "chr1"],
                    contigValidation: .exactMatch
                )
            },
            runPipeline: { _, _, _ in
                ViralVariantCallingPipelineResult(
                    normalizedVCFURL: staged.vcfURL,
                    stagedVCFGZURL: staged.vcfGZURL,
                    stagedTabixURL: staged.tbiURL,
                    referenceFASTAURL: bundle.appendingPathComponent("genome/sequence.fa.gz"),
                    referenceFASTASHA256: "reference-sha",
                    callerVersion: "2.1.5",
                    callerParametersJSON: #"{"caller":"lofreq"}"#
                )
            },
            importSQLite: { _, _ in
                VariantSQLiteImportResult(
                    databaseURL: staged.dbURL,
                    variantCount: 2,
                    didResumeIndexBuild: false,
                    didResumeMaterialization: false
                )
            },
            attachTrack: { request in
                try await BundleVariantTrackAttachmentService().attach(request: request)
            }
        )

        _ = try await command.executeForTesting(runtime: runtime) { _ in }

        let track = try XCTUnwrap(BundleManifest.load(from: bundle).variants.first)
        return (bundle, track)
    }

    /// Only the completion carries artifacts. Every other line of a call is a plain event.
    func testOnlyTheCompletionOfACallCarriesArtifacts() async throws {
        let command = try VariantsCommand.CallSubcommand.parse([
            "call", "--bundle", callBundleURL.path, "--alignment-track", "aln-1", "--caller", "lofreq", "--format", "json",
        ])
        var lines: [String] = []

        _ = try await command.executeForTesting(runtime: try makeRuntime()) { lines.append($0) }

        let decoder = CLIEventLineDecoder()
        let envelopes = try lines.map { try XCTUnwrap(try decoder.decodeLine($0), $0) }
        XCTAssertTrue(envelopes.dropLast().allSatisfy { $0.artifacts.isEmpty })
        XCTAssertEqual(envelopes.last?.artifacts.count, 3)
        XCTAssertTrue(envelopes.allSatisfy { $0.schemaVersion == 2 }, "Every line carries the schema version")
    }

    private func makeAttachableBundle() throws -> URL {
        let bundle = tempDir.appendingPathComponent("Attach.lungfishref", isDirectory: true)
        let genome = bundle.appendingPathComponent("genome", isDirectory: true)
        let alignments = bundle.appendingPathComponent("alignments", isDirectory: true)
        try FileManager.default.createDirectory(at: genome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: alignments, withIntermediateDirectories: true)
        try ">chr1\nACGTACGTACGTACGTACGT\n".write(to: genome.appendingPathComponent("sequence.fa.gz"), atomically: true, encoding: .utf8)
        try "chr1\t20\t6\t20\t21\n".write(to: genome.appendingPathComponent("sequence.fa.gz.fai"), atomically: true, encoding: .utf8)
        try Data("bam".utf8).write(to: alignments.appendingPathComponent("sample.sorted.bam"))
        try Data("bai".utf8).write(to: alignments.appendingPathComponent("sample.sorted.bam.bai"))
        try BundleManifest(
            formatVersion: "1.0",
            name: "Attach",
            identifier: "bundle.attach",
            source: SourceInfo(organism: "Virus", assembly: "TestAssembly", database: "Test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa.gz",
                indexPath: "genome/sequence.fa.gz.fai",
                totalLength: 20,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 20, offset: 6, lineBases: 20, lineWidth: 21, aliases: [])]
            ),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln-1",
                    name: "Sample BAM",
                    format: .bam,
                    sourcePath: "alignments/sample.sorted.bam",
                    indexPath: "alignments/sample.sorted.bam.bai",
                    checksumSHA256: "bam-sha-256"
                )
            ]
        ).save(to: bundle)
        return bundle
    }

    /// The files a caller leaves in staging, with a real variant database for two records. The
    /// compressed VCF and its index are placeholders, which the attach service only moves.
    private func makeStagedArtifacts() throws -> (vcfURL: URL, vcfGZURL: URL, tbiURL: URL, dbURL: URL) {
        let staging = tempDir.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let vcfURL = staging.appendingPathComponent("staged.vcf")
        let vcfGZURL = staging.appendingPathComponent("staged.vcf.gz")
        let tbiURL = staging.appendingPathComponent("staged.vcf.gz.tbi")
        let dbURL = staging.appendingPathComponent("staged.db")
        try """
        ##fileformat=VCFv4.3
        ##contig=<ID=chr1,length=20>
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t2\tvar1\tA\tG\t50\tPASS\tAF=0.5
        chr1\t5\tvar2\tC\tT\t45\tPASS\tAF=0.4
        """.write(to: vcfURL, atomically: true, encoding: .utf8)
        try Data("placeholder-vcfgz".utf8).write(to: vcfGZURL)
        try Data("placeholder-tabix".utf8).write(to: tbiURL)
        try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL, importSemantics: .viralFrequency)
        return (vcfURL, vcfGZURL, tbiURL, dbURL)
    }

    /// ANNOT-EXPORT-2 (BIO-EXPORT-MISSING-TRACK-17 row 5). The words the run reports about itself, such as iVar's codon
    /// merging being off because an annotation database could not be read, reach standard error and the completion.
    func testCallShowsTheRunsNotesOnStandardErrorAndInTheCompletion() async throws {
        let note = "Codon merging was off for this run, because the annotation database of Genes, the bundle's first "
            + "annotation track, is missing or cannot be read. So its calls carry no codon or amino-acid change. "
            + "Reopen the bundle, and if this repeats, import those annotations again. Then call variants again."
        let command = try VariantsCommand.CallSubcommand.parse([
            "call", "--bundle", callBundleURL.path, "--alignment-track", "aln-1", "--caller", "lofreq", "--format", "json",
        ])
        var lines: [String] = []
        let runtime = try makeRuntime(notes: [note])

        let run = try await StandardErrorCapture.run {
            try await command.executeForTesting(runtime: runtime) { lines.append($0) }
        }

        XCTAssertTrue(run.standardError.contains("warning: " + note), "the note reaches standard error. \(run.standardError)")
        let completion = try XCTUnwrap(lines.last)
        XCTAssertTrue(completion.contains("notes="), "the completion carries the note. \(completion)")
        XCTAssertTrue(completion.contains("Codon merging was off for this run"), completion)
    }

    private func makeRuntime(
        onRunPipeline: (@Sendable (VariantsCommand.CallContext) -> Void)? = nil,
        onPreflight: (@Sendable (BundleVariantCallingRequest) -> Void)? = nil,
        notes: [String] = []
    ) throws -> VariantsCommand.Runtime {
        let bundleURL = tempDir.appendingPathComponent("Bundle.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let finalVCFURL = tempDir.appendingPathComponent("variants.vcf.gz")
        let finalTBIURL = tempDir.appendingPathComponent("variants.vcf.gz.tbi")
        let finalDBURL = tempDir.appendingPathComponent("variants.db")
        try Data("vcf".utf8).write(to: finalVCFURL)
        try Data("tbi".utf8).write(to: finalTBIURL)
        try Data("db".utf8).write(to: finalDBURL)

        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Bundle",
            identifier: "bundle.test",
            source: SourceInfo(organism: "Virus", assembly: "TestAssembly", database: "Test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa.gz",
                indexPath: "genome/sequence.fa.gz.fai",
                totalLength: 20,
                chromosomes: [
                    ChromosomeInfo(name: "chr1", length: 20, offset: 6, lineBases: 20, lineWidth: 21, aliases: [])
                ],
                md5Checksum: nil
            ),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln-1",
                    name: "Sample BAM",
                    format: .bam,
                    sourcePath: "alignments/sample.sorted.bam",
                    indexPath: "alignments/sample.sorted.bam.bai",
                    checksumSHA256: "bam-sha-256"
                )
            ]
        )
        let preflight = BAMVariantCallingPreflightResult(
            manifest: manifest,
            alignmentTrack: manifest.alignments[0],
            genome: try XCTUnwrap(manifest.genome),
            alignmentURL: tempDir.appendingPathComponent("sample.sorted.bam"),
            alignmentIndexURL: tempDir.appendingPathComponent("sample.sorted.bam.bai"),
            referenceFASTAURL: tempDir.appendingPathComponent("reference.fa"),
            referenceFAIURL: tempDir.appendingPathComponent("reference.fa.fai"),
            bamReferenceSequences: [
                SAMParser.ReferenceSequence(name: "chr1", length: 20, md5: nil, assembly: nil, uri: nil, species: nil)
            ],
            referenceNameMap: ["chr1": "chr1"],
            contigValidation: .exactMatch
        )
        let pipelineResult = ViralVariantCallingPipelineResult(
            normalizedVCFURL: tempDir.appendingPathComponent("normalized.vcf"),
            stagedVCFGZURL: finalVCFURL,
            stagedTabixURL: finalTBIURL,
            referenceFASTAURL: tempDir.appendingPathComponent("reference.fa"),
            referenceFASTASHA256: "reference-sha",
            callerVersion: "1.0.0",
            callerParametersJSON: #"{"caller":"lofreq"}"#,
            notes: notes
        )
        let trackInfo = VariantTrackInfo(
            id: "vc-1",
            name: "Sample BAM • LoFreq",
            description: "LoFreq variants from Sample BAM",
            path: "variants/vc-1.vcf.gz",
            indexPath: "variants/vc-1.vcf.gz.tbi",
            databasePath: "variants/vc-1.db",
            variantType: .mixed,
            variantCount: 2,
            source: "LoFreq",
            version: "1.0.0"
        )

        return VariantsCommand.Runtime(
            preflight: { request in
                onPreflight?(request)
                return preflight
            },
            runPipeline: { _, _, context in
                onRunPipeline?(context)
                return pipelineResult
            },
            importSQLite: { _, _ in
                VariantSQLiteImportResult(
                    databaseURL: finalDBURL,
                    variantCount: 2,
                    didResumeIndexBuild: false,
                    didResumeMaterialization: false
                )
            },
            attachTrack: { _ in
                BundleVariantTrackAttachmentResult(
                    trackInfo: trackInfo,
                    finalVCFGZURL: finalVCFURL,
                    finalTabixURL: finalTBIURL,
                    finalDatabaseURL: finalDBURL
                )
            }
        )
    }

    private func makeVariantBundleFixture() throws -> URL {
        let bundleURL = tempDir.appendingPathComponent("Cohort.lungfishref", isDirectory: true)
        let variantsDir = bundleURL.appendingPathComponent("variants", isDirectory: true)
        try FileManager.default.createDirectory(at: variantsDir, withIntermediateDirectories: true)

        let vcfURL = tempDir.appendingPathComponent("cohort.vcf")
        let dbURL = variantsDir.appendingPathComponent("cohort.db")
        try cohortVCF.write(to: vcfURL, atomically: true, encoding: .utf8)
        try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL, parseGenotypes: true)

        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Cohort",
            identifier: "test.cohort",
            source: SourceInfo(organism: "Test", assembly: "TestAssembly", database: "Fixture"),
            genome: nil,
            variants: [
                VariantTrackInfo(
                    id: "cohort",
                    name: "Cohort",
                    path: "variants/cohort.vcf.gz",
                    indexPath: "variants/cohort.vcf.gz.tbi",
                    databasePath: "variants/cohort.db",
                    variantType: .mixed,
                    variantCount: 3,
                    source: "Fixture"
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: bundleURL.appendingPathComponent(BundleManifest.filename))
        return bundleURL
    }

    private var cohortVCF: String {
        """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">
        ##FORMAT=<ID=DP,Number=1,Type=Integer,Description="Depth">
        ##FORMAT=<ID=AD,Number=R,Type=Integer,Description="Allele depths">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tNA12878\tNA12879
        chr1\t100\trs100\tA\tG\t60\tPASS\t.\tGT:DP:AD\t1/1:35:0,35\t0/1:32:16,16
        chr1\t200\trs200\tC\tT\t50\tPASS\t.\tGT:DP:AD\t0/1:20:10,10\t0/1:22:11,11
        chr1\t300\trs300\tG\tA\t70\tPASS\t.\tGT:DP:AD\t1/1:31:0,31\t1/1:34:0,34
        """
    }
}

private final class CapturedVariantStaging: @unchecked Sendable {
    var root: URL?
    var marker: ProjectTempDirectory.TempOriginMarker?
}

private final class CapturedVariantRequest: @unchecked Sendable {
    var request: BundleVariantCallingRequest?
}

private func decodeCLIEvent(_ line: String) -> CLIEvent? {
    guard let data = line.data(using: .utf8) else {
        return nil
    }
    return try? JSONDecoder().decode(CLIEvent.self, from: data)
}

private func write(_ name: String, contents: String, in directory: URL) throws -> URL {
    let url = directory.appendingPathComponent(name)
    try contents.write(to: url, atomically: true, encoding: .utf8)
    return url
}

private func argument(after flag: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: flag),
          arguments.indices.contains(arguments.index(after: index)) else {
        return nil
    }
    return arguments[arguments.index(after: index)]
}

private func decodeProvenance(at url: URL) throws -> WorkflowRun {
    return try ProvenanceEnvelopeReader.decodeCanonical(Data(contentsOf: url)).legacyWorkflowRun()
}

private func XCTAssertThrowsErrorAsync(
    _ expression: @autoclosure () async throws -> some Any,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        _ = try await expression()
        XCTFail("Expected expression to throw", file: file, line: line)
    } catch {
    }
}
