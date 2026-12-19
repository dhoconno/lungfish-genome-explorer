// SPDX-License-Identifier: MIT
import Foundation
import LungfishCore
import LungfishIO
import Synchronization

/// A GAF alignment is a placement on a graph. It is never registered as a linear BAM track.
package struct PangenomeReadMapping: Sendable {
    package let project: URL
    package let graph: URL
    package let reads: [URL]
    package let sample: String
    package let paired: Bool
    package let preset: String
    package let threads: Int
    typealias Progress = @Sendable (Double, String) -> Void

    private final class PairingMonitor: Sendable {
        static let warning = "Falling back on single-end mapping"
        let fallback = Mutex(false)
    }

    package init(project: URL, graph: URL, reads: [URL], sample: String?, paired: Bool, preset: String, threads: Int) {
        self.project = project.standardizedFileURL
        self.graph = graph.standardizedFileURL
        self.reads = reads.map(\.standardizedFileURL)
        self.sample = sample ?? reads.first.map { url in
            let base = url.pathExtension.lowercased() == "gz" ? url.deletingPathExtension() : url
            return base.deletingPathExtension().lastPathComponent
        } ?? ""
        self.paired = paired
        self.preset = preset
        self.threads = threads
    }

    package var arguments: [String] {
        ["map-pangenome"] + reads.map(\.path) + ["--project", project.path, "--graph", graph.path,
            "--sample", sample, "--preset", preset, "--threads", String(threads), "--format", "json"]
            + (paired ? ["--paired"] : [])
    }

    private var interleaved: Bool { paired && reads.count == 1 }

    func validate() throws {
        guard PangenomeBundle.contains(graph, in: project) else {
            throw PanError("Select an imported GBZ in this project.")
        }
        guard ["short", "hifi", "ont"].contains(preset), (1...256).contains(threads),
              paired ? (preset == "short" && (1...2).contains(reads.count)) : reads.count == 1 else {
            throw PanError("Choose one FASTQ for single reads. For paired short reads, use --paired with one interleaved file or matched R1 and R2 files. Use short, hifi or ont and 1 to 256 threads.")
        }
        guard !sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, sample.utf8.count <= 256,
              sample.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw PanError("Choose a sample name of 1 to 256 bytes without control characters.")
        }
        for url in reads {
            guard inside(url), FASTQBundle.isFASTQFileURL(url) || FASTQBundle.isBundleURL(url) else {
                throw PanError("Choose FASTQ files or read bundles inside the project.")
            }
            try Self.validateBundleSelection(url)
        }
    }

    func inside(_ url: URL) -> Bool {
        let root = project.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let file = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return url.isFileURL && file.count > root.count && file.starts(with: root)
    }

    func resolvedReadFiles(in work: URL, progress: @escaping Progress) async throws -> [URL] {
        let inputs = try await CLISequenceInputMaterialization.resolveExecutionInputs(
            for: reads, tempDirectory: work, materializer: FASTQCLIMaterializer(runner: NativeToolRunner.shared),
            operationName: "pangenome mapping", progress: { progress(0.06, $0) }
        )
        // Generic sequence resolution picks the primary member of a bundle. Preserve
        // explicit physical mates selected by the mapping dialog, never a virtual preview.
        let files = try zip(reads, inputs.inputURLs).map { original, resolved -> URL in
            guard FASTQBundle.isFASTQFileURL(original),
                  let bundle = SequenceInputResolver.enclosingFASTQBundleURL(for: original),
                  !FASTQBundle.isDerivedBundle(bundle) else { return resolved }
            guard FASTQBundle.resolveAllFASTQURLs(for: bundle)?.contains(where: {
                $0.standardizedFileURL.path == original.standardizedFileURL.path
            }) == true else { throw PanError("Select the complete read file, not a bundle preview.") }
            return original
        }
        guard Set(files.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }).count == files.count else {
            throw PanError("Select different FASTQ files for R1 and R2.")
        }
        guard files.count == reads.count, files.allSatisfy({ inside($0) && FASTQBundle.isFASTQFileURL($0) }) else {
            throw PanError("Choose FASTQ files stored inside the project.")
        }
        return files
    }

    package func run(progress: @escaping @Sendable (Double, String) -> Void) async throws -> URL {
        try validate()
        let vg = try await CondaManager.shared.verifiedVGURL()
        return try await runVerified(tool: vg, progress: progress)
    }

    func runVerified(tool: URL, capacity: Capacity = Capacity(), progress: @escaping Progress) async throws -> URL {
        try validate()
        let clock = ProvenanceRunClock()
        progress(0.02, "Checking the graph and the project")
        let document = try PangenomeBundle.read(graph)
        guard case .gbz(let gbz) = document.content else {
            throw PanError("Map Reads to Pangenome requires an indexed GBZ. Import a GBZ archive first.")
        }
        let graphFile = document.location
        let graphDigest = try Self.hash(graphFile)
        guard graphDigest == document.digest else { throw PanError("The graph changed. Import the original GBZ again.") }
        let fm = FileManager.default
        let results = project.appendingPathComponent("Analyses", isDirectory: true)
        let cached = fm.fileExists(atPath: PanGiraffeIndex.folder(
            graph: graphDigest, long: preset != "short", parent: results).path)
        try checkCapacity(gbz: gbz, cached: cached, destination: results, capacity: capacity)
        try Self.ensureFolder(results)
        let id = UUID().uuidString
        let staging = results.appendingPathComponent(".mapping-\(id)", isDirectory: true)
        let output = results.appendingPathComponent("Pangenome-\(id)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let work = staging.appendingPathComponent(".work", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        progress(0.06, "Checking FASTQ records and mate names")
        let files = try await resolvedReadFiles(in: work, progress: progress)
        let inputCount = try Self.checkFASTQ(files, in: work, interleaved: interleaved)
        let snapshots = try files.map { try Self.input($0) }
        let originals = try reads.filter { CLISequenceInputMaterialization.requiresMaterialization($0) }
            .flatMap { try CLISequenceInputMaterialization.originalInputDescriptors(for: $0) }
        let durable = snapshots.filter { !($0.path.hasPrefix(work.path + "/")) } + originals
        guard !durable.isEmpty else { throw PanError("The original read data could not be recorded.") }
        let cache = try PanGiraffeIndex(graph: graphDigest, tool: Self.hash(tool), long: preset != "short",
                                        parent: results, scratch: work)
        // Recheck only when the cache disappeared during input materialization.
        if cached && preset == "short" && !cache.reused {
            try PanGiraffeIndex.checkShortReadBuild(bases: gbz.graph.forwardBaseCount)
        }
        let params = giraffeArguments(index: cache, graph: graphFile, files: files)
        let gaf = staging.appendingPathComponent("alignments.gaf")
        let log = staging.appendingPathComponent("giraffe.log")
        let tsv = staging.appendingPathComponent("evidence.tsv")
        progress(0.18, cache.reused ? "Using the saved graph index" : "Building the graph index for this read type")
        var environment = ManagedVG.environment
        environment["TMPDIR"] = work.path
        environment["HOME"] = work.path
        environment["OMP_NUM_THREADS"] = String(threads)
        environment["LC_ALL"] = "C"
        let spec = ToolProcessSpec(executableURL: tool, arguments: params,
            environment: environment,
            workingDirectory: work, stdout: .file(gaf), stderr: .capture(limit: 256 * 1024),
            label: "vg giraffe", identityHint: "vg")
        let start = clock.now
        // The bounded stderr capture retains only the tail. An early fallback
        // warning must survive subsequent diagnostic output.
        let pairing = PairingMonitor()
        let result = try await ToolProcess.run(spec) { event in
            if case .output(.stderr, let line) = event {
                if line.contains("Mapping reads") { progress(0.42, "Aligning reads with Giraffe") }
                if line.contains(PairingMonitor.warning) {
                    pairing.fallback.withLock { $0 = true }
                    progress(0.44, String(line.prefix(350)))
                }
            }
        }
        let finished = clock.now
        try Task.checkCancellation()
        guard result.isSuccess else {
            let diagnostic = String(result.stderrText.suffix(1200))
            if diagnostic.contains("Node offset") {
                throw PanError("Giraffe cannot index this graph's long segments. Rebuild the GBZ with shorter nodes and import it again.")
            }
            throw PanError("Giraffe stopped (status \(result.status)). \(diagnostic)")
        }
        let fallback = pairing.fallback.withLock { $0 } || result.stderrText.contains(PairingMonitor.warning)
        var diagnostic = result.stderrWholeLines
        if result.stderrTruncated {
            let warning = fallback ? " Giraffe reported “\(PairingMonitor.warning)”." : ""
            diagnostic = "[LGE] Earlier log lines omitted.\(warning)\n" + diagnostic
        }
        try Data(diagnostic.utf8).write(to: log)
        progress(0.73, "Checking which recorded paths follow each alignment")
        let pileup = staging.appendingPathComponent("pileup.bin")
        let (summary, indexed) = try PanReadEvidence.summarizeForMapping(gaf: gaf, gbz: gbz, tsv: tsv, pileup: pileup)
        guard summary.mapped + summary.unmapped == inputCount else {
            throw PanError("Expected \(inputCount) read ends but received \(summary.mapped + summary.unmapped) primary alignments. No result was saved.")
        }
        if !indexed {
            progress(0.88, "The reads exceed the alignment viewer's index limits. Keeping all alignments and evidence.")
        }
        progress(0.90, "Checking the inputs and recording the result")
        for snapshot in snapshots {
            guard try Self.hash(URL(fileURLWithPath: snapshot.path)) == snapshot.checksumSHA256 else {
                throw PanError("The FASTQ changed during mapping. Try again with unchanged inputs.")
            }
        }
        guard try Self.hash(graphFile) == graphDigest else { throw PanError("The graph changed during mapping.") }
        try cache.publish()
        let record = PanReadMappingRecord(graphSHA256: graphDigest, sample: sample, preset: preset,
                                         createdAt: clock.now, vgVersion: "1.79.0", summary: summary,
                                         pairing: !paired ? .singleEnd : fallback ? .singleEndFallback : .pairedInput,
                                         pileupIndexed: indexed)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: staging.appendingPathComponent("mapping.json"))
        _ = try PanReadMappingRecord.load(from: staging)
        try writeReceipt(clock: clock, started: start, finished: finished, staging: staging, destination: output,
                         command: [tool.path] + params, snapshots: durable, graphFile: graphFile,
                         index: cache, record: record, indexed: indexed)
        try fm.removeItem(at: work)
        try Task.checkCancellation()
        try Self.publish(staging, as: output)
        return output
    }

    private func giraffeArguments(index: PanGiraffeIndex, graph: URL, files: [URL]) -> [String] {
        let mode = preset == "short" ? "default" : preset == "ont" ? "r10" : "hifi"
        var arguments = ["giraffe", "-p", "-t", String(threads), "-Z", graph.path, "-b", mode,
                         "--index-basename", index.prefix.path, "-o", "gaf"]
        // Bound gapped extensions in dense duplicated loci. The full argv is included in provenance.
        if preset != "short" {
            arguments += ["--gapless-extension-limit", "20000", "--max-chain-connection", "1000",
                          "--max-dp-cells", "5000000", "--max-middle-dp-length", "150",
                          "--max-middle-gap", "32", "--max-tail-dp-length", "300"]
        }
        if index.reused {
            let names = index.filenames
            for (flag, name) in zip(["-d", "-m", "-z"], names) {
                arguments += [flag, index.destination.appendingPathComponent(name).path]
            }
        }
        if interleaved { arguments.append("-i") }
        for input in files { arguments += ["-f", input.path] }
        return arguments
    }
}
