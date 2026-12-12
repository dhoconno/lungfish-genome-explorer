import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

/// BIO-PROBES 5b and 5c: on the ONT Fluidigm sample-bundle route a genotype
/// row needs at least 2 unique reads to count as a call or as haplotype
/// evidence. The case is the FLD0030 read of probe set chimera-m06-s1: the
/// base build wrote one row for sample FLD0030, `FLD0030,FLD0023,1,1,9,...`
/// (`/Volumes/lge_scratch/lge/probes/fld-chimera-2026-12-11/geno/chimera-m06-s1-all/`),
/// and the probe's independent 12-mer labels put that read's insert in
/// sample FLD0023's amplicon (a cut across two amplicons). So sample FLD0030's
/// whole call was another sample's allele. Expected: the row stays in the
/// raw CSV, marked "1 read, not called", counted once, and it is not a call.
final class ONTFluidigmGenotypeFloorTests: XCTestCase {
    func testTheFLD0030RowOfOneReadStaysInTheCSVMarkedNotCalled() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fld-floor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let scriptURL = root.appendingPathComponent("barcode-demux-filter.py")
        let referenceFASTA = root.appendingPathComponent("reference.fa")
        let sampleManifest = root.appendingPathComponent("sample-manifest.json")
        let outputDirectory = root.appendingPathComponent("out", isDirectory: true)
        try ONTBarcodeDemuxGenotypingPipeline.writeFilterScript(to: scriptURL)
        // FLD0030 holds the one cut read, which maps to FLD0023's allele.
        // FLD0023 holds three reads of its own allele.
        try Self.fakePysam(reads: [
            ("FLD0030|r1", "FLD0023"),
            ("FLD0023|r2", "FLD0023"),
            ("FLD0023|r3", "FLD0023"),
            ("FLD0023|r4", "FLD0023"),
        ]).write(to: root.appendingPathComponent("pysam.py"), atomically: true, encoding: .utf8)
        try ">FLD0023\nACGT\n>FLD0030\nACGT\n".write(to: referenceFASTA, atomically: true, encoding: .utf8)
        try #"{"inputReadCount":20,"samples":[{"sample":"FLD0030","readCount":9},{"sample":"FLD0023","readCount":11}]}"#
            .write(to: sampleManifest, atomically: true, encoding: .utf8)

        // The arguments the pipeline passes on the sample-bundle route.
        let stdout = try Self.runPython([
            scriptURL.path,
            "--input-bam", root.appendingPathComponent("input.bam").path,
            "--reference-fasta", referenceFASTA.path,
            "--demux-manifest", sampleManifest.path,
            "--output-dir", outputDirectory.path,
            "--prefix", "chimera-m06-s1",
            "--max-mismatches", "0",
            "--min-support", "2",
            "--assignment-mode", "query-prefix",
            "--sample-manifest", sampleManifest.path,
        ] + ONTBarcodeDemuxGenotypingPipeline.notCalledFilterArguments(resolvedMode: .ontSampleBundles),
        environment: ["PYTHONPATH": root.path])

