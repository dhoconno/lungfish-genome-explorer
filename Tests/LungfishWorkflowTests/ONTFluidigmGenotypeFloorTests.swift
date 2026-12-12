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

    /// Reads whose headers name no platform keep the route two inputs took
    /// before the fix.
    func testTwoBundlesWithNoPlatformInTheirHeadersStayOnThePairedRoute() throws {
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let request = Self.autoRequest(inputs: [
            try Self.bundle("S1", headers: ["read1", "read2"], in: root),
            try Self.bundle("S2", headers: ["read3", "read4"], in: root),
        ], root: root)

        XCTAssertEqual(try ONTBarcodeDemuxGenotypingPipeline.resolvedMode(for: request), .illuminaPaired)
    }

    /// MinKNOW headers, the form ONT sample bundles keep from the run.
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

    /// A sample bundle holding one read per header.
    static func bundle(_ name: String, headers: [String], in root: URL) throws -> URL {
        let bundleURL = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let sequence = "ACGTTGCAAGCTTCGAGGATCCAGTCAGTA"
        let text = headers.map { "@\($0)\n\(sequence)\n+\n\(String(repeating: "I", count: sequence.count))\n" }.joined()
        try text.write(to: bundleURL.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        return bundleURL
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
