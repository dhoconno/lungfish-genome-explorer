// STARPlanTests.swift - The schema 2 plans of STAR GeneCounts and featureCounts on Linux, on a staged index (Phase 5.3
// lane EX-PLAN-STAR milestone 2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishPortable
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

final class STARPlanTests: XCTestCase {
    var root: URL!
    var storageRoot: URL!

    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/rnaseq/star-plan", isDirectory: true)
    static let staging = "/staging/groups/lab"
    static let layout = ExecutorPlanStagingLayout(folder: staging, batch: "star-counts")
    static let stars = ["2.7.11b": PlanToolPin(id: "STAR", version: "2.7.11b", build: "h5814d7d_9"),
                        "2.7.3a": PlanToolPin(id: "STAR", version: "2.7.3a", build: "h5ca1c30_1")]

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "star-plan")
        storageRoot = root.appendingPathComponent("storage", isDirectory: true)
        try FileManager.default.createDirectory(at: storageRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The cynomolgus mitochondrion in LGE's layout, built with the stand-in deriver, whose `derived/genes.gtf` gives the
    /// 13 genes their CDS and stop codon as exons.
    func builtSet() async throws -> ReferenceSetOutcome {
        let owner = ReferenceSetOwner(
            storageRoot: storageRoot, deriver: StandInTranscriptDeriver(), provenanceWriter: ProvenanceWriter(signingProvider: nil))
        return try await owner.build(ReferenceSetMitoFixture.request(.lge))
    }

    /// A stand-in index record as `rnaseq index-adopt` writes one, of three files the index batch `m-index` left, for the
    /// set's `derived/genes.gtf` unless `gtfSHA256` names another.
    func adoptIndex(_ set: ReferenceSetOutcome, star version: String, gtfSHA256: String? = nil) throws -> String {
        let star = try XCTUnwrap(Self.stars[version])
        let key = STARIndexKey.folderName(star: version, nbases: 7, sparseD: 2)
        let files = ["Genome", "SA", "chrName.txt"].map { name -> STARIndexRecord.File in
            let data = Data("\(name) of \(key)\n".utf8)
            return STARIndexRecord.File(
                path: name, planPath: "star-index/\(name)",
                stagingPath: "\(Self.staging)/batches/m-index-\(version)/index/staged/star-index/\(name)",
                bytes: UInt64(data.count), sha256: PortableDigest.sha256Hex(of: data))
        }
        let record = STARIndexRecord(setID: set.manifest.id, key: STARIndexKey(
            folderName: key, setID: set.manifest.id, referenceSetSHA256: String(repeating: "d", count: 64), star: star,
            genomeSAindexNbases: 7, genomeSAsparseD: 2, sjdbOverhang: 100, genomeFastaFiles: [set.manifest.genome.path],
            countingGTFSHA256: gtfSHA256 ?? set.manifest.derived.countingGTF?.sha256 ?? ""), tool: star, files: files)
        _ = try STARIndexRecordStore(storageRoot: storageRoot).write(record)
        return key
    }

    /// The pins from outside the set, with the image's builds of each tool.
    func pins(star version: String) throws -> STARPlanPins {
        let zeros = String(repeating: "0", count: 64)
        return STARPlanPins(
            executor: ExecutorPlanSourceFile(
                url: root.appendingPathComponent("lungfish-executor"), sha256: String(repeating: "a", count: 64), size: 1000),
            executorBuild: PlanExecutorBuild(
                lgeVersion: "test", lgeCommit: String(repeating: "0", count: 40), targetTriple: "x86_64-swift-linux-musl",
                toolchainID: "test", toolchainSHA256: zeros, staticLinuxSDKID: "test", staticLinuxSDKSHA256: zeros),
            imageManifest: PlanImageManifestPin(sha256: String(repeating: "b", count: 64), size: 4000),
            star: try XCTUnwrap(Self.stars[version]),
            trimGalore: PlanToolPin(id: "trim_galore", version: "2.3.0", build: "hf1b6044_0"),
            decompressor: PlanToolPin(id: "pigz", version: "2.8", build: "h421ea60_2"),
            featureCounts: PlanToolPin(id: "featureCounts", version: "2.1.1", build: "h577a1d6_0"))
    }

    /// A bundle of one pair of kept reads: its sidecar holds the import's metadata and no recipe, so no step removed
    /// duplicates.
    func keptPairBundle() throws -> URL {
        let bundle = root.appendingPathComponent("imports/sample1.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        for mate in [1, 2] {
            let text = (1...4).map { "@read\($0) \(mate):N:0:1\nACGTACGTACGTACGTACGT\n+\nIIIIIIIIIIIIIIIIIIII\n" }.joined()
            try Data(text.utf8).write(to: bundle.appendingPathComponent("sample1_R\(mate).fastq"))
        }
        FASTQMetadataStore.save(
            PersistedFASTQMetadata(ingestion: IngestionMetadata(pairingMode: .pairedEnd, pairingSource: .detected, recipeApplied: nil)),
            for: bundle.appendingPathComponent("sample1_R1.fastq"))
        return bundle
    }

    /// Reads in the staging folder, gzip as an SRA run's are, `pairs` pairs or else one single read file.
    func stagedSample(pairs: Int, singles: Int = 0, size: Int64 = 700) -> SalmonPlanSample {
        func read(_ name: String) -> SalmonPlanStagedRead {
            SalmonPlanStagedRead(path: "\(Self.staging)/reads/\(name)", size: size, sha256: String(repeating: "e", count: 64))
        }
        return SalmonPlan.stagedSample(
            name: "SRR1", pairs: (0..<pairs).map { (read("SRR\($0 + 1)_1.fastq.gz"), read("SRR\($0 + 1)_2.fastq.gz")) },
            singles: (0..<singles).map { read("SE\($0 + 1).fastq.gz") })
    }

    /// The set, an adopted stand-in index at `star` and the plan of `chain` on `sample`, the kept bundle by default.
    func made(
        _ chain: STARPlanChain, star: String, sample: SalmonPlanSample? = nil, trim: SalmonQuantTrim = .trimGalore(polyG: false),
        multimapNmax: Int? = nil
    ) async throws -> (set: ReferenceSetOutcome, made: STARPlanOutcome) {
        let set = try await builtSet()
        let key = try adoptIndex(set, star: star)
        var reads = sample
        if reads == nil {
            reads = try await SalmonPlan.sample(bundle: try keptPairBundle(), scratch: root.appendingPathComponent("scratch"))
        }
        let request = STARPlanRequest(
            setFolder: set.url, sample: try XCTUnwrap(reads), pins: try pins(star: star), chain: chain,
            index: try pinIndex(set, key: key, star: star), trim: trim, multimapNmax: multimapNmax)
        return (set, try STARPlan.make(request))
    }

    func setting(_ plan: ExecutionPlan, _ id: String) -> PlanPipelineSetting? {
        plan.pipeline?.settings.first { $0.id == id }
    }

    func words(_ body: () throws -> Void) -> String {
        do { try body(); return "no refusal" } catch { return error.localizedDescription }
    }

    func pinIndex(_ set: ReferenceSetOutcome, key: String, star version: String) throws -> ExecutorPlanStagedIndex {
        try ExecutorPlanStagedIndex.pin(setID: set.manifest.id, key: key, store: STARIndexRecordStore(storageRoot: storageRoot),
                                        star: try XCTUnwrap(Self.stars[version]), layout: Self.layout)
    }

    /// The plan's bytes against `Fixtures/rnaseq/star-plan/<name>`. A run whose bytes differ writes them outside the
    /// test's folder, which tearDown removes, so they can be read after a failure.
    func assertPinned(_ plan: ExecutionPlan, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let bytes = try plan.encoded()
        XCTAssertNoThrow(try ExecutionPlan.decode(bytes), file: file, line: line)
        let pinned = Self.fixtures.appendingPathComponent(name)
        guard bytes != ((try? Data(contentsOf: pinned)) ?? Data()) else { return }
        let written = FileManager.default.temporaryDirectory.appendingPathComponent("star-plan-actual-\(name)")
        try bytes.write(to: written)
        XCTFail("the plan's bytes differ from \(pinned.path), and this run's are at \(written.path)", file: file, line: line)
    }

    // MARK: - The pinned plans and their record lines (M2 item 3, red first)

    /// The 2.7.11b featureCounts plan and the 2.7.3a GeneCounts plan on the kept bundle: `--no_poly_g`, the `trimming`,
    /// `duplicates` and `adapter` entries (ADJ-ROUTE Q1 and Q3, BIO-PLAN-ADAPTER item 3), and the set id with the path
    /// and SHA-256 of `derived/genes.gtf` (BIO-COUNTING-GTF item 4), in bytes pinned on the fixture.
    func testThePinnedPlansHoldNoPolyGTheRecordLinesAndTheSetsGenesGTFByPathAndSHA256() async throws {
        for (chain, star, name) in [(STARPlanChain.featureCounts, "2.7.11b", "star-2.7.11b-featurecounts.json"),
                                    (.geneCounts, "2.7.3a", "star-2.7.3a-genecounts.json")] {
            let (set, made) = try await made(chain, star: star)
            let plan = made.plan
            let gtf = try XCTUnwrap(set.manifest.derived.countingGTF)
            XCTAssertEqual(gtf.path, "derived/genes.gtf")
            XCTAssertEqual(plan.steps.filter { $0.tool?.id == "trim_galore" }.map { $0.arguments.first }, ["--no_poly_g"])
            XCTAssertEqual(setting(plan, "trimming")?.value, "Poly-G trimming: off (LGE default)")
            XCTAssertEqual(setting(plan, "trimming")?.source, .default)
            XCTAssertEqual(setting(plan, "duplicates")?.value, "Duplicates: kept. LGE removes duplicates only with UMIs.")
            XCTAssertEqual(setting(plan, "adapter")?.value, "Adapter: chosen by Trim Galore 2.3.0 from read 1 (auto-detection)")
            XCTAssertEqual(setting(plan, "countingGTF")?.value,
                           "derived/genes.gtf of the set \(set.manifest.id), SHA-256 \(gtf.sha256)")
            XCTAssertEqual(plan.pipeline?.referenceSet.id, set.manifest.id)
            for entry in plan.pipeline?.settings ?? [] {
                XCTAssertEqual(plan.pipeline?.route?.settings[entry.id], entry.value, entry.id)
            }
            try assertPinned(plan, name)
        }
    }

    // MARK: - The STAR step (M2 item 1)

    /// After the frame's trim step, one STAR call with the 5.0 scripts' argv (`gse304256/star.sh:28-30`,
    /// `gse152418/star.sh:28-29`, `gse290671/run.sh:117-122`) on the pinned index, every path relative to the work root,
    /// fixed threads, and pigz, which `--readFilesCommand` starts, pinned in `tools`. The two reports come home and the
    /// BAM stays.
    func testTheSTARStepRunsTheScriptsArgvOnThePinnedIndexAndPinsTheDecompressor() async throws {
        let (set, made) = try await made(.geneCounts, star: "2.7.3a", sample: stagedSample(pairs: 1))
        let plan = made.plan
        XCTAssertEqual(plan.steps.map(\.id), ["trim-pair1", "star-align"])
        let index = "references/\(set.manifest.id)/indexes/star-2.7.3a-sa7-sparse2"
        let star = plan.steps[1]
        XCTAssertEqual(star.arguments, [
            "--runThreadN", "8", "--genomeDir", index,
            "--readFilesIn", "trim-pair1/pair1_R1_val_1.fq.gz", "trim-pair1/pair1_R2_val_2.fq.gz",
            "--readFilesCommand", "pigz", "-d", "-c", "--outSAMtype", "BAM", "Unsorted", "--quantMode", "GeneCounts",
            "--outFileNamePrefix", "star/",
        ])
        XCTAssertEqual(star.tool, Self.stars["2.7.3a"])
        XCTAssertEqual(star.outputPolicy, ["star/Log.final.out": .home, "star/ReadsPerGene.out.tab": .home,
                                           "star/Aligned.out.bam": .stays])
        XCTAssertEqual(plan.tools.map(\.id), ["STAR", "pigz", "trim_galore"])
        let references = plan.entries.filter { $0.role == .reference }
        XCTAssertEqual(references.map(\.relativePath), ["Genome", "SA", "chrName.txt"].map { "\(index)/\($0)" })
        XCTAssertEqual(made.stagedReferencePaths["\(index)/SA"],
                       "/staging/groups/lab/batches/m-index-2.7.3a/index/staged/star-index/SA")
        XCTAssertTrue(Set(star.inputs).isSuperset(of: references.map(\.relativePath)))
        let route = try XCTUnwrap(plan.pipeline?.route)
        XCTAssertEqual([route.id, route.tool, route.toolVersion], ["star-genecounts", "STAR", "2.7.3a"])
        XCTAssertEqual(setting(plan, "multimapNmax")?.value, "10 loci, STAR's default (no --outFilterMultimapNmax)")
        XCTAssertFalse(plan.entries.contains { $0.relativePath.hasSuffix("genes.gtf") }, "GeneCounts reads the GTF through the index")
    }

    /// `--outFilterMultimapNmax 1000` is an option with source `option`, whose record line names it as C6's undocumented
    /// step (reproduction plan row GE). The argv carries it after the scripts' own flags, where `STAR_ALIGN_EXTRA` put it.
    func testMultimapNmaxIsAnOptionAndItsRecordLineNamesC6sUndocumentedStep() async throws {
        let plan = try await made(.geneCounts, star: "2.7.3a", sample: stagedSample(pairs: 1), multimapNmax: 1000).made.plan
        XCTAssertEqual(Array(plan.steps[1].arguments.suffix(4)), ["--outFileNamePrefix", "star/", "--outFilterMultimapNmax", "1000"])
        let entry = try XCTUnwrap(setting(plan, "multimapNmax"))
        XCTAssertEqual(entry.source, .option)
        XCTAssertEqual(entry.value, "1000 loci, chosen with --outFilterMultimapNmax 1000, the undocumented step of GSE304256 (C6) "
            + "that its deposited ReadsPerGene files need")
        XCTAssertEqual(plan.pipeline?.route?.settings["multimapNmax"], entry.value)
    }

    // MARK: - featureCounts (M2 item 2)

    /// subread 2.1.1 `featureCounts -p --countReadPairs -M` on exons with no `-O` and no `--fraction` (`gf_truth.sh:43-44`),
    /// `-a` the set's `derived/genes.gtf` entry by SHA-256 and never the annotation as given (BIO-COUNTING-GTF item 4).
    func testFeatureCountsReadsTheSetsGenesGTFBySHA256AndNeverTheAnnotationAsGiven() async throws {
        let (set, made) = try await made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1))
        let plan = made.plan, id = set.manifest.id
        let gtf = try XCTUnwrap(set.manifest.derived.countingGTF)
        XCTAssertEqual(plan.steps.map(\.id), ["trim-pair1", "star-align", "featurecounts"])
        let counts = plan.steps[2]
        XCTAssertEqual(counts.arguments, ["-p", "--countReadPairs", "-M", "-T", "8", "-a", "references/\(id)/derived/genes.gtf",
                                          "-o", "featurecounts/counts.txt", "star/Aligned.out.bam"])
        XCTAssertTrue(Set(counts.arguments).isDisjoint(with: ["-O", "--fraction"]))
        XCTAssertEqual(counts.outputPolicy, ["featurecounts/counts.txt": .home, "featurecounts/counts.txt.summary": .home])
        let entry = try XCTUnwrap(plan.entries.first { $0.relativePath == "references/\(id)/derived/genes.gtf" })
        XCTAssertEqual([entry.sha256, entry.reference?.path], [gtf.sha256, "derived/genes.gtf"])
        XCTAssertEqual(entry.size, gtf.size)
        XCTAssertEqual(made.sources[entry.relativePath], set.url.appendingPathComponent("derived/genes.gtf"))
        XCTAssertFalse(plan.entries.contains { $0.relativePath.contains("/annotation/") }, "never the annotation as given")
        XCTAssertNil(made.stagedReferencePaths[entry.relativePath], "the GTF goes from the Mac through shared/")
        XCTAssertEqual(plan.tools.map(\.id), ["STAR", "featureCounts", "pigz", "trim_galore"])
        let route = try XCTUnwrap(plan.pipeline?.route)
        XCTAssertEqual([route.id, route.tool, route.toolVersion], ["star-featurecounts-exon", "featureCounts", "2.1.1"])
        XCTAssertEqual(route.settings["mapping"], "STAR 2.7.11b on the genome, --outSAMtype BAM Unsorted --quantMode GeneCounts")
        XCTAssertEqual(route.settings.keys.sorted(), ["adapter", "countingGTF", "counts", "duplicates", "index", "mapping",
                                                      "multimapNmax", "trimming"])
    }

    /// Single reads drop `-p --countReadPairs` and the record says so, STAR maps one mate, and two pairs map as comma
    /// lists in pair order.
    func testSingleReadsDropThePairFlagsAndTwoPairsMapAsCommaLists() async throws {
        let single = try await made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 0, singles: 2)).made.plan
        XCTAssertEqual(Array(single.steps[1].arguments[4...5]),
                       ["--readFilesIn", "trim-singles/single1_trimmed.fq.gz,trim-singles/single2_trimmed.fq.gz"])
        XCTAssertEqual(Array(single.steps[1].arguments[6...7]), ["--readFilesCommand", "pigz"])
        XCTAssertEqual(Array(single.steps[2].arguments.prefix(3)), ["-M", "-T", "8"])
        XCTAssertTrue(setting(single, "counts")?.value.contains("single reads take no -p --countReadPairs") == true)
        let two = try await made(.geneCounts, star: "2.7.11b", sample: stagedSample(pairs: 2), trim: .none).made.plan
        XCTAssertEqual(two.steps.map(\.id), ["star-align"])
        XCTAssertEqual(Array(two.steps[0].arguments[4...6]), ["--readFilesIn", "inputs/pair1_R1.fastq.gz,inputs/pair2_R1.fastq.gz",
                                                              "inputs/pair1_R2.fastq.gz,inputs/pair2_R2.fastq.gz"])
        XCTAssertEqual(setting(two, "trimming")?.value, "Reads not trimmed")
        XCTAssertNil(setting(two, "adapter"))
    }

    // MARK: - Single-end GeneCounts (CHTC-QUANT-SINGLE-END milestone 1)

    /// GE C2's plan on one staged single-end read, untrimmed, at STAR's default loci (`scripts/repro/rnaseq/gse152418/star.sh:28-30`).
    /// The plan records one `input` at `inputs/single1.fastq.gz` with the list's size and SHA-256, that one staged path, the one file
    /// name and its size, the sheet's instrument, one `--readFilesIn` list and no `--outFilterMultimapNmax`. `counts` names a read,
    /// and its columns 3 and 4 are the words the adopt writes for single reads (`ExecutorRunAdoption.geneCountsColumnWords`). The
    /// paired plan's words stay as they were, and the bytes are pinned on `star-2.7.3a-genecounts-single.json`.
    func testTheSingleEndGeneCountsPlanPinsOneReadFileAndTheReadsStrandWords() async throws {
        let read = SalmonPlanStagedRead(path: "\(Self.staging)/reads/SE1.fastq.gz", size: 700, sha256: String(repeating: "e", count: 64))
        let sample = SalmonPlan.stagedSample(name: "SRR1", pairs: [], singles: [read], model: "Illumina NovaSeq 6000")
        let (_, made) = try await made(.geneCounts, star: "2.7.3a", sample: sample, trim: .none)
        let plan = made.plan
        XCTAssertEqual(plan.steps.map(\.id), ["star-align"])
        XCTAssertEqual(plan.entries.filter { $0.role == .input }.map { [$0.relativePath, $0.sha256, String($0.size)] },
                       [["inputs/single1.fastq.gz", read.sha256, "700"]])
        XCTAssertEqual(made.sample.stagedPaths, [read.path])
        XCTAssertEqual(plan.sample.originalFilenames, ["SE1.fastq.gz"])
        XCTAssertEqual(plan.sample.originalSizeBytes, 700)
        XCTAssertEqual(plan.sample.instrument, PlanSampleInstrument(model: "Illumina NovaSeq 6000", inferred: false))
        let argv = plan.steps[0].arguments
        XCTAssertEqual(Array(argv[4...9]), ["--readFilesIn", "inputs/single1.fastq.gz", "--readFilesCommand", "pigz", "-d", "-c"])
        XCTAssertFalse(argv.contains("--outFilterMultimapNmax"))
        let counts = "STAR GeneCounts in ReadsPerGene.out.tab: a uniquely mapped read counted for the one gene whose exons it "
            + "overlaps, in three columns, unstranded, the read on the gene's strand and the read on the other strand"
        XCTAssertEqual(setting(plan, "counts")?.value, counts)
        XCTAssertEqual(plan.pipeline?.route?.settings["counts"], counts)
        let adopt = ExecutorRunAdoption.geneCountsColumnWords(paired: false)
        XCTAssertTrue(adopt.contains("Columns 3 (the read on the gene's strand) and 4 (the read on the other strand)"), adopt)
        XCTAssertEqual(STARPlan.countsWords(.geneCounts, paired: true),
                       "STAR GeneCounts in ReadsPerGene.out.tab: a uniquely mapped pair counted for the one gene whose exons it "
                       + "overlaps, in three columns, unstranded, read 1 on the gene's strand and read 2 on the gene's strand")
        try assertPinned(plan, "star-2.7.3a-genecounts-single.json")
    }

    // MARK: - Refusals

    /// An index of another STAR version or of another GTF, and a sample of gzip and plain reads, are refused in words.
    func testAnIndexOfAnotherSTAROrGTFAndMixedReadsAreRefusedInWords() async throws {
        let set = try await builtSet()
        let key = try adoptIndex(set, star: "2.7.11b")
        let index = try pinIndex(set, key: key, star: "2.7.11b")
        func plan(_ star: String, _ sample: SalmonPlanSample, index: ExecutorPlanStagedIndex) throws {
            _ = try STARPlan.make(STARPlanRequest(setFolder: set.url, sample: sample, pins: try pins(star: star),
                                                  chain: .geneCounts, index: index, trim: .none))
        }
        let other = words { try plan("2.7.3a", self.stagedSample(pairs: 1), index: index) }
        XCTAssertEqual(other, "The plan maps with STAR 2.7.3a, and the index star-2.7.11b-sa7-sparse2 was built by STAR 2.7.11b. "
            + "STAR maps only on an index of its own version, so map with STAR 2.7.11b.")
        var mixed = stagedSample(pairs: 1)
        mixed.pairs[0].r2.name = "SRR1_2.fastq"
        let both = words { try plan("2.7.11b", mixed, index: index) }
        XCTAssertTrue(both.contains("holds gzip reads and plain reads"), both)
        var oldGTF = index
        oldGTF.record.key.countingGTFSHA256 = String(repeating: "f", count: 64)
        let gtf = words { try plan("2.7.11b", self.stagedSample(pairs: 1), index: oldGTF) }
        XCTAssertTrue(gtf.contains("was built from a derived/genes.gtf of SHA-256 \(String(repeating: "f", count: 64))"), gtf)
        XCTAssertTrue(gtf.contains("lungfish-cli rnaseq index-plan --set \(set.manifest.id) --star 2.7.11b"), gtf)
        let none = words { _ = try ExecutorPlanStagedIndex.pin(setID: set.manifest.id, key: "star-2.7.3a-sa7-sparse2",
                                                               store: STARIndexRecordStore(storageRoot: self.storageRoot),
                                                               star: try XCTUnwrap(Self.stars["2.7.3a"]), layout: Self.layout) }
        XCTAssertTrue(none.contains("rnaseq index-plan") && none.contains("rnaseq index-adopt"), none)
    }

    /// A sample whose staged paths and read files differ in number is refused, with a count of 1 in the singular
    /// (RNASEQ-IMPORT-COUNT-OF-ONE).
    func testStagedPathsOfAnotherCountThanReadFilesNameACountOfOneInTheSingular() async throws {
        func refusal(_ sample: SalmonPlanSample) async -> String {
            do {
                _ = try await made(.geneCounts, star: "2.7.3a", sample: sample, trim: .none)
                return "no refusal"
            } catch {
                return (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
        var pair = stagedSample(pairs: 1)
        pair.stagedPaths = Array((pair.stagedPaths ?? []).prefix(1))
        let fewer = await refusal(pair)
        XCTAssertEqual(fewer, "The sample SRR1 names 1 read file in the staging folder for its 2 read files, so name each read file by its path in the staging folder.")
        var single = stagedSample(pairs: 0, singles: 1)
        single.stagedPaths = (single.stagedPaths ?? []) + ["\(Self.staging)/reads/extra.fastq.gz"]
        let more = await refusal(single)
        XCTAssertEqual(more, "The sample SRR1 names 2 read files in the staging folder for its 1 read file, so name each read file by its path in the staging folder.")
    }

    // MARK: - The request rule and the batch (M2 item 3)

    /// 8 CPUs, 29,696 MiB and 60 GiB for a 50 M pair cynomolgus sample (BIO-LINUX-HOST item 9), 31,744 MiB and 100 GiB at
    /// 100 M, pairs estimated from the reads' bytes, and a genome with no measured figures takes the person's or is refused.
    func testTheRequestRuleAsksTheMeasuredFiguresAndAnUnmeasuredGenomeTakesThePersons() async throws {
        let (set, made) = try await made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1))
        var macaque = set.manifest
        macaque.assembly.name = "Macaca_fascicularis_6.0"
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: made, millionPairs: 50),
                       SalmonPlanSubmit.Figures(memoryMiB: 29_696, cpus: 8, diskGiB: 60))
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: made, millionPairs: 100),
                       SalmonPlanSubmit.Figures(memoryMiB: 31_744, cpus: 8, diskGiB: 100))
        let big = try await self.made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1, size: 3_500_000_000)).made
        XCTAssertEqual(STARPlanSubmit.estimatedMillionPairs(big.plan), 50, accuracy: 1e-9)
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: big).memoryMiB, 29_696)
        let unmeasured = words { _ = try STARPlanSubmit.figures(for: set.manifest, made: made, memoryMiB: 9000) }
        XCTAssertTrue(unmeasured.contains("no measured figures for STAR on") && unmeasured.hasSuffix(
            "Give --request-cpus, --request-disk-gib."), unmeasured)
        XCTAssertEqual(try STARPlanSubmit.figures(for: set.manifest, made: made, memoryMiB: 9000, cpus: 8, diskGiB: 30),
                       SalmonPlanSubmit.Figures(memoryMiB: 9000, cpus: 8, diskGiB: 30))
        XCTAssertTrue(words { _ = try STARPlanSubmit.figures(for: macaque, made: made, cpus: 4) }.contains("--runThreadN 8"))
    }

    /// A bundle of `pairs` plain 2x150 bp pairs of 736 bytes each: 63 character headers make 368 bytes a record.
    func plainPairBundle(pairs: Int) throws -> URL {
        let bundle = root.appendingPathComponent("imports/plain.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        for mate in [1, 2] {
            let text = (1...pairs).map { i in
                "@SIM\(String(format: "%06d", i))/\(mate)" + String(repeating: "x", count: 51) + "\n" + String(repeating: "A", count: 150)
                    + "\n+\n" + String(repeating: "I", count: 150) + "\n"
            }.joined()
            try Data(text.utf8).write(to: bundle.appendingPathComponent("plain_R\(mate).fastq"))
        }
        FASTQMetadataStore.save(
            PersistedFASTQMetadata(ingestion: IngestionMetadata(pairingMode: .pairedEnd, pairingSource: .detected, recipeApplied: nil)),
            for: bundle.appendingPathComponent("plain_R1.fastq"))
        return bundle
    }

    /// STAR-PLAN-DISK-ESTIMATE-GZIP-RATE. Gzip reads keep 140 bytes a pair. Plain reads take their bytes a pair from their first
    /// 1,000 records, and the disk adds the plain bytes beyond the gzip rate, so a plain 2x150 bp sample of 50 M pairs (36.8 GB)
    /// asks for 100 GiB, where 36.8 GB at 140 bytes a pair (263 M pairs) asked for 220 GiB.
    func testPlainReadsTakeTheirBytesAPairFromTheirFirstRecordsAndTheDiskAddsTheBytesBeyondTheGzipRate() async throws {
        var sample = try await SalmonPlan.sample(bundle: try plainPairBundle(pairs: 1_200), scratch: root.appendingPathComponent("scratch"))
        // The files claim 18.4 GB a mate, 36.8 GB in all, which is 50 M pairs at 736 bytes a pair.
        func claimed(_ read: SalmonPlanRead) -> SalmonPlanRead {
            SalmonPlanRead(name: read.name, sha256: read.sha256, size: 18_400_000_000, source: read.source)
        }
        sample.pairs = sample.pairs.map { SalmonPlanSample.Pair(r1: claimed($0.r1), r2: claimed($0.r2)) }
        let (set, plain) = try await made(.featureCounts, star: "2.7.11b", sample: sample)
        var macaque = set.manifest
        macaque.assembly.name = "Macaca_fascicularis_6.0"
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: plain),
                       SalmonPlanSubmit.Figures(memoryMiB: 29_696, cpus: 8, diskGiB: 100))
        // A person's million pairs still wins, and the plain bytes beyond 140 a pair of those 100 M are the disk's added term.
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: plain, millionPairs: 100).diskGiB, 130)
        // Gzip reads keep the rate: 7 GB of them are 50 M pairs, as they were.
        let gzip = try await made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1, size: 3_500_000_000)).made
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: gzip), SalmonPlanSubmit.Figures(memoryMiB: 29_696, cpus: 8, diskGiB: 60))
    }

    /// The batch reads each index file where the index run left it and copies the GTF from the Mac, and no plan byte
    /// holds a request figure or a staging path.
    func testTheBatchReadsTheIndexWhereItWasStagedAndNoPlanByteHoldsAFigure() async throws {
        let (_, made) = try await made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1))
        let figures = SalmonPlanSubmit.Figures(memoryMiB: 29_696, cpus: 8, diskGiB: 60)
        XCTAssertEqual(STARPlanSubmit.job(made, figures: figures).stagedReferencePaths, made.stagedReferencePaths)
        let image = ExecutorPlanImageRecord(
            sif: ExecutorPlanImageFile(fileName: "lge-tools.sif", sha256: String(repeating: "d", count: 64), size: 100),
            imageManifest: made.plan.imageManifest)
        let folder = root.appendingPathComponent("star-counts", isDirectory: true)
        let batch = try STARPlanSubmit.write([(made, figures)], image: image, layout: Self.layout, into: folder)
        XCTAssertEqual(batch.samples, ["SRR1"])
        let files = try String(contentsOf: folder.appendingPathComponent("staging-files.json"), encoding: .utf8)
        XCTAssertTrue(files.contains("/staging/groups/lab/batches/m-index-2.7.11b/index/staged/star-index/Genome"), files)
        let planText = String(decoding: try made.plan.encoded(), as: UTF8.self)
        XCTAssertFalse(planText.contains("29696") || planText.contains("/staging/"), "no figure or staging path in a plan byte")
    }

    // MARK: - The guards of a STAR batch and its request rule (lane W3-8)

    /// The request figures of a 50 M pair cynomolgus sample.
    static let requestFigures = SalmonPlanSubmit.Figures(memoryMiB: 29_696, cpus: 8, diskGiB: 60)

    /// The image a batch of `made` is written for.
    func imageRecord(of made: STARPlanOutcome) -> ExecutorPlanImageRecord {
        ExecutorPlanImageRecord(
            sif: ExecutorPlanImageFile(fileName: "lge-tools.sif", sha256: String(repeating: "d", count: 64), size: 100),
            imageManifest: made.plan.imageManifest)
    }

    /// STAR-STAGED-READ-NAMED-LIKE-INDEX-FILE. A job takes each file it reads by its name, so a staged read named like an index
    /// file that the same job reads from the staging folder (the stand-in index holds Genome, SA and chrName.txt) would land
    /// on it. The write and the dry run refuse it with the read named and the way out, and leave no folder.
    func testAStagedReadNamedLikeAnIndexFileIsRefusedAtWrite() async throws {
        let read = SalmonPlanStagedRead(path: "\(Self.staging)/reads/SA", size: 700, sha256: String(repeating: "e", count: 64))
        let sample = SalmonPlan.stagedSample(name: "SRR1", pairs: [], singles: [read])
        let (_, made) = try await made(.featureCounts, star: "2.7.11b", sample: sample)
        let expected = ExecutorPlanError(
            field: "stagedPaths", reason: "The read \(read.path) of sample SRR1 has the name SA of an index file the job reads, "
                + "and a job takes each file by its name, so rename the read file.")
        let folder = root.appendingPathComponent("read-named-sa", isDirectory: true)
        XCTAssertThrowsError(try STARPlanSubmit.write(
            [(made, Self.requestFigures)], image: imageRecord(of: made), layout: Self.layout, into: folder)) {
            XCTAssertEqual($0 as? ExecutorPlanError, expected)
        }
        XCTAssertThrowsError(try ExecutorPlanBatchWriter.dryRun(
            [STARPlanSubmit.job(made, figures: Self.requestFigures)], image: imageRecord(of: made), layout: Self.layout)) {
            XCTAssertEqual($0 as? ExecutorPlanError, expected)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "no folder is left")
    }

    /// STAR-PLAN-GENES-GTF-NOT-HASHED-AT-WRITE. The plan pins `derived/genes.gtf` by the digest in the set's manifest, and the
    /// batch lists the Mac file to copy. A GTF changed after the set was built is refused at write and in a dry run, with the
    /// file, both digests and the way back named, while the GTF as built still writes.
    func testAGTFChangedAfterTheSetWasBuiltIsRefusedAtWrite() async throws {
        let (set, made) = try await made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1))
        let gtf = set.url.appendingPathComponent(try set.manifest.requireCountingGTF().path)
        let entry = try XCTUnwrap(made.plan.entries.first { $0.role == .reference && $0.reference?.index == nil })
        XCTAssertEqual(entry.sha256, try PortableDigest.sha256Hex(ofFileAt: gtf), "the set is as it was built")
        let whole = root.appendingPathComponent("gtf-as-built", isDirectory: true)
        XCTAssertNoThrow(try STARPlanSubmit.write(
            [(made, Self.requestFigures)], image: imageRecord(of: made), layout: Self.layout, into: whole))

        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: gtf.path)
        try (try Data(contentsOf: gtf) + Data("# edited\n".utf8)).write(to: gtf)
        let found = try PortableDigest.sha256Hex(ofFileAt: gtf)
        let expected = ExecutorPlanError(
            field: "entries", reason: "The file \(gtf.path) is not the file the plan of SRR1 pins as \(entry.relativePath). "
                + "It has the SHA-256 \(found), and the plan pins \(entry.sha256), so it changed after its set was built. "
                + "Put the original file back, or move the set's folder to the Trash, build the set again and write the plan again.")
        let folder = root.appendingPathComponent("gtf-changed", isDirectory: true)
        XCTAssertThrowsError(try STARPlanSubmit.write(
            [(made, Self.requestFigures)], image: imageRecord(of: made), layout: Self.layout, into: folder)) {
            XCTAssertEqual($0 as? ExecutorPlanError, expected)
        }
        XCTAssertThrowsError(try ExecutorPlanBatchWriter.dryRun(
            [STARPlanSubmit.job(made, figures: Self.requestFigures)], image: imageRecord(of: made), layout: Self.layout)) {
            XCTAssertEqual($0 as? ExecutorPlanError, expected)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "no folder is left")
    }

    /// STAR-PLAN-REQUEST-FIT-BY-ASSEMBLY-NAME. The fit was measured on an index of --genomeSAsparseD 2. An adopted index of
    /// another sparseness holds a suffix array of another size, so the fit's memory and disk are not asked for it. The
    /// person's figures still win, and an index of the default sparseness keeps the fit.
    func testAnIndexOfAnotherSparsenessTakesNoMeasuredFigure() async throws {
        let (set, made) = try await made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1))
        var macaque = set.manifest
        macaque.assembly.name = "Macaca_fascicularis_6.0"
        var dense = made
        dense.index.genomeSAsparseD = 1
        let refused = words { _ = try STARPlanSubmit.figures(for: macaque, made: dense, millionPairs: 50) }
        XCTAssertEqual(refused, "LGE has no measured figures for STAR on an index built with --genomeSAsparseD 1, since its "
            + "measured jobs read an index built with --genomeSAsparseD 2 and an index of another sparseness holds a suffix array "
            + "of another size. Run one sample on a small job and read STAR's own peak memory and the job's disk. "
            + "Give --request-memory-mib, --request-disk-gib.")
        let memoryOnly = words { _ = try STARPlanSubmit.figures(for: macaque, made: dense, millionPairs: 50, memoryMiB: 49_152) }
        XCTAssertTrue(memoryOnly.hasSuffix("Give --request-disk-gib."), memoryOnly)
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: dense, memoryMiB: 49_152, cpus: 8, diskGiB: 80),
                       SalmonPlanSubmit.Figures(memoryMiB: 49_152, cpus: 8, diskGiB: 80))
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: made, millionPairs: 50), Self.requestFigures)
    }

    /// STAR-PLAN-README-INDEX-OPENING. An index file that an earlier run left is in the staging folder already and has no
    /// source on the Mac, so the README of a batch that reads one never says that each file other than the image and a
    /// barcode list has a source. A batch with no staged index keeps the sentence it has.
    func testTheReadmeOfABatchThatReadsAStagedIndexDoesNotGiveEveryFileASource() async throws {
        func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let (_, made) = try await made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1))
        let folder = root.appendingPathComponent("index-batch", isDirectory: true)
        try STARPlanSubmit.write([(made, Self.requestFigures)], image: imageRecord(of: made), layout: Self.layout, into: folder)
        let readme = flat(try String(contentsOf: folder.appendingPathComponent("README.txt"), encoding: .utf8))
        let every = "Each file other than the image and a barcode list you supplied also has a source"
        XCTAssertFalse(readme.contains(every), readme)
        // The sample's reads are staged too (EXECUTOR-README-STAGED-READS-WORDS), so the sentence names them with the image.
        XCTAssertTrue(readme.contains("Each file other than the image, the reads, a barcode list you supplied and an index file an "
            + "earlier run left also has a source, the file on the Mac to copy or link. The reads are in the staging folder already."), readme)
        let plain = ExecutorPlanBatchReadme.schemaTwoText(
            layout: Self.layout, image: imageRecord(of: made).sif, maxJobs: 10, home: [], staged: [], placements: [])
        XCTAssertTrue(flat(plain).contains(every + ", the file on the Mac to copy or link."), plain)
    }
}