        let csv = try String(
            contentsOf: outputDirectory.appendingPathComponent("chimera-m06-s1.retained_demux_genotypes.csv"),
            encoding: .utf8
        )
        let lines = csv.split(whereSeparator: \.isNewline).map(String.init)
        XCTAssertEqual(lines.first?.hasSuffix(",call"), true, csv)
        XCTAssertTrue(lines.contains { $0.hasPrefix("FLD0030,FLD0023,1,1,9,") && $0.hasSuffix(#","1 read, not called""#) }, csv) // quoted: the field holds a comma
        XCTAssertTrue(lines.contains { $0.hasPrefix("FLD0023,FLD0023,3,3,11,") && $0.hasSuffix(",called") }, csv)
        let stats = try JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any]
        XCTAssertEqual(stats?["notCalledGenotypeRows"] as? Int, 1, stdout)
    }

    func testARowMarkedNotCalledIsNotACall() {
        let row = [
            "sample": "FLD0030", "genotype": "FLD0023", "passed_alignments": "1",
            "passed_unique_reads": "1", "sample_total_reads": "9", "call": "1 read, not called",
        ]
        XCTAssertNil(ONTGenotypeResultBundle.makeCall(row: row))
        var called = row
        called["sample"] = "FLD0023"
        called["passed_unique_reads"] = "3"
        called["call"] = "called"
        XCTAssertEqual(ONTGenotypeResultBundle.makeCall(row: called)?.passedUniqueReads, 3)
        called["call"] = nil
        XCTAssertNotNil(ONTGenotypeResultBundle.makeCall(row: called), "a CSV with no call column keeps every row")
    }

    func testOnlyTheSampleBundleRouteMarksRowsAndDefaultsToTwoReads() {
        XCTAssertEqual(ONTBarcodeDemuxGenotypingPipeline.notCalledFilterArguments(resolvedMode: .ontSampleBundles), ["--mark-not-called"])
        XCTAssertEqual(ONTBarcodeDemuxGenotypingPipeline.notCalledFilterArguments(resolvedMode: .illuminaPaired), [])
        XCTAssertEqual(ONTBarcodeDemuxGenotypingPipeline.notCalledFilterArguments(resolvedMode: .ontBarcodeDemux), [])
        XCTAssertEqual(ONTBarcodeDemuxGenotypingRunRequest.defaultMinSupport(for: .ontSampleBundles), 2)
        for mode in [AmpliconGenotypingMode.illuminaPaired, .ontBarcodeDemux, .auto] {
            XCTAssertEqual(ONTBarcodeDemuxGenotypingRunRequest.defaultMinSupport(for: mode), 1, "\(mode)")
        }
        XCTAssertEqual(
            ONTBarcodeDemuxGenotypingPipeline.notCalledRowsMessage(count: 1, minSupport: 2),
            #"1 genotype row with fewer than 2 unique reads stays in the genotype CSV marked "not called". "#
                + "It does not count as a call or as haplotype evidence. To count it, run again with --min-support 1."
        )
    }

    /// FLDFIX review backlog 1: `--mode auto --read-type auto` took two or
    /// more inputs as Illumina samples before it read them, so two ONT sample
    /// bundles ran the paired route at 1 read and no row was marked.
    func testTwoONTSampleBundlesInAutoModeRunTheSampleBundleRouteAtTwoReads() throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let request = Self.autoRequest(inputs: [
            try Self.bundle("FLD0030", headers: Self.ontHeaders, in: root),
            try Self.bundle("FLD0023", headers: Self.ontHeaders, in: root),
        ], root: root)

        let resolved = try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: request)
        XCTAssertEqual(resolved, .ontSampleBundles)
        XCTAssertEqual(ONTBarcodeDemuxGenotypingRunRequest.defaultMinSupport(for: resolved), 2)
        XCTAssertEqual(ONTBarcodeDemuxGenotypingPipeline.notCalledFilterArguments(resolvedMode: resolved), ["--mark-not-called"])
    }

    func testTwoIlluminaBundlesInAutoModeStayOnThePairedRoute() throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let request = Self.autoRequest(inputs: [
            try Self.bundle("DW001", headers: Self.illuminaHeaders, in: root),
            try Self.bundle("DW002", headers: Self.illuminaHeaders, in: root),
        ], root: root)

        let resolved = try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: request)
        XCTAssertEqual(resolved, .illuminaPaired)
        XCTAssertEqual(ONTBarcodeDemuxGenotypingRunRequest.defaultMinSupport(for: resolved), 1)
    }

    /// Bundles that record no platform and whose read names name none keep
    /// the paired route. They are not split bundles: those record the split
    /// in their manifest (see the split bundle tests below).
    func testTwoBundlesWithNoPlatformInTheirHeadersStayOnThePairedRoute() throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let request = Self.autoRequest(inputs: [
            try Self.bundle("S1", headers: ["read1", "read2"], in: root),
            try Self.bundle("S2", headers: ["read3", "read4"], in: root),
        ], root: root)

        XCTAssertEqual(try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: request), .illuminaPaired)
    }

    /// FLDFIX-2 B1: the bundles `fastq ont-fluidigm-samples` writes, the
    /// FLD-CHIMERA inputs, name every read `u000001;size=N`, which names no
    /// platform, so the router took them as Illumina samples at 1 read. The
    /// split records itself in each bundle's manifest, and it reads ONT reads
    /// only. Made here by the real split, not written by hand.
    func testTwoFluidigmSplitBundlesInAutoModeRunTheSampleBundleRouteAtTwoReads() async throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundles = try await Self.fluidigmSplitBundles(in: root)
        var names: [String] = []
        for bundle in bundles {
            let fastq = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
            names += try await FASTQReader(validateSequence: false).readAll(from: fastq).map(\.identifier)
        }
        XCTAssertEqual(names.sorted(), ["u000001;size=1", "u000001;size=2"], "the split's read names name no platform")

        let resolved = try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: Self.autoRequest(inputs: bundles, root: root))
        XCTAssertEqual(resolved, .ontSampleBundles)
        XCTAssertEqual(ONTBarcodeDemuxGenotypingRunRequest.defaultMinSupport(for: resolved), 2)
        XCTAssertEqual(ONTBarcodeDemuxGenotypingPipeline.notCalledFilterArguments(resolvedMode: resolved), ["--mark-not-called"])
    }

    /// Split bundles an older build wrote recorded `lungfish fastq
    /// ont-fluidigm-samples` with no arguments (findings R3 and R8). They are
    /// split bundles too.
    func testSplitBundlesAnOlderBuildWroteRunTheSampleBundleRoute() async throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundles = try await Self.fluidigmSplitBundles(in: root)
        for bundle in bundles {
            try Self.rerecord(bundle, kind: .demultiplex, command: "lungfish fastq ont-fluidigm-samples")
        }

        XCTAssertEqual(try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: Self.autoRequest(inputs: bundles, root: root)), .ontSampleBundles)
    }

    /// FLDFIX-3 SF1: the forms of the split's recorded command that the app
    /// writes. Each split records its request's `recordedCommandLine` as the
    /// manifest's `toolCommand` (`ONTFluidigmAmpliconMaterializer.swift:553`,
    /// `ONTFluidigmSampleMaterializer.swift:370`), so the forms here come from
    /// the requests themselves: the CLI form for the default primers, the app's
    /// form with `--forward-primer` and `--reverse-primer` for other primers,
    /// and the app's whole-read form. The app's name has spaces, so the last
    /// two start with a quoted name. This guards code that was already in, so
    /// it has no red at the base.
    func testSplitBundlesWithTheAppsFormsOfTheCommandRunTheSampleBundleRoute() async throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundles = try await Self.fluidigmSplitBundles(in: root)
        let input = URL(fileURLWithPath: "/Users/lab/My Reads/barcode11.fastq")
        let sheet = URL(fileURLWithPath: "/Users/lab/ONT09.csv")
        let output = URL(fileURLWithPath: "/Users/lab/out")
        let cutDefaultPrimers = ONTFluidigmAmpliconMaterializationRequest(
            inputURL: input, barcodeDefinitionsURL: sheet, outputDirectory: output
        ).recordedCommandLine
        let cutOtherPrimers = ONTFluidigmAmpliconMaterializationRequest(
            inputURL: input, barcodeDefinitionsURL: sheet, outputDirectory: output,
            forwardPrimer: "ACGTACGTAC", reversePrimer: "TGCATGCATG"
        ).recordedCommandLine
        let wholeRead = ONTFluidigmSampleMaterializationRequest(
            inputURL: input, barcodeDefinitionsURL: sheet, outputDirectory: output
        ).recordedCommandLine
        // The three are the forms this test says they are.
        XCTAssertFalse(cutDefaultPrimers.contains("--forward-primer"), cutDefaultPrimers)
        XCTAssertTrue(cutOtherPrimers.contains("--forward-primer ACGTACGTAC --reverse-primer TGCATGCATG"), cutOtherPrimers)
        XCTAssertTrue(wholeRead.contains(" ont-fluidigm-whole-read-samples "), wholeRead)

        for command in [cutDefaultPrimers, cutOtherPrimers, wholeRead] {
            XCTAssertEqual(try Self.route(of: bundles, recordedAs: command, root: root), .ontSampleBundles, command)
        }
    }

    /// FLDFIX-3 SF1: the first word of the recorded command names the tool, and
    /// a tool can be named by a path or by a word that starts with `-`. The
    /// words before the command word end at a path or an option, but the first
    /// word cannot end them. No build writes these forms today. A merge under
    /// a tool named by a path stays on the paired route.
    func testSplitBundlesWhoseRecordedCommandStartsWithAPathOrAnOptionRunTheSampleBundleRoute() async throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundles = try await Self.fluidigmSplitBundles(in: root)
        let split = "ont-fluidigm-samples '/Users/lab/My Reads/barcode11.fastq' --barcodes /Users/lab/ONT09.csv --output /Users/lab/out"
        let forms = [
            "/Applications/Lungfish.app/Contents/MacOS/lungfish-cli fastq \(split)",
            "'/Applications/Lungfish Genome Explorer.app/Contents/MacOS/lungfish-cli' fastq \(split)",
            "-lungfish-cli fastq \(split)",
        ]
        for command in forms {
            XCTAssertEqual(try Self.route(of: bundles, recordedAs: command, root: root), .ontSampleBundles, command)
        }

        let merge = "/Applications/Lungfish.app/Contents/MacOS/lungfish-cli fastq merge "
            + "/data/ont-fluidigm-samples/DW001_R1.fastq.gz /data/ont-fluidigm-samples/DW001_R2.fastq.gz"
        XCTAssertEqual(
            try Self.route(of: bundles, recordedAs: merge, kind: .pairedEndMerge, root: root), .illuminaPaired, merge
        )
    }

    /// The route auto mode takes for `bundles` once each manifest records
    /// `command` as its one operation.
    static func route(
        of bundles: [URL], recordedAs command: String, kind: FASTQDerivativeOperationKind = .demultiplex, root: URL
    ) throws -> AmpliconGenotypingMode {
        for bundle in bundles { try rerecord(bundle, kind: kind, command: command) }
        return try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: autoRequest(inputs: bundles, root: root))
    }

    /// Guard: merged Illumina bundles name their reads `size=N` too
    /// (`FASTQDerivativeOperation.swift:631`), so the split's reads with a
    /// merge's manifest must stay on the paired route.
    func testTwoMergedIlluminaBundlesWithCountedNamesStayOnThePairedRoute() async throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundles = try await Self.fluidigmSplitBundles(in: root)
        for bundle in bundles {
            try Self.rerecord(
                bundle, kind: .pairedEndMerge,
                command: "lungfish-cli fastq merge /data/ont-fluidigm-samples/DW001_R1.fastq.gz /data/ont-fluidigm-samples/DW001_R2.fastq.gz"
            )
        }

        XCTAssertEqual(try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: Self.autoRequest(inputs: bundles, root: root)), .illuminaPaired)
    }

    /// The platform a bundle records comes before its read names: a sidecar
    /// that says Oxford Nanopore sends reads whose names name no platform to
    /// the sample-bundle route, and one that says Illumina keeps reads with
    /// MinKNOW names on the paired route.
    func testThePlatformABundleRecordsComesBeforeItsReadNames() throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let ont = [
            try Self.bundle("FLD0030", headers: ["u000001;size=3"], in: root, recordedPlatform: .oxfordNanopore),
            try Self.bundle("FLD0023", headers: ["u000001;size=1"], in: root, recordedPlatform: .oxfordNanopore),
        ]
        XCTAssertEqual(try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: Self.autoRequest(inputs: ont, root: root)), .ontSampleBundles)

        let illumina = [
            try Self.bundle("DW001", headers: Self.ontHeaders, in: root, recordedPlatform: .illumina),
            try Self.bundle("DW002", headers: Self.ontHeaders, in: root, recordedPlatform: .illumina),
        ]
        XCTAssertEqual(try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: Self.autoRequest(inputs: illumina, root: root)), .illuminaPaired)
    }

    /// FLDFIX-2 SF1: ONT and short-read inputs in one auto run took the route
    /// of whichever came first. They are refused in words that say which
    /// inputs are which, in either order.
    func testOntAndIlluminaBundlesTogetherInAutoModeAreRefusedWithWords() throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let ont = try Self.bundle("FLD0030", headers: Self.ontHeaders, in: root)
        let illumina = try Self.bundle("DW001", headers: Self.illuminaHeaders, in: root)

        for inputs in [[ont, illumina], [illumina, ont]] {
            XCTAssertThrowsError(try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: Self.autoRequest(inputs: inputs, root: root))) { error in
                let words = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                XCTAssertTrue(words.contains("Oxford Nanopore reads: FLD0030.lungfishfastq."), words)
                XCTAssertTrue(words.contains("short reads (Illumina, Element or MGI): DW001.lungfishfastq."), words)
                XCTAssertTrue(words.contains("--mode"), words)
            }
        }
    }

    /// MinKNOW headers, the form ONT reads have when they come straight from
    /// the run. Split bundles do not keep them (they name reads `u000001;size=N`).
    static let ontHeaders = [
        "0b1f6a52-3c7d-4e2a-9f10-5d8e7c6b4a01 runid=7f3e2d1c read=11 ch=101 start_time=2026-12-01T10:00:00Z flow_cell_id=FAX00001",
        "1c2a7b63-4d8e-4f3b-8a21-6e9f8d7c5b12 runid=7f3e2d1c read=12 ch=102 start_time=2026-12-01T10:00:01Z flow_cell_id=FAX00001",
    ]
    /// Casava 1.8 headers of a MiSeq run.
    static let illuminaHeaders = [
        "M00123:45:000000000-ABCDE:1:1101:15589:1331 1:N:0:1",
        "M00123:45:000000000-ABCDE:1:1101:15589:1331 2:N:0:1",
    ]

    static func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fld-route-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// A sample bundle holding one read per header, with a sidecar that
    /// records `recordedPlatform` when one is given.
    static func bundle(
        _ name: String, headers: [String], in root: URL, recordedPlatform: LungfishIO.SequencingPlatform? = nil
    ) throws -> URL {
        let bundleURL = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let sequence = "ACGTTGCAAGCTTCGAGGATCCAGTCAGTA"
        let text = headers.map { "@\($0)\n\(sequence)\n+\n\(String(repeating: "I", count: sequence.count))\n" }.joined()
        let fastqURL = bundleURL.appendingPathComponent("reads.fastq")
        try text.write(to: fastqURL, atomically: true, encoding: .utf8)
        if let recordedPlatform {
            FASTQMetadataStore.save(PersistedFASTQMetadata(sequencingPlatform: recordedPlatform), for: fastqURL)
        }
        return bundleURL
    }

    /// Two sample bundles, FLD0030 (2 reads of one insert) and FLD0023
    /// (1 read), written by the real ONT Fluidigm split from three reads.
    static func fluidigmSplitBundles(in root: URL) async throws -> [URL] {
        let inputFASTQ = root.appendingPathComponent("barcode11.fastq")
        let barcodesCSV = root.appendingPathComponent("ONT09_NB11_samples.csv")
        let cs1 = ONTFluidigmAmpliconMaterializer.defaultForwardPrimer
        let readRightPrimer = reverseComplement(ONTFluidigmAmpliconMaterializer.defaultReversePrimer)
        let reads = [
            ("read-1", cs1 + "ACGTACGTACGTACGT" + readRightPrimer + "CC" + "AAAACCCCGG"),
            ("read-2", cs1 + "ACGTACGTACGTACGT" + readRightPrimer + "CC" + "AAAACCCCGG"),
            ("read-3", cs1 + "TTTTCCCCAAAAGGGG" + readRightPrimer + "AA" + "GGGGTTTTAA"),
        ]
        try reads.map { "@\($0.0)\n\($0.1)\n+\n\(String(repeating: "I", count: $0.1.count))\n" }.joined()
            .write(to: inputFASTQ, atomically: true, encoding: .utf8)
        try "sample,barcode\nFLD0030,AAAACCCCGG\nFLD0023,GGGGTTTTAA\n".write(to: barcodesCSV, atomically: true, encoding: .utf8)
        let result = try await ONTFluidigmAmpliconMaterializer().run(
            ONTFluidigmAmpliconMaterializationRequest(
                inputURL: inputFASTQ,
                barcodeDefinitionsURL: barcodesCSV,
                outputDirectory: root.appendingPathComponent("ont-fluidigm-samples", isDirectory: true),
                primerMismatches: 0,
                minimumInsertLength: 8,
                canonicalizeReverseComplements: false,
                force: true
            )
        )
        XCTAssertEqual(result.outputBundleURLs.count, 2)
        return result.outputBundleURLs
    }

    /// Rewrites a bundle's manifest so its one operation is `kind`, recorded
    /// as `command`. The reads, payload and provenance stay.
    static func rerecord(_ bundle: URL, kind: FASTQDerivativeOperationKind, command: String) throws {
        let old = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: bundle))
        let operation = FASTQDerivativeOperation(
            kind: kind, toolUsed: command.split(separator: " ").first.map(String.init), toolCommand: command
        )
        let manifest = FASTQDerivedBundleManifest(
            name: old.name,
            parentBundleRelativePath: old.parentBundleRelativePath,
            rootBundleRelativePath: old.rootBundleRelativePath,
            rootFASTQFilename: old.rootFASTQFilename,
            payload: old.payload,
            lineage: [operation],
            operation: operation,
            cachedStatistics: old.cachedStatistics,
            pairingMode: nil,
            sequenceFormat: old.sequenceFormat,
            provenance: old.provenance,
            payloadChecksums: old.payloadChecksums,
            materializationState: old.materializationState,
            qualityScoresArePlaceholders: old.qualityScoresArePlaceholders
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: bundle)
    }

    static func reverseComplement(_ sequence: String) -> String {
        let pairs: [Character: Character] = ["A": "T", "C": "G", "G": "C", "T": "A"]
        return String(sequence.reversed().map { pairs[$0] ?? "N" })
    }

    static func autoRequest(inputs: [URL], root: URL) -> ONTBarcodeDemuxGenotypingRunRequest {
        ONTBarcodeDemuxGenotypingRunRequest(
            inputFASTQURLs: inputs,
            referenceSourceURL: root.appendingPathComponent("reference.fasta"),
            outputDirectory: root.appendingPathComponent("geno", isDirectory: true),
            mode: .auto,
            readType: .auto
        )
    }

    private static func fakePysam(reads: [(String, String)]) -> String {
        let readLines = reads.map { "    Read(\"\($0.0)\", \"\($0.1)\")," }.joined(separator: "\n")
        return """
        __version__ = "fake"

        class Header:
            def to_dict(self):
                return {"HD": {"VN": "1.6"}}

        class Read:
            def __init__(self, query_name, reference_name):
                self.query_name = query_name
                self.reference_name = reference_name
                self.reference_start = 0
                self.reference_end = 4
                self.query_sequence = "TTACGTTT"
                self.is_reverse = False
                self.cigartuples = [(4, 2), (0, 4), (4, 2)]
                self.is_unmapped = False
                self.tags = {}

            def get_tag(self, tag):
                if tag == "MD":
                    return "4"
                raise KeyError(tag)

            def set_tag(self, tag, value, value_type=None):
                self.tags[tag] = value

        READS = [
        \(readLines)
        ]

        class AlignmentFile:
            def __init__(self, path, mode, header=None):
                self.path = path
                self.mode = mode
                self.header = header or Header()
                if "w" in mode:
                    open(path, "w").close()

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, tb):
                return False

            def fetch(self, until_eof=True):
                return list(READS)

            def write(self, read):
                with open(self.path, "a") as handle:
                    handle.write(read.query_name + "\\n")

        def index(path):
            with open(path + ".bai", "w") as handle:
                handle.write("index\\n")
        """
    }

    private static func runPython(_ arguments: [String], environment: [String: String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3"] + arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let out = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "ONTFluidigmGenotypeFloorTests", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: err])
        }
        return out
    }
}
