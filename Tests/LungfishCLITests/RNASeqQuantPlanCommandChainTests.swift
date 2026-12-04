// RNASeqQuantPlanCommandChainTests.swift - `lungfish-cli rnaseq quant --write-plan --chain`, the STAR chains on an index an
// earlier Linux run staged (Phase 5.3 lane EX-PLAN-STAR milestone 3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The plan's own bytes are `STARPlanTests`. These cases read what the option picks, that a chain pins the adopted index of
// its STAR version, and that each refusal names the way out and writes nothing.

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishPortable
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqQuantPlanCommandChainTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-quant-chain-cli").resolvingSymlinksInPath() }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    static let staging = "/staging/groups/g/1/lge"
    static let figures = ["--request-memory-mib", "4096", "--request-cpus", "2", "--request-disk-gib", "20"]

    /// The executor's `manifest.json`, an image whose tool manifest holds both STARs, pigz, salmon, Trim Galore and
    /// featureCounts, and the `image.json` that pins it.
    func writeImageFiles() throws -> (executor: URL, image: URL, tools: URL) {
        let files = try RNASeqQuantPlanCommandTests.writeImageFiles(in: root)
        let tools = [("STAR", "2.7.11b", "h5814d7d_9"), ("STAR", "2.7.3a", "h5ca1c30_1"), ("pigz", "2.8", "h421ea60_1"),
                     ("salmon", "2.11.0", "hfa8f182_0"), ("trim_galore", "2.3.0", "hf1b6044_0"), ("featureCounts", "2.1.1", "h577a1d6_0")]
        let manifest = try ImageToolManifest(platform: .linux64, tools: tools.map {
            ImageTool(id: $0.0, version: $0.1, build: $0.2, path: "/opt/conda/envs/\($0.0)-\($0.1)/bin/\($0.0)", condaPackage: $0.0.lowercased())
        }).encoded()
        try manifest.write(to: files.tools)
        let image: [String: Any] = [
            "schemaVersion": 1,
            "sif": ["fileName": "lge-tools-test.sif", "sha256": String(repeating: "e", count: 64), "size": 396_402_688],
            "imageManifest": ["sha256": PortableDigest.sha256Hex(of: manifest), "size": manifest.count],
        ]
        try JSONSerialization.data(withJSONObject: image, options: [.sortedKeys]).write(to: files.image)
        return files
    }

    /// The small set and a stand-in record of a STAR `version` index that `rnaseq index-adopt` wrote, whose three files the
    /// index batch `m-index` left in the staging folder.
    func setWithAdoptedIndex(star version: String = "2.7.11b") async throws -> (storage: URL, id: String) {
        let (storage, setFolder) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let manifest = try ReferenceSetManifest.load(from: setFolder)
        let star = PlanToolPin(id: "STAR", version: version, build: version == "2.7.3a" ? "h5ca1c30_1" : "h5814d7d_9")
        let key = STARIndexKey.folderName(star: version, nbases: 4, sparseD: 2)
        let files = ["Genome", "SA", "chrName.txt"].map { name -> STARIndexRecord.File in
            let data = Data("\(name) of \(key)\n".utf8)
            return STARIndexRecord.File(path: name, planPath: "star-index/\(name)",
                                        stagingPath: "\(Self.staging)/batches/m-index/index/staged/star-index/\(name)",
                                        bytes: UInt64(data.count), sha256: PortableDigest.sha256Hex(of: data))
        }
        let record = STARIndexRecord(setID: manifest.id, key: STARIndexKey(
            folderName: key, setID: manifest.id, referenceSetSHA256: String(repeating: "d", count: 64), star: star,
            genomeSAindexNbases: 4, genomeSAsparseD: 2, sjdbOverhang: 100, genomeFastaFiles: [manifest.genome.path],
            countingGTFSHA256: manifest.derived.countingGTF?.sha256 ?? ""), tool: star, files: files)
        _ = try STARIndexRecordStore(storageRoot: storage).write(record)
        return (storage, manifest.id)
    }

    func pairBundle() throws -> URL {
        let bundle = root.appendingPathComponent("imports/sample1.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        for mate in [1, 2] {
            let text = (1...4).map { "@r\($0) \(mate):N:0:1\nACGTACGTACGTACGTACGT\n+\nIIIIIIIIIIIIIIIIIIII\n" }.joined()
            try Data(text.utf8).write(to: bundle.appendingPathComponent("sample1_R\(mate).fastq"))
        }
        FASTQMetadataStore.save(
            PersistedFASTQMetadata(ingestion: IngestionMetadata(pairingMode: .pairedEnd, pairingSource: .detected, recipeApplied: nil)),
            for: bundle.appendingPathComponent("sample1_R1.fastq"))
        return bundle
    }

    func arguments(_ chain: String, set: (storage: URL, id: String), out: URL, files: (executor: URL, image: URL, tools: URL)) throws -> [String] {
        [try pairBundle().path, "--set", set.id, "--storage-root", set.storage.path, "--write-plan", out.path,
         "--staging-folder", Self.staging, "--executor-manifest", files.executor.path, "--image", files.image.path,
         "--image-tool-manifest", files.tools.path, "--quiet", "--chain", chain] + Self.figures
    }

    // MARK: - The option (M3 item 2)

    /// `--chain` parses to the same value at the root and at the leaf, salmon is the default, and every value is one the
    /// help lists.
    func testTheChainParsesAtTheRootAndAtTheLeafAndSalmonIsTheDefault() async throws {
        let set = try await setWithAdoptedIndex(), files = try writeImageFiles()
        let given = try arguments("star-salmon-errormodel", set: set, out: root.appendingPathComponent("out/q"), files: files)
        let leaf = try RNASeqCommand.QuantSubcommand.parse(given)
        let atRoot = try XCTUnwrap(try LungfishCLI.parseAsRoot(["rnaseq", "quant"] + given) as? RNASeqCommand.QuantSubcommand)
        XCTAssertEqual(leaf.planOptions.chain, .starSalmonErrorModel)
        XCTAssertEqual(atRoot.planOptions.chain, leaf.planOptions.chain)
        XCTAssertEqual(RNASeqQuantPlanChain.allCases.map(\.rawValue), [
            "salmon", "star-salmon", "star-salmon-errormodel", "star-2.7.11b-genecounts", "star-2.7.3a-genecounts",
            "star-2.7.11b-featurecounts"])
        let plain = Array(given.dropLast(Self.figures.count + 2)) + Self.figures
        XCTAssertNil(try RNASeqCommand.QuantSubcommand.parse(plain).planOptions.chain)
    }

    /// The default route's chain writes one plan a sample: STAR on the adopted 2.7.11b index read where it was staged, then
    /// salmon with `--errorModel`, and a replay gives the same plan.
    func testTheDefaultRouteChainPinsTheAdoptedIndexWhereItWasStaged() async throws {
        let set = try await setWithAdoptedIndex(), files = try writeImageFiles()
        let out = root.appendingPathComponent("out/quant")
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await RNASeqCommand.QuantSubcommand.parse(try arguments("star-salmon-errormodel", set: set, out: out, files: files)).run()
        let plan = try ExecutionPlan.decode(Data(contentsOf: out.appendingPathComponent("sample1/plan.json")))
        XCTAssertEqual(plan.steps.map { $0.tool?.id }, ["STAR", "salmon"])
        XCTAssertEqual(plan.steps.last?.arguments.last, "--errorModel")
        XCTAssertEqual(plan.pipeline?.route?.id, "star-salmon")
        XCTAssertEqual(plan.pipeline?.route?.settings["alignmentScoring"], "errorModel")
        let argv = try XCTUnwrap(plan.steps.first?.arguments)
        XCTAssertEqual(argv.firstIndex(of: "--runThreadN").map { argv[$0 + 1] }, "2", "STAR's threads equal --request-cpus")
        let staged = try String(contentsOf: out.appendingPathComponent("staging-files.json"), encoding: .utf8)
        XCTAssertTrue(staged.contains("\(Self.staging)/batches/m-index/index/staged/star-index/Genome"), staged)
    }

    // MARK: - Refusals

    /// A chain whose STAR version has no adopted index is refused in words that name `rnaseq index-plan` and
    /// `rnaseq index-adopt`, and `--chain` with no `--write-plan` or with a salmon index option is refused before a file is
    /// read.
    func testAChainWithNoAdoptedIndexOfItsVersionIsRefusedInWordsAndWritesNothing() async throws {
        let set = try await setWithAdoptedIndex(), files = try writeImageFiles()
        let out = root.appendingPathComponent("refused")
        let command = try RNASeqCommand.QuantSubcommand.parse(try arguments("star-2.7.3a-genecounts", set: set, out: out, files: files))
        var words = ""
        do {
            try await command.run()
            XCTFail("the plan was written")
        } catch let code as ExitCode {
            XCTAssertEqual(code, CLIExitCode.inputError.exitCode)
            do { _ = try await command.writePlanFolder() } catch { words = CLIFailureWords.describe(error) }
        }
        XCTAssertTrue(words.contains("rnaseq index-plan --set \(set.id) --star 2.7.3a") && words.contains("rnaseq index-adopt"), words)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), words)
        let cases: [(String, [String], String)] = [
            ("--chain with no --write-plan", [try pairBundle().path, "--set", set.id, "--project", root.path, "--chain", "star-salmon"],
             "--chain is an option of --write-plan"),
            ("--k with a STAR chain", try arguments("star-salmon", set: set, out: out, files: files) + ["--k", "25"],
             "--k and --decoys"),
        ]
        for (what, argv, expected) in cases {
            XCTAssertThrowsError(try RNASeqCommand.QuantSubcommand.parse(argv), what) { error in
                let message = RNASeqCommand.QuantSubcommand.message(for: error)
                XCTAssertTrue(message.contains(expected), "\(what): \(message)")
            }
        }
    }

    /// RNASEQ-STAR-CHAIN-INTERLEAVED-REFUSED-AFTER-INDEX: a bundle that keeps its pairs interleaved in one file is refused on
    /// every STAR chain in `SalmonPlan.sample`'s own words before the index is read. A set with no adopted STAR index then
    /// never sends the person to plan and fetch one first, and the refusal exits 3 and writes nothing.
    func testAnInterleavedBundleOnEachStarChainIsRefusedInItsOwnWordsBeforeTheIndexIsRead() async throws {
        let (storage, setFolder) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: setFolder).id, files = try writeImageFiles()
        let bundle = try InterleavedFASTQFixture.writeBundle(
            named: "sample1", in: root.appendingPathComponent("interleaved", isDirectory: true), pairCount: 4, naming: .casava).bundleURL
        for chain in RNASeqQuantPlanChain.allCases where chain.star != nil {
            let out = root.appendingPathComponent("refused-\(chain.rawValue)")
            let argv = [bundle.path, "--set", id, "--storage-root", storage.path, "--write-plan", out.path,
                        "--staging-folder", Self.staging, "--executor-manifest", files.executor.path, "--image", files.image.path,
                        "--image-tool-manifest", files.tools.path, "--quiet", "--chain", chain.rawValue] + Self.figures
            let command = try RNASeqCommand.QuantSubcommand.parse(argv)
            var words = ""
            do {
                try await command.run()
                XCTFail("the plan of \(chain.rawValue) was written")
            } catch let code as ExitCode {
                XCTAssertEqual(code, CLIExitCode.inputError.exitCode, chain.rawValue)
                do { _ = try await command.writePlanFolder() } catch { words = CLIFailureWords.describe(error) }
            }
            XCTAssertTrue(words.contains("sample1.lungfishfastq holds its read pairs interleaved in one file"), words)
            XCTAssertTrue(words.contains("not with the chain \(chain.rawValue)"), words)
            XCTAssertFalse(words.contains("index-plan") || words.contains("no adopted STAR"), "\(chain.rawValue): \(words)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), words)
        }
    }

    // MARK: - --star-multimap-nmax (milestone 4, F9 of EX-PLAN-STAR-M3-BIO)

    /// Writes the plan of `chain` with `extra` after the usual arguments, in a new folder named `name`, and reads `sample1/plan.json`.
    func writtenPlan(
        _ chain: String, set: (storage: URL, id: String), files: (executor: URL, image: URL, tools: URL), name: String, extra: [String] = []
    ) async throws -> ExecutionPlan {
        let out = root.appendingPathComponent("out/\(name)")
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await RNASeqCommand.QuantSubcommand.parse(try arguments(chain, set: set, out: out, files: files) + extra).run()
        return try ExecutionPlan.decode(Data(contentsOf: out.appendingPathComponent("sample1/plan.json")))
    }

    func multimapSetting(_ plan: ExecutionPlan) throws -> PlanPipelineSetting {
        try XCTUnwrap(plan.pipeline?.settings.first { $0.id == "multimapNmax" })
    }

    func starStep(_ plan: ExecutionPlan) throws -> PlanStep { try XCTUnwrap(plan.steps.first { $0.id == "star-align" }) }

    /// C6's plan (gate GE). With `star-2.7.3a-genecounts` and 1000 the STAR argv ends `--outFilterMultimapNmax 1000`, and
    /// `route.settings.multimapNmax` starts with the words of C6's undocumented step, with source `option`. The same chain with
    /// no option passes no flag, and its record is STAR's default.
    func testTheMultimapOptionWritesC6sPlanAndThePlanWithNoOptionKeepsSTARsDefault() async throws {
        let set = try await setWithAdoptedIndex(star: "2.7.3a"), files = try writeImageFiles()
        let c6 = try await writtenPlan("star-2.7.3a-genecounts", set: set, files: files, name: "c6", extra: ["--star-multimap-nmax", "1000"])
        XCTAssertEqual(Array(try starStep(c6).arguments.suffix(2)), ["--outFilterMultimapNmax", "1000"])
        let loci = try multimapSetting(c6)
        XCTAssertEqual(loci.source, .option)
        XCTAssertTrue(loci.value.hasPrefix(
            "1000 loci, chosen with --outFilterMultimapNmax 1000, the undocumented step of GSE304256 (C6)"), loci.value)
        XCTAssertEqual(c6.pipeline?.route?.settings["multimapNmax"], loci.value)

        let plain = try await writtenPlan("star-2.7.3a-genecounts", set: set, files: files, name: "plain")
        XCTAssertFalse(try starStep(plain).arguments.contains("--outFilterMultimapNmax"))
        let stated = try multimapSetting(plain)
        XCTAssertEqual(stated.source, .default)
        XCTAssertEqual(stated.value, "10 loci, STAR's default (no --outFilterMultimapNmax)")
    }

    /// The two 2.7.11b chains take the number as well, and only 1000 carries the words of C6.
    func testTheMultimapOptionGoesToTheGeneCountsAndFeatureCountsChainsOf2711bAndOnly1000NamesC6() async throws {
        let set = try await setWithAdoptedIndex(), files = try writeImageFiles()
        for chain in ["star-2.7.11b-genecounts", "star-2.7.11b-featurecounts"] {
            let plan = try await writtenPlan(chain, set: set, files: files, name: chain, extra: ["--star-multimap-nmax", "500"])
            XCTAssertEqual(Array(try starStep(plan).arguments.suffix(2)), ["--outFilterMultimapNmax", "500"], chain)
            let loci = try multimapSetting(plan)
            XCTAssertEqual(loci.source, .option, chain)
            XCTAssertEqual(loci.value, "500 loci, chosen with --outFilterMultimapNmax 500", chain)
        }
    }

    /// The route of `salmon` runs no STAR and the two `star-salmon` chains map at nf-core/rnaseq's 20, so each refuses the number
    /// in words that name the option and a chain that takes it (the `star-salmon` words name the fixed 20 too). A number below 1
    /// is no number of loci, and with no `--write-plan` there is no plan to set it in.
    func testTheMultimapOptionIsRefusedInWordsWithTheSalmonChainsAndWithNoWritePlan() async throws {
        let set = try await setWithAdoptedIndex(), files = try writeImageFiles()
        let out = root.appendingPathComponent("refused")
        let (pick, named) = (["--star-multimap-nmax", "1000"], try arguments("salmon", set: set, out: out, files: files))
        let unnamed = Array(named.dropLast(Self.figures.count + 2)) + Self.figures
        let option = "--star-multimap-nmax", taking = "star-2.7.3a-genecounts"
        let cases: [(String, [String], [String])] = [
            ("--chain salmon", named + pick, [option, taking]),
            ("no --chain, which is salmon", unnamed + pick, [option, taking]),
            ("--chain star-salmon", try arguments("star-salmon", set: set, out: out, files: files) + pick,
             [option, taking, "--outFilterMultimapNmax 20"]),
            ("--chain star-salmon-errormodel", try arguments("star-salmon-errormodel", set: set, out: out, files: files) + pick,
             [option, taking, "--outFilterMultimapNmax 20"]),
            ("a number below 1", try arguments("star-2.7.3a-genecounts", set: set, out: out, files: files) + [option, "0"],
             [option, "from 1"]),
            ("no --write-plan", [try pairBundle().path, "--set", set.id, "--project", root.path] + pick,
             ["\(option) is an option of --write-plan"]),
        ]
        for (what, argv, expected) in cases {
            XCTAssertThrowsError(try RNASeqCommand.QuantSubcommand.parse(argv), what) { error in
                let message = RNASeqCommand.QuantSubcommand.message(for: error)
                XCTAssertFalse(message.contains("Unknown option"), "\(what): the option is not parsed: \(message)")
                for fragment in expected { XCTAssertTrue(message.contains(fragment), "\(what) lacks \(fragment): \(message)") }
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), "a refusal writes no folder")
    }

    // MARK: - Single-end reads (CHTC-QUANT-SINGLE-END milestone 1)

    /// Two single-end read files already in the staging folder, as the 14 runs of GSE152418 are for GE C2.
    static let singleReads: [(path: String, size: Int64, sha256: String)] = [
        ("\(staging)/input/SE1.fastq.gz", 7_000_000, String(repeating: "a", count: 64)),
        ("\(staging)/input/SE2.fastq.gz", 8_000_000, String(repeating: "b", count: 64)),
    ]

    /// The `--staged-reads` list and the sheet `sample,r1,r2,model` in GE C2's form, with r2 empty. S1 names its model.
    func writeSingleEndFiles() throws -> (list: URL, sheet: URL) {
        let (list, sheet) = (root.appendingPathComponent("single-end.tsv"), root.appendingPathComponent("single-end.csv"))
        let lines = ["file\tbytes\tsha256"] + Self.singleReads.map { "\($0.path)\t\($0.size)\t\($0.sha256)" }
        try (lines.joined(separator: "\n") + "\n").write(to: list, atomically: true, encoding: .utf8)
        let rows = ["sample,r1,r2,model", "S1,\(Self.singleReads[0].path),,Illumina NovaSeq 6000", "S2,\(Self.singleReads[1].path),,"]
        try (rows.joined(separator: "\n") + "\n").write(to: sheet, atomically: true, encoding: .utf8)
        return (list, sheet)
    }

    /// GE C2's plan (gate GE, `scripts/repro/rnaseq/gse152418/star.sh:28-30`). A sheet row with an empty r2 cell is one sample
    /// with one read file: exit 0, one plan a sample, one `input` entry at `inputs/single1.fastq.gz` with the list's SHA-256 and
    /// size, and STAR's argv holds one `--readFilesIn` file, then `--readFilesCommand pigz -d -c`, with no
    /// `--outFilterMultimapNmax`. At the base the sheet is refused with "Sample sheet line 2 has an empty r2 value."
    func testASingleEndSheetWritesTheSTAR273aPlanWithOneReadFile() async throws {
        let set = try await setWithAdoptedIndex(star: "2.7.3a"), files = try writeImageFiles()
        let staged = try writeSingleEndFiles()
        let out = root.appendingPathComponent("out/single")
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let given = ["--set", set.id, "--storage-root", set.storage.path, "--write-plan", out.path, "--staging-folder", Self.staging,
                     "--executor-manifest", files.executor.path, "--image", files.image.path, "--image-tool-manifest", files.tools.path,
                     "--quiet", "--chain", "star-2.7.3a-genecounts", "--staged-reads", staged.list.path, "--samplesheet", staged.sheet.path]
            + Self.figures
        let command = try RNASeqCommand.QuantSubcommand.parse(given)
        do {
            try await command.run()
        } catch let code as ExitCode {
            var words = ""
            do { _ = try await command.writePlanFolder() } catch { words = CLIFailureWords.describe(error) }
            XCTFail("the sheet with an empty r2 cell exited with \(code): \(words)")
            return
        }
        for (sample, read) in [("S1", Self.singleReads[0]), ("S2", Self.singleReads[1])] {
            let plan = try ExecutionPlan.decode(Data(contentsOf: out.appendingPathComponent("\(sample)/plan.json")))
            let inputs = plan.entries.filter { $0.role == .input }
            XCTAssertEqual(inputs.map(\.relativePath), ["inputs/single1.fastq.gz"], sample)
            XCTAssertEqual(inputs.map(\.sha256), [read.sha256], sample)
            XCTAssertEqual(inputs.map(\.size), [read.size], sample)
            XCTAssertEqual(plan.sample.originalFilenames, [(read.path as NSString).lastPathComponent], sample)
            XCTAssertEqual(plan.sample.originalSizeBytes, read.size, sample)
            XCTAssertEqual(plan.steps.map(\.id), ["star-align"], "\(sample): the reads are not trimmed")
            let argv = try starStep(plan).arguments
            let list = try XCTUnwrap(argv.firstIndex(of: "--readFilesIn"), sample)
            XCTAssertEqual(Array(argv[list...].prefix(6)),
                           ["--readFilesIn", "inputs/single1.fastq.gz", "--readFilesCommand", "pigz", "-d", "-c"], sample)
            XCTAssertFalse(argv.contains("--outFilterMultimapNmax"), sample)
        }
        let instrument = { (sample: String) throws -> PlanSampleInstrument? in
            try ExecutionPlan.decode(Data(contentsOf: out.appendingPathComponent("\(sample)/plan.json"))).sample.instrument
        }
        XCTAssertEqual(try instrument("S1"), PlanSampleInstrument(model: "Illumina NovaSeq 6000", inferred: false))
        XCTAssertNil(try instrument("S2"), "a sheet cell with no model gives no instrument")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: out.path).filter { $0.contains(".fastq") }.isEmpty,
                      "a staged read is never copied")
    }

    // MARK: - The file list of a written plan (STAR-INDEX-PLAN-CLI-FILE-LIST-NO-SOURCE-NOTE, backlog-zero lane X6-3)

    /// Red first: a file with no Mac source, the adopted index's file and a staged read, is listed as `already in the staging folder`,
    /// as `import fastq --write-plan` lists an input, and a file the plan copies from this Mac keeps its `from`.
    func testAStagedIndexFileAndAStagedReadAreListedAsAlreadyInTheStagingFolder() async throws {
        let set = try await setWithAdoptedIndex(star: "2.7.3a"), files = try writeImageFiles()
        let staged = try writeSingleEndFiles()
        let out = root.appendingPathComponent("out/listed")
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let given = ["--set", set.id, "--storage-root", set.storage.path, "--write-plan", out.path, "--staging-folder", Self.staging,
                     "--executor-manifest", files.executor.path, "--image", files.image.path, "--image-tool-manifest", files.tools.path,
                     "--quiet", "--chain", "star-2.7.3a-genecounts", "--staged-reads", staged.list.path, "--samplesheet", staged.sheet.path]
            + Self.figures
        let lines = try await RNASeqCommand.QuantSubcommand.parse(given).writePlanFolder().lines
        let (all, note) = (lines.joined(separator: "\n"), "  already in the staging folder")
        let index = try XCTUnwrap(lines.first { $0.contains("/staged/star-index/Genome") }, all)
        XCTAssertTrue(index.hasSuffix(note), index)
        let read = try XCTUnwrap(lines.first { $0.contains("/input/SE1.fastq.gz") }, all)
        XCTAssertTrue(read.hasSuffix(note), read)
        let copied = lines.filter { $0.hasPrefix("  ") && $0.contains("  from ") }
        XCTAssertFalse(copied.isEmpty, "the plan copies the set's own files from this Mac: \(all)")
        XCTAssertFalse(copied.contains { $0.contains(note) }, "a file with a source says where it comes from: \(copied)")
    }
}
