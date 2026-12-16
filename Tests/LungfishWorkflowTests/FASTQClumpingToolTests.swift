import XCTest
import LungfishCore
import LungfishIO
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class FASTQClumpingToolTests: XCTestCase {
    func testDefaultIsAuto() {
        XCTAssertEqual(ClumpingTool.default, .auto)
    }

    #if DEBUG
    /// `clumpifyHeapBytes` models a host of the size it is given. The debug heap pin (Phase 2.10 FX47 (i)) sizes the
    /// heap a run hands a tool and must not move that model.
    func testTheHeapPinDoesNotMoveTheBudgetOfAHypotheticalHost() {
        let name = ManagedJavaHeapPolicy.pinnedHeapVariable
        let previous = getenv(name).map { String(cString: $0) }
        setenv(name, "3", 1)
        defer { if let previous { setenv(name, previous, 1) } else { unsetenv(name) } }
        XCTAssertEqual(ClumpingTool.clumpifyHeapBytes(physicalMemoryBytes: 64 * Self.gib), 22 * Self.gib)
    }
    #endif

    func testRawValuesAreStableForCLIAndProvenance() {
        XCTAssertEqual(ClumpingTool.auto.rawValue, "auto")
        XCTAssertEqual(ClumpingTool.bbtools.rawValue, "bbtools")
        XCTAssertEqual(ClumpingTool.trimGalore.rawValue, "trim-galore")
        XCTAssertEqual(ClumpingTool.none.rawValue, "none")
    }

    func testTrimGaloreDisclosureWordingIsSharedAndOtherToolsHaveNone() {
        XCTAssertEqual(
            ClumpingTool.trimGalore.importSheetDisclosure,
            "Trim Galore also performs adapter detection/removal, quality trimming, and short-read filtering, and trims poly-G tails when it finds them in the reads."
        )
        XCTAssertEqual(
            ClumpingTool.trimGalore.operationNotice,
            "Trim Galore --clumpify also performs adapter/quality filtering and may remove short reads and poly-G tails when its own check finds them."
        )
        XCTAssertNil(ClumpingTool.auto.importSheetDisclosure)
        XCTAssertNil(ClumpingTool.bbtools.importSheetDisclosure)
        XCTAssertNil(ClumpingTool.none.importSheetDisclosure)
        XCTAssertNil(ClumpingTool.auto.operationNotice)
        XCTAssertNil(ClumpingTool.bbtools.operationNotice)
        XCTAssertNil(ClumpingTool.none.operationNotice)
    }

    /// IMPORT-POLYG-AUTO (BIO-POLYG item 5, ruling R1-BIO of 2026-11-16). Trim Galore 2.3.0 at import cuts poly-G tails
    /// it finds, and its report's `poly_g` says so, so the sheet's list of what it also does names poly-G.
    func testTrimGaloreDisclosureSaysItTrimsPolyGTails() throws {
        let disclosure = try XCTUnwrap(ClumpingTool.trimGalore.importSheetDisclosure)
        XCTAssertTrue(disclosure.contains("poly-G"), disclosure)
        XCTAssertTrue(disclosure.contains("and trims poly-G tails when it finds them in the reads"), disclosure)
    }

    /// IMPORT-POLYG-AUTO (BIO-POLYG item 5, ruling R1-BIO of 2026-11-16). The notice logged before a Trim Galore storage
    /// run says what the sheet says, that Trim Galore may also cut the poly-G tails its own check finds.
    func testTrimGaloreNoticeSaysItMayCutPolyGTails() throws {
        let notice = try XCTUnwrap(ClumpingTool.trimGalore.operationNotice)
        XCTAssertTrue(notice.contains("poly-G tails when its own check finds them"), notice)
    }

    /// C5 O49, D5: `auto` is one rule. It names BBTools clumpify at the clumpify heap, reads no estimate and compares no
    /// threshold, and its source is `default`.
    func testAutoChoosesBBToolsAtTheClumpifyHeapWithNoEstimate() {
        let resolution = ClumpingTool.auto.resolve(
            estimatedInputBytes: 10 * Self.gib,
            physicalMemoryBytes: 64 * Self.gib
        )

        XCTAssertEqual(resolution.requested, .auto)
        XCTAssertEqual(resolution.resolved, .bbtools)
        // ManagedJavaHeapPolicy: 35 % of 64 GB = 22 GB, so a second managed
        // tool (e.g. a 16 GB Kraken2 database) can be resident at the same time.
        XCTAssertEqual(resolution.clumpifyHeapBytes, 22 * Self.gib)
        XCTAssertNil(resolution.estimatedInputBytes, "auto reads no estimate, as the plan has none")
        XCTAssertNil(resolution.thresholdBytes, "auto compares nothing with half the heap")
        XCTAssertEqual(resolution.reason, ClumpingTool.automaticClumpifyReason)
        XCTAssertEqual(resolution.resolvedSource, .default)
    }

    /// C5 O49 (replaces the C4-4 D-6 skip): at a pinned 1 GB heap `auto` clumps at every size, below, at and above half the
    /// heap, since clumpify's groups=auto splits a large input to fit the heap. The pinned heap, not the host's memory,
    /// sets the heap.
    func testAutoAtAPinnedOneGBHeapClumpsAtEverySize() {
        let half: Int64 = 536_870_912
        for size in [349_495_473, half, half + 1, 20 * Self.gib] {
            let resolution = ClumpingTool.auto.resolve(estimatedInputBytes: size, physicalMemoryBytes: 64 * Self.gib, pinnedHeapGB: 1)
            XCTAssertEqual(resolution.resolved, .bbtools, "\(size)")
            XCTAssertEqual(resolution.clumpifyHeapBytes, Self.gib, "\(size)")
            XCTAssertEqual(resolution.reason, ClumpingTool.automaticClumpifyReason, "\(size)")
            XCTAssertNil(resolution.thresholdBytes, "\(size)")
        }
    }

    /// D8 B: platform first. Short reads and a caller that names no platform clump, ONT and PacBio clump nothing with a
    /// reason that cites the error rate, Unknown clumps nothing, and a named tool wins with source `option`.
    func testAutoIsDecidedPlatformFirstAndANamedToolWins() {
        for platform in [LungfishIO.SequencingPlatform?.none, .illumina, .element, .mgi, .ultima] {
            let resolution = ClumpingTool.auto.resolve(estimatedInputBytes: 1, physicalMemoryBytes: 64 * Self.gib, platform: platform)
            XCTAssertEqual(resolution.resolved, .bbtools, platform?.rawValue ?? "no platform")
            XCTAssertEqual(resolution.reason, ClumpingTool.automaticClumpifyReason)
        }
        for platform in [LungfishIO.SequencingPlatform.oxfordNanopore, .pacbio] {
            let resolution = ClumpingTool.auto.resolve(estimatedInputBytes: 1, physicalMemoryBytes: 64 * Self.gib, platform: platform)
            XCTAssertEqual(resolution.resolved, ClumpingTool.none, platform.rawValue)
            XCTAssertEqual(resolution.resolvedSource, .default, platform.rawValue)
            XCTAssertTrue(resolution.reason.contains("high error rate"), resolution.reason)
            XCTAssertFalse(resolution.reason.contains("costs time and memory"), resolution.reason)
        }
        let unknown = ClumpingTool.auto.resolve(estimatedInputBytes: 1, physicalMemoryBytes: 64 * Self.gib, platform: .unknown)
        XCTAssertEqual(unknown.resolved, ClumpingTool.none)
        XCTAssertEqual(unknown.reason, ClumpingTool.automaticUnknownPlatformReason)
        let named = ClumpingTool.bbtools.resolve(estimatedInputBytes: 1, physicalMemoryBytes: 64 * Self.gib, platform: .oxfordNanopore)
        XCTAssertEqual(named.resolved, .bbtools)
        XCTAssertEqual(named.resolvedSource, .option)
    }

    func testExplicitChoicesBypassAutoHeuristic() {
        XCTAssertEqual(ClumpingTool.bbtools.resolve(estimatedInputBytes: 100 * Self.gib, physicalMemoryBytes: 8 * Self.gib).resolved, .bbtools)
        XCTAssertEqual(ClumpingTool.trimGalore.resolve(estimatedInputBytes: 1, physicalMemoryBytes: 64 * Self.gib).resolved, .trimGalore)
        XCTAssertEqual(ClumpingTool.none.resolve(estimatedInputBytes: 1, physicalMemoryBytes: 64 * Self.gib).resolved, .none)
        let named = ClumpingTool.bbtools.resolve(estimatedInputBytes: 5, physicalMemoryBytes: 64 * Self.gib)
        XCTAssertEqual(named.estimatedInputBytes, 5, "a named tool keeps the size the caller measured")
        XCTAssertEqual(named.thresholdBytes, 11 * Self.gib)
        XCTAssertEqual(named.reason, "explicit clumping tool selection")
    }

    func testTrimGaloreArgumentsUseClumpifyAndMinimumTwoCores() {
        let input = URL(fileURLWithPath: "/data/sample.fastq.gz")
        let output = URL(fileURLWithPath: "/tmp/out")

        let args = FASTQIngestionPipeline.trimGaloreClumpifyArguments(
            inputFiles: [input],
            outputDirectory: output,
            pairingMode: .singleEnd,
            threads: 1,
            compressionLevel: .balanced,
            memoryBytes: 8 * Self.gib
        )

        XCTAssertTrue(args.contains("--clumpify"))
        XCTAssertFalse(args.contains("--gzip"))
        XCTAssertEqual(args[args.firstIndex(of: "--cores")! + 1], "2")
        XCTAssertEqual(args[args.firstIndex(of: "--compression")! + 1], "4")
        XCTAssertEqual(args[args.firstIndex(of: "--memory")! + 1], "8G")
        XCTAssertFalse(args.contains("--paired"))
    }

    func testTrimGaloreArgumentsMarkPairedEndInputs() {
        let args = FASTQIngestionPipeline.trimGaloreClumpifyArguments(
            inputFiles: [
                URL(fileURLWithPath: "/data/sample_R1.fastq.gz"),
                URL(fileURLWithPath: "/data/sample_R2.fastq.gz"),
            ],
            outputDirectory: URL(fileURLWithPath: "/tmp/out"),
            pairingMode: .pairedEnd,
            threads: 8,
            compressionLevel: .maximum,
            memoryBytes: 4 * Self.gib
        )

        XCTAssertTrue(args.contains("--paired"))
        XCTAssertEqual(args[args.firstIndex(of: "--cores")! + 1], "8")
        XCTAssertEqual(args[args.firstIndex(of: "--compression")! + 1], "9")
    }

    // MARK: - Lane F-TGCLUMP (owner 2026-12-15): a Trim Galore storage choice stays Trim Galore's

    /// A Trim Galore storage failure reads as Trim Galore's own, never as "Clumpify failed".
    func testATrimGaloreFailureNamesTrimGaloreAndNotClumpify() {
        let error = FASTQIngestionPipeline.trimGaloreIngestionError(
            PortableStorageError.storageFailed("Error: sequence and quality lengths differ"), heapGB: 8
        )
        let words = error.localizedDescription
        XCTAssertTrue(words.hasPrefix("Trim Galore failed"), words)
        XCTAssertTrue(words.contains("sequence and quality lengths differ"), words)
        XCTAssertFalse(words.localizedCaseInsensitiveContains("clumpify"), words)
    }

    /// A Trim Galore run that ran out of memory names the memory setting it ran with and the option that sets it.
    func testATrimGaloreOutOfMemoryNamesTheMemorySetting() {
        let error = FASTQIngestionPipeline.trimGaloreIngestionError(
            PortableStorageError.storageFailed("memory allocation of 4294967296 bytes failed"), heapGB: 8
        )
        guard case .outOfMemory(let sentence) = error else { return XCTFail("\(error)") }
        XCTAssertTrue(sentence.hasPrefix("Trim Galore ran out of memory"), sentence)
        XCTAssertTrue(sentence.contains("--memory 8G"), sentence)
        XCTAssertTrue(sentence.contains("--clumpify-heap-gb"), sentence)
        XCTAssertFalse(sentence.contains("clumpify.sh"), sentence)
        // Fix round 1 (SWIFT should-fix 1, Codex S3). The advice names the route its option exists on, since a run
        // folder import has no heap option, and a run folder rolls back every barcode, not one sample.
        XCTAssertTrue(sentence.contains("For a FASTQ file import on the command line, import fastq --clumpify-heap-gb 4"), sentence)
        XCTAssertFalse(sentence.contains("this sample"), sentence)
        guard case .outOfMemory(let atOne) = FASTQIngestionPipeline.trimGaloreIngestionError(
            PortableStorageError.storageFailed("memory allocation of 1048576 bytes failed"), heapGB: 1
        ) else { return XCTFail("a 1 GB run that ran out of memory is out of memory too") }
        XCTAssertFalse(atOne.contains("--clumpify-heap-gb"), "1 GB is the least, so no smaller value is advised: \(atOne)")
    }

    /// Fix round 1 (Codex S3). A cancel during Trim Galore storage stays a cancel. Any other error that is not the
    /// import's own says Trim Galore failed.
    func testACancelDuringTrimGaloreStaysACancel() {
        XCTAssertTrue(FASTQIngestionPipeline.trimGaloreRunError(CancellationError()) is CancellationError)
        let other = FASTQIngestionPipeline.trimGaloreRunError(NSError(domain: "tgclump", code: 7))
        guard case .trimGaloreFailed? = other as? FASTQIngestionError else { return XCTFail("\(other)") }
        let own = FASTQIngestionPipeline.trimGaloreRunError(FASTQIngestionError.toolNotFound("trim_galore"))
        guard case .toolNotFound? = own as? FASTQIngestionError else { return XCTFail("\(own)") }
    }

    /// Fix round 1 (Codex S2). The `import fastq` record keeps the binning the option named, so the replayed flag and
    /// the record agree, and says whether the stored reads received it, as the ONT record does. Trim Galore bins nothing.
    func testTheImportRecordSaysWhetherTheBinningReachedTheStoredReads() {
        let project = URL(fileURLWithPath: "/tmp/tgclump.lungfish", isDirectory: true)
        func applied(_ tool: ClumpingTool, ran binning: QualityBinningScheme) -> ParameterValue? {
            let config = FASTQBatchImporter.ImportConfig(
                projectDirectory: project, platform: .given(.illumina), qualityBinning: .fiveStep, clumpingTool: tool
            )
            let resolution = tool.resolve(estimatedInputBytes: 1, physicalMemoryBytes: 64 * Self.gib)
            let result = FASTQIngestionResult(
                outputFile: URL(fileURLWithPath: "/tmp/tgclump.fastq.gz"), wasClumpified: true, qualityBinning: binning,
                originalFilenames: ["a.fastq"], originalSizeBytes: 1, finalSizeBytes: 1, pairingMode: .singleEnd,
                requestedClumpingTool: tool, resolvedClumpingTool: tool, clumpingResolution: resolution, clumpifyHeapGB: 4
            )
            return FASTQBatchImporter.hostChoiceParameters(config: config, ingestionResult: result)["qualityBinningApplied"]
        }
        XCTAssertEqual(applied(.trimGalore, ran: QualityBinningScheme.none), .boolean(false))
        XCTAssertEqual(applied(.bbtools, ran: .fiveStep), .boolean(true))
    }

    /// Trim Galore's `--memory` is sized as the clumpify heap is: the heap `--clumpify-heap-gb` pins, otherwise
    /// `ManagedJavaHeapPolicy` of this Mac's free memory, which the debug pin stands in for here.
    func testTrimGaloreMemoryFollowsTheOverrideAndTheHeapPolicy() {
        XCTAssertEqual(FASTQIngestionPipeline.storageHeapGB(pinned: 3, environment: [:]), 3)
        #if DEBUG
        XCTAssertEqual(
            FASTQIngestionPipeline.storageHeapGB(pinned: nil, environment: [ManagedJavaHeapPolicy.pinnedHeapVariable: "5"]),
            5
        )
        #endif
    }

    /// The pipeline resolves `auto` with the platform its caller names, so `auto` for ONT reads follows the platform
    /// rule and clumps nothing, where a pipeline that knew no platform ran BBTools clumpify.
    func testThePipelineResolvesAutoWithThePlatformItIsGiven() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("tgclump-auto-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plain = folder.appendingPathComponent("reads.fastq")
        try "@r1\nACGTACGTAC\n+\nIIIIIIIIII\n".write(to: plain, atomically: true, encoding: .utf8)
        let gz = folder.appendingPathComponent("reads.fastq.gz")
        try await SystemToolProbe.gzip(plain, to: gz)

        let result = try await FASTQIngestionPipeline().run(
            config: FASTQIngestionConfig(
                inputFiles: [gz],
                outputDirectory: folder.appendingPathComponent("out", isDirectory: true),
                deleteOriginals: false,
                clumpingTool: .auto,
                platform: .oxfordNanopore
            ),
            progress: { _, _ in }
        )

        XCTAssertEqual(result.requestedClumpingTool, .auto)
        XCTAssertEqual(result.resolvedClumpingTool, ClumpingTool.none)
        XCTAssertEqual(result.clumpingResolution.reason, ClumpingTool.automaticLongReadReason)
        XCTAssertFalse(result.wasClumpified)
    }

    private static let gib: Int64 = 1_073_741_824
}
