// SalmonIndexCacheTests.swift - The one owner of the salmon index cache (Phase 5.1 lane RS-INDEX)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
@testable import LungfishCore
@testable import LungfishWorkflow
import LungfishTestSupport

final class SalmonIndexCacheTests: XCTestCase {
    var base: URL!
    var root: URL!
    var capture: URL!
    var stand: ManagedTestStandIn!
    /// Standard error as it was before `startCapturingStandardError`, and the file that holds what it was sent since.
    var savedStandardError: Int32 = -1
    var standardErrorFile: URL?

    static let route = "LGE does not build this index on Linux yet: run salmon there, or nf-core/rnaseq, and bring its "
        + "salmon folders into a project with lungfish-cli import rnaseq"
    static let roomy = RunFitHostFacts(physicalMemoryBytes: 68_719_476_736)

    /// A stand-in for salmon 2.x. `--version` prints the version the test set. `index` logs its arguments, keeps a copy
    /// of the gentrome and the decoy list, and writes `info.json` and two files in the `-i` folder. `badk` makes its
    /// `info.json` say k 25, and `compete` moves a whole published folder to the final path before it exits. `die` ends
    /// it by SIGKILL, as macOS ends a process when the Mac runs out of memory, and `noisy` writes 30 lines to stderr and
    /// exits 1.
    static func salmonScript(capture: URL) -> String {
        let c = capture.path
        return """
        #!/bin/sh
        echo "$*" >> "\(c)/log"
        case "$1" in
          --version) echo "salmon $(/bin/cat "\(c)/version")"; exit 0 ;;
          index) shift ;;
          *) exit 2 ;;
        esac
        t=""; d=""; i=""; k=""
        while [ $# -gt 0 ]; do
          case "$1" in
            -t) t="$2"; shift 2 ;;
            -d) d="$2"; shift 2 ;;
            -i) i="$2"; shift 2 ;;
            -k) k="$2"; shift 2 ;;
            *) shift ;;
          esac
        done
        [ -f "\(c)/die" ] && kill -9 $$
        [ -f "\(c)/noisy" ] && { for n in $(/usr/bin/seq 1 30); do echo "line $n" >&2; done; exit 1; }
        # `gate` is a FIFO the test holds open. A run has logged its line by now, and it waits here for the test to write one.
        [ -p "\(c)/gate" ] && { read -r _ < "\(c)/gate"; }
        /bin/cp "$t" "\(c)/gentrome.fa"
        /bin/mkdir -p "$i"
        n=0
        # With no decoy list salmon still writes the decoy pair, as the sha256 of empty input.
        decoy=', "decoy_seq_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "decoy_name_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"'
        if [ -n "$d" ]; then
          /bin/cp "$d" "\(c)/decoys.txt"
          n=$(/usr/bin/grep -c . "$d")
          decoy=', "decoy_seq_hash": "dseq1", "decoy_name_hash": "dname1"'
        fi
        [ -f "\(c)/badk" ] && k=25
        printf '{"k": %s, "salmon_version": "%s", "num_decoys": %s, "seq_hash": "seq1", "name_hash": "name1"%s}\\n' \\
          "$k" "$(/bin/cat "\(c)/version")" "$n" "$decoy" > "$i/info.json"
        echo x > "$i/refseq.bin"
        echo y > "$i/index.ssi"
        if [ -f "\(c)/compete" ]; then
          stage=$(/usr/bin/dirname "$i")
          name=$(/usr/bin/basename "$stage")
          name=${name#.}
          name=${name%%.creating-*}
          /bin/mv "\(c)/competitor" "$(/usr/bin/dirname "$stage")/$name"
        fi
        exit 0
        """
    }

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("salmon-index-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("root", isDirectory: true)
        capture = base.appendingPathComponent("capture", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        stand = try ManagedTestStandIn(prefix: "salmon-index-home")
        try stand.install("salmon", script: Self.salmonScript(capture: capture))
        try setVersion("2.11.0")
    }

    override func tearDownWithError() throws {
        stopCapturingStandardError()
        stand?.remove()
        try? FileManager.default.removeItem(at: base)
    }

    /// Writes the environment's package record, which the cache reads with no process, and the version the stand-in prints.
    func setVersion(_ version: String) throws {
        let meta = stand.home.appendingPathComponent(".lungfish/conda/envs/salmon/conda-meta", isDirectory: true)
        try? FileManager.default.removeItem(at: meta)
        try FileManager.default.createDirectory(at: meta, withIntermediateDirectories: true)
        try Data(#"{"name":"salmon","version":"\#(version)","build":"h0_0"}"#.utf8)
            .write(to: meta.appendingPathComponent("salmon-\(version)-h0_0.json"))
        try Data(version.utf8).write(to: capture.appendingPathComponent("version"))
    }

    func makeSet(release: String = "7") async throws -> ReferenceSetOutcome {
        let inputs = base.appendingPathComponent("inputs-\(release)", isDirectory: true)
        try FileManager.default.createDirectory(at: inputs, withIntermediateDirectories: true)
        try Data(ReferenceSetOwnerTests.genome.utf8).write(to: inputs.appendingPathComponent("genome.fa"))
        try Data(ReferenceSetOwnerTests.annotation.utf8).write(to: inputs.appendingPathComponent("genes.gtf"))
        let request = ReferenceSetRequest(
            name: "Test set", species: "Testus examplus", assemblyName: "T1", annotationSource: "TestDB",
            annotationRelease: release, genome: inputs.appendingPathComponent("genome.fa"),
            annotation: inputs.appendingPathComponent("genes.gtf"), extras: [], layout: .lge)
        let owner = ReferenceSetOwner(
            storageRoot: root, deriver: StandInTranscriptDeriver(), provenanceWriter: ProvenanceWriter(signingProvider: nil))
        return try await owner.build(request)
    }

    func cache(host: RunFitHostFacts = SalmonIndexCacheTests.roomy, free: Int64 = 1_000_000_000_000) -> SalmonIndexCache {
        SalmonIndexCache(
            storageRoot: root,
            runner: NativeToolRunner(toolsDirectory: nil, homeDirectory: stand.home, appIdentity: .preview),
            provenanceWriter: ProvenanceWriter(signingProvider: nil), host: host, freeSpace: { _ in free })
    }

    func ensure(_ request: SalmonIndexRequest, host: RunFitHostFacts = SalmonIndexCacheTests.roomy,
                free: Int64 = 1_000_000_000_000) async throws -> SalmonIndexOutcome {
        try await cache(host: host, free: free).ensure(request, linuxRoute: Self.route, argv: ["lungfish-cli", "rnaseq", "index"])
    }

    /// Each line the stand-in logged, one a run.
    func log() -> [String] {
        let text = (try? String(contentsOf: capture.appendingPathComponent("log"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    func indexRuns() -> Int { log().filter { $0.hasPrefix("index ") }.count }

    func setFolder(_ id: String) -> URL {
        root.appendingPathComponent("\(SalmonIndexCache.folderName)/\(id)", isDirectory: true)
    }

    func entries(_ folder: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// A result folder whose record holds the hashes given, as a quantification's record names its index.
    @discardableResult
    func result(_ name: String, naming hashes: [String]) throws -> URL {
        let folder = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = "{\"index\": [" + hashes.map { "\"\($0)\"" }.joined(separator: ", ") + "]}\n"
        try Data(text.utf8).write(to: folder.appendingPathComponent(".lungfish-provenance.json"))
        return folder
    }

    static let builtHashes = ["seq1", "name1", "dseq1", "dname1"]

    // MARK: - Row 1, key and reuse

    func testASecondRequestOfTheSameKeyReusesTheIndexAndStartsNoSalmon() async throws {
        let set = try await makeSet()
        let first = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        let second = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        XCTAssertFalse(first.reused)
        XCTAssertTrue(second.reused)
        XCTAssertEqual(second.url, first.url)
        XCTAssertEqual(second.hashes, first.hashes)
        XCTAssertEqual(first.url.lastPathComponent, "salmon-2.11.0-k31-genome-decoys")
        XCTAssertEqual(indexRuns(), 1, "the second request starts no salmon index")
        XCTAssertFalse(log().contains { $0.contains("--version") }, "the version comes from the environment, not a process")
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [first.url.lastPathComponent])
    }

    func testAChangedSetSalmonVersionKOrDecoysMakesANewFolder() async throws {
        let set = try await makeSet()
        let other = try await makeSet(release: "8")
        XCTAssertNotEqual(set.manifest.id, other.manifest.id)
        var folders = Set<URL>()
        folders.insert(try await ensure(SalmonIndexRequest(setID: set.manifest.id)).url)
        folders.insert(try await ensure(SalmonIndexRequest(setID: other.manifest.id)).url)
        folders.insert(try await ensure(SalmonIndexRequest(setID: set.manifest.id, k: 25)).url)
        folders.insert(try await ensure(SalmonIndexRequest(setID: set.manifest.id, decoys: .none)).url)
        try setVersion("2.12.0")
        let newer = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        folders.insert(newer.url)
        XCTAssertEqual(folders.count, 5)
        XCTAssertEqual(indexRuns(), 5)
        XCTAssertEqual(newer.url.lastPathComponent, "salmon-2.12.0-k31-genome-decoys")
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [
            "salmon-2.11.0-k25-genome-decoys", "salmon-2.11.0-k31-genome-decoys", "salmon-2.11.0-k31-no-decoys",
            "salmon-2.12.0-k31-genome-decoys",
        ])
    }

    func testABuildThatLosesTheRenameRemovesItsStageAndReturnsThePublishedIndex() async throws {
        let set = try await makeSet()
        let first = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        try FileManager.default.moveItem(at: first.url, to: capture.appendingPathComponent("competitor"))
        try Data().write(to: capture.appendingPathComponent("compete"))
        let second = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        XCTAssertTrue(second.reused)
        XCTAssertEqual(second.url, first.url)
        XCTAssertEqual(second.hashes, first.hashes)
        XCTAssertEqual(indexRuns(), 2)
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [first.url.lastPathComponent], "no stage is left")
    }

    // MARK: - Two builds of one key (RNASEQ-INDEX-TWO-BUILDS-ONE-KEY)

    /// Points standard error at a file until `stopCapturingStandardError`, so a test reads the line a waiting build says.
    func startCapturingStandardError() throws {
        let file = base.appendingPathComponent("stderr.txt")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        fflush(stderr)
        savedStandardError = dup(STDERR_FILENO)
        dup2(handle.fileDescriptor, STDERR_FILENO)
        try handle.close()
        standardErrorFile = file
    }

    func capturedStandardError() -> String {
        standardErrorFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    func stopCapturingStandardError() {
        guard savedStandardError >= 0 else { return }
        fflush(stderr)
        dup2(savedStandardError, STDERR_FILENO)
        close(savedStandardError)
        savedStandardError = -1
    }

    /// The first build is held inside salmon at a gate while the second starts, so the second meets a build of its own key
    /// that has not published. The test holds the gate's write end, so the stand-in reads a line and never an end of file.
    func testTwoBuildsOfOneKeyBuildOnceAndTheSecondSaysThatItWaits() async throws {
        let set = try await makeSet()
        let request = SalmonIndexRequest(setID: set.manifest.id)
        let gate = capture.appendingPathComponent("gate")
        XCTAssertEqual(mkfifo(gate.path, 0o600), 0)
        let writer = open(gate.path, O_RDWR)
        XCTAssertGreaterThanOrEqual(writer, 0)
        let lines = Array("go\ngo\n".utf8)
        defer {
            _ = write(writer, lines, lines.count)
            close(writer)
        }
        try startCapturingStandardError()
        defer { stopCapturingStandardError() }

        // Each build has its own runner, as two runs of `lungfish-cli rnaseq index` have, since one runner would hold the second
        // build behind the first before it reached the key.
        let firstCache = cache()
        let secondCache = cache()
        let route = Self.route
        let first = Task { try await firstCache.ensure(request, linuxRoute: route, argv: ["lungfish-cli", "rnaseq", "index"]) }
        let inside = await waitUntil(budget: .lookup) { self.indexRuns() == 1 }
        let second = Task { try await secondCache.ensure(request, linuxRoute: route, argv: ["lungfish-cli", "rnaseq", "index"]) }
        let line = "Another Lungfish run is building the salmon index salmon-2.11.0-k31-genome-decoys of set \(set.manifest.id). "
            + "Waiting for it to finish, then using its index."
        let said = await waitUntil(budget: .standard) { self.capturedStandardError().contains(line) }
        let heard = capturedStandardError()
        let ran = log()
        // Both builds are let go and joined before any assertion, so a failed assertion leaves no stand-in at the gate.
        _ = write(writer, lines, lines.count)
        let built = try await first.value
        let waited = try await second.value

        XCTAssertTrue(inside, "the first build starts salmon index")
        XCTAssertFalse(built.reused)
        XCTAssertEqual(indexRuns(), 1, "salmon builds the index once. The stand-in ran \(log())")
        XCTAssertTrue(waited.reused, "the second build uses the index the first published")
        XCTAssertEqual(waited.url, built.url)
        XCTAssertEqual(waited.hashes, built.hashes)
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [built.url.lastPathComponent], "no stage and no lock file is left")
        XCTAssertTrue(said, "the second build says that it waits. Standard error held \(heard), and salmon had run \(ran)")
    }

    // MARK: - The set's bytes (RNASEQ-INDEX-SET-BYTES-UNCHECKED)

    /// Writes another base over the first one after the first header, so the file keeps its length and the size check of
    /// `settled` passes. Only a hash tells it from the file the manifest names.
    func changeOneBase(in url: URL) throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        var data = try Data(contentsOf: url)
        let first = try XCTUnwrap(data.firstIndex(of: 0x0A)) + 1
        data[first] = data[first] == 0x41 ? 0x43 : 0x41
        try data.write(to: url)
    }

    /// What `ensure` throws for the request, nil when it builds.
    func refusal(_ request: SalmonIndexRequest) async -> Error? {
        do {
            _ = try await ensure(request)
            return nil
        } catch {
            return error
        }
    }

    func testABuildRefusesAGenomeOrTranscriptsItReadsThatChangedAfterTheSetWasBuiltAndNamesTheFile() async throws {
        let genomeSet = try await makeSet(release: "7")
        let transcriptsSet = try await makeSet(release: "8")
        let genome = genomeSet.manifest.genome.path
        let transcripts = transcriptsSet.manifest.derived.transcripts.path
        try changeOneBase(in: genomeSet.url.appendingPathComponent(genome))
        try changeOneBase(in: transcriptsSet.url.appendingPathComponent(transcripts))
        let cases: [(ReferenceSetOutcome, String, SalmonIndexDecoys)] = [
            (genomeSet, genome, .genome), (transcriptsSet, transcripts, .genome), (transcriptsSet, transcripts, .none),
        ]
        for (set, file, decoys) in cases {
            let error = await refusal(SalmonIndexRequest(setID: set.manifest.id, decoys: decoys))
            guard let refused = error as? ReferenceSetError, case .publishedSetDiffers(let id, let named, _) = refused else {
                XCTFail("a \(decoys.rawValue) build read \(file) of \(set.manifest.id), which changed after the set was built, and was not refused: \(String(describing: error))")
                continue
            }
            XCTAssertEqual(id, set.manifest.id)
            XCTAssertEqual(named, file)
            XCTAssertTrue(refused.localizedDescription.contains(file), refused.localizedDescription)
        }
        XCTAssertEqual(log(), [], "no salmon starts")
        for set in [genomeSet, transcriptsSet] {
            XCTAssertEqual(try entries(setFolder(set.manifest.id)), [], "no stage is left")
        }
        // A build with no decoys reads no genome, so a genome that is not the set's does not stop it.
        let plain = try await ensure(SalmonIndexRequest(setID: genomeSet.manifest.id, decoys: .none))
        XCTAssertFalse(plain.reused)
    }

    // MARK: - The hashes of a no-decoys index (RNASEQ-INDEX-NO-DECOYS-HASHES)

    /// The sha256 of empty input, which salmon writes as the decoy pair of an index built with no decoys.
    static let emptyHash = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    func testANoDecoysIndexKeepsAllFourHashesAndAResultOfTheDecoyAwareIndexIsNotAUseOfIt() async throws {
        let set = try await makeSet()
        let plain = try await ensure(SalmonIndexRequest(setID: set.manifest.id, decoys: .none))
        let aware = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        let four = ["seq1", "name1", Self.emptyHash, Self.emptyHash]
        let key = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: plain.url.appendingPathComponent("index-key.json"))) as? [String: Any])
        XCTAssertEqual([key["index_seq_hash"], key["index_name_hash"], key["index_decoy_seq_hash"], key["index_decoy_name_hash"]]
            .compactMap { $0 as? String }, four, "the key file of a no-decoys index holds the four hashes salmon wrote")
        XCTAssertEqual(plain.hashes.all, four)
        XCTAssertEqual(try cache().published(plain.key)?.hashes.all, four, "a reuse reads the same four")

        let decoyAwareResult = try result("quant-aware", naming: aware.hashes.all)
        let noDecoysResult = try result("quant-plain", naming: plain.hashes.all)
        try cache().recordUse(of: plain, resultFolder: decoyAwareResult)
        try cache().recordUse(of: plain, resultFolder: noDecoysResult)
        XCTAssertEqual(cache().liveUses(of: plain.url, hashes: plain.hashes), [noDecoysResult.standardizedFileURL.path],
                       "a result of the decoy-aware index is not a use of the no-decoys index")
    }

    // MARK: - Row 2, cleanup

    func testAUseFileIsWrittenOnceAndNeverRewritten() async throws {
        let outcome = try await ensure(SalmonIndexRequest(setID: try await makeSet().manifest.id))
        let folder = try result("quant", naming: Self.builtHashes)
        let use = try cache().recordUse(of: outcome, resultFolder: folder)
        XCTAssertEqual(use.deletingLastPathComponent(), outcome.url.appendingPathComponent("uses", isDirectory: true))
        let bytes = try Data(contentsOf: use)
        let modified = try FileManager.default.attributesOfItem(atPath: use.path)[.modificationDate] as? Date
        try result("quant", naming: ["other"])
        let again = try cache().recordUse(of: outcome, resultFolder: folder)
        XCTAssertEqual(again, use)
        XCTAssertEqual(try Data(contentsOf: use), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: use.path)[.modificationDate] as? Date, modified)
    }

    func testRemovingAnIndexWhileAUsesResultNamesItsHashesIsRefusedInWordsThatNameTheResult() async throws {
        let outcome = try await ensure(SalmonIndexRequest(setID: try await makeSet().manifest.id))
        let folder = try result("quant", naming: Self.builtHashes)
        try cache().recordUse(of: outcome, resultFolder: folder)
        XCTAssertThrowsError(try cache().remove(outcome.key)) { error in
            XCTAssertTrue(error.localizedDescription.contains(folder.path), error.localizedDescription)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.indexURL.appendingPathComponent("info.json").path))
    }

    func testAUseWhoseRecordNamesOtherHashesHoldsNothing() async throws {
        let set = try await makeSet()
        let renamed = try await ensure(SalmonIndexRequest(setID: set.manifest.id, k: 25))
        let otherFolder = try result("quant-other", naming: Self.builtHashes)
        try cache().recordUse(of: renamed, resultFolder: otherFolder)
        try result("quant-other", naming: ["seq9", "name9", "dseq9", "dname9"])

        try cache().remove(renamed.key)
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: setFolder(set.manifest.id).path), "an empty set folder goes too")
    }

    // MARK: - RNASEQ-USES-KEYED-BY-PATH

    /// A use is keyed by the path of its result, so a result that is not at that path is not found, which is not dead:
    /// it may be in a moved project. The removal is refused in words that name each such path.
    func testRemovingAnIndexWhoseUsesResultIsNotAtItsPathIsRefusedInWordsThatNameThePath() async throws {
        let set = try await makeSet()
        let outcome = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        let folder = try result("quant-moved", naming: Self.builtHashes)
        try cache().recordUse(of: outcome, resultFolder: folder)
        let elsewhere = base.appendingPathComponent("moved-project", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folder, to: elsewhere.appendingPathComponent("quant-moved", isDirectory: true))

        XCTAssertThrowsError(try cache().remove(outcome.key)) { error in
            let words = error.localizedDescription
            XCTAssertTrue(words.contains(folder.standardizedFileURL.path), words)
            XCTAssertTrue(words.contains("moved, renamed or deleted"), words)
            XCTAssertTrue(words.contains("a moved project is not seen"), words)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.indexURL.appendingPathComponent("info.json").path), "the index stays")
    }

    /// The refusal ends when the person confirms that the index may go, and a result that is gone is then as good as dead.
    func testTheRemovalGoesOnPastAnUnseenUseOnlyWhenThePersonConfirms() async throws {
        let set = try await makeSet()
        let outcome = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        let folder = try result("quant-gone", naming: Self.builtHashes)
        try cache().recordUse(of: outcome, resultFolder: folder)
        try FileManager.default.removeItem(at: folder)
        XCTAssertThrowsError(try cache().remove(outcome.key))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.url.path), "an unconfirmed removal leaves the index")

        try cache().remove(outcome.key, unseenUsesConfirmed: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outcome.url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: setFolder(set.manifest.id).path), "an empty set folder goes too")
    }

    /// A use whose result is there and names the index holds it, confirmed or not, as before.
    func testAConfirmationDoesNotLetARemovalPastAUseWhoseResultIsThere() async throws {
        let outcome = try await ensure(SalmonIndexRequest(setID: try await makeSet().manifest.id))
        try cache().recordUse(of: outcome, resultFolder: try result("quant", naming: Self.builtHashes))
        XCTAssertThrowsError(try cache().remove(outcome.key, unseenUsesConfirmed: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.url.path))
    }

    func testLaunchCleanupLeavesBothFoldersWhole() async throws {
        let manager = TempFileManager(appIdentity: .debug, temporaryDirectory: base.appendingPathComponent("tmp", isDirectory: true))
        let temporary = manager.temporaryRootURL
        let sets = temporary.appendingPathComponent("\(ReferenceSetOwner.folderName)/x.lungfishrefset", isDirectory: true)
        let stage = temporary.appendingPathComponent(
            "\(SalmonIndexCache.folderName)/x/.salmon-2.11.0-k31-genome-decoys.creating-\(UUID().uuidString)", isDirectory: true)
        let extract = temporary.appendingPathComponent("lungfish-extract-x", isDirectory: true)
        for folder in [sets, stage, extract] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("kept\n".utf8).write(to: folder.appendingPathComponent("file"))
        }
        await manager.setMaxAge(hours: 0)
        await manager.cleanupOnLaunch()
        XCTAssertTrue(FileManager.default.fileExists(atPath: sets.appendingPathComponent("file").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stage.appendingPathComponent("file").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: extract.path), "launch cleanup still removes its own folders")
    }

    func testAStageLeftByACrashGoesBeforeABuildAndAHeldStageStays() async throws {
        let set = try await makeSet()
        let folder = setFolder(set.manifest.id)
        let crashed = folder.appendingPathComponent(".salmon-2.10.0-k31-genome-decoys.creating-\(UUID().uuidString)", isDirectory: true)
        let held = folder.appendingPathComponent(".salmon-2.11.0-k31-no-decoys.creating-\(UUID().uuidString)", isDirectory: true)
        let notes = folder.appendingPathComponent("notes", isDirectory: true)
        for stage in [crashed, held, notes] {
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        }
        // A running build holds its stage with an exclusive flock on the folder.
        let descriptor = open(held.path, O_RDONLY | O_DIRECTORY)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        XCTAssertEqual(flock(descriptor, LOCK_EX | LOCK_NB), 0)
        defer { close(descriptor) }

        let outcome = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        XCTAssertEqual(try entries(folder), [held.lastPathComponent, "notes", outcome.url.lastPathComponent].sorted())
    }

    // MARK: - The need, before any process (not failing first)

    func testAHostWithLessMemoryThanTheIndexNeedsIsRefusedBeforeSalmonStarts() async throws {
        let set = try await makeSet()
        do {
            _ = try await ensure(SalmonIndexRequest(setID: set.manifest.id), host: RunFitHostFacts(physicalMemoryBytes: 17_179_869_184))
            XCTFail("a 16 GB Mac builds no index")
        } catch let error as RunFitError {
            guard case .insufficientMemory = error else { return XCTFail("\(error)") }
            let words = error.localizedDescription
            // The figure is the footprint measured at --ramLimit 16, and the words say so (BIO SF-1 of RS-INDEX).
            for part in [
                "16.56 GB", "16 GB", "17 GB", "lungfish-cli import rnaseq", "measured at --ramLimit 16", "build at --ramLimit 4",
            ] {
                XCTAssertTrue(words.contains(part), "\(part) is missing from: \(words)")
            }
        }
        XCTAssertEqual(log(), [], "no salmon process starts")
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [], "no stage is made")
        let roomier = try await ensure(SalmonIndexRequest(setID: set.manifest.id), host: RunFitHostFacts(physicalMemoryBytes: 19_327_352_832))
        XCTAssertFalse(roomier.reused)
    }

    func testAVolumeWithTooLittleFreeDiskIsRefusedBeforeSalmonStarts() async throws {
        let set = try await makeSet()
        do {
            _ = try await ensure(SalmonIndexRequest(setID: set.manifest.id), free: 1_000_000_000)
            XCTFail("a volume with 1 GB free builds no index")
        } catch let error as RunFitError {
            guard case .insufficientDisk = error else { return XCTFail("\(error)") }
            XCTAssertTrue(error.localizedDescription.contains("lungfish-cli import rnaseq"))
        }
        XCTAssertEqual(log(), [])
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [])
    }

    /// ADJ-SPIKE-ARCH item 5: a gentrome larger than GRCh38 with ERCC92's is checked again with a need scaled from it.
    func testTheScaledNeedStartsAboveTheMeasuredGentromeAndMeetsTheFiguresThere() throws {
        XCTAssertNil(SalmonIndexNeed.scaledNeed(gentromeBytes: 3_522_342_234, diskFolder: root))
        let edge = try XCTUnwrap(SalmonIndexNeed.scaledNeed(gentromeBytes: 3_522_342_235, diskFolder: root))
        XCTAssertEqual(edge.peakMemoryBytes, 17_780_281_053)
        XCTAssertEqual(edge.freeDiskBytes, 63_897_293_213)
        let larger = try XCTUnwrap(SalmonIndexNeed.scaledNeed(gentromeBytes: 3_700_000_000, diskFolder: root))
        XCTAssertEqual(larger.peakMemoryBytes, 18_668_569_878)
        XCTAssertEqual(larger.freeDiskBytes, 67_095_132_983)
        XCTAssertTrue(larger.memoryBasis.contains("scaled as 5 times the gentrome"), larger.memoryBasis)
        XCTAssertTrue(larger.diskBasis.contains("scaled as 18 times the gentrome"), larger.diskBasis)
        XCTAssertEqual(larger.diskFolder, root)
    }

    // MARK: - A salmon that fails

    func testASalmonTheMacKillsIsWordedAsMemoryAndLeavesNoStage() async throws {
        let set = try await makeSet()
        try Data().write(to: capture.appendingPathComponent("die"))
        do {
            _ = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
            XCTFail("a salmon ended by SIGKILL publishes no index")
        } catch let error as SalmonIndexError {
            guard case .invalidRequest = error else { return XCTFail("not worded as memory: \(error.localizedDescription)") }
            let words = error.localizedDescription
            for part in ["ran out of memory", "run the same command again", "lungfish-cli import rnaseq"] {
                XCTAssertTrue(words.contains(part), "\(part) is missing from: \(words)")
            }
        }
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [], "no stage is left")
    }

    func testAFailedSalmonShowsItsLastTenLines() async throws {
        let set = try await makeSet()
        try Data().write(to: capture.appendingPathComponent("noisy"))
        do {
            _ = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
            XCTFail("a salmon that exits 1 publishes no index")
        } catch let error as SalmonIndexError {
            guard case .salmonFailed = error else { return XCTFail("\(error.localizedDescription)") }
            let words = error.localizedDescription
            XCTAssertTrue(words.contains("line 30"), words)
            XCTAssertTrue(words.contains("Fix what they name"), words)
            XCTAssertFalse(words.contains("line 20"), "only the last ten lines: \(words)")
        }
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [], "no stage is left")
    }

    // MARK: - What a build writes (not failing first)

    func testTheGentromeDecoysArgvAndKeyFileAreWhatTheScriptsWrite() async throws {
        let set = try await makeSet()
        let outcome = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        let transcripts = try Data(contentsOf: set.url.appendingPathComponent("derived/transcripts.fa"))
        XCTAssertEqual(try Data(contentsOf: capture.appendingPathComponent("gentrome.fa")),
                       transcripts + Data(ReferenceSetOwnerTests.genome.utf8))
        XCTAssertEqual(try String(contentsOf: capture.appendingPathComponent("decoys.txt"), encoding: .utf8), "chr1\nMT\n")
        let argv = try XCTUnwrap(log().first).split(separator: " ").map(String.init)
        XCTAssertEqual(argv.count, 13)
        XCTAssertEqual([argv[0], argv[1], argv[3]], ["index", "-t", "-d"])
        XCTAssertEqual(Array(argv[5...]).dropLast(), ["-k", "31", "-p", "8", "--ramLimit", "4", "-i"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: outcome.url.appendingPathComponent(".work").path))

        let key = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: outcome.url.appendingPathComponent("index-key.json"))) as? [String: Any])
        XCTAssertEqual(key["setID"] as? String, set.manifest.id)
        XCTAssertEqual(key["salmonVersion"] as? String, "2.11.0")
        XCTAssertEqual(key["k"] as? Int, 31)
        XCTAssertEqual(key["decoys"] as? String, "genome-decoys")
        XCTAssertEqual(key["salmonBuild"] as? String, "salmon-2.11.0-h0_0")
        XCTAssertEqual(key["referenceSetSHA256"] as? String,
                       try ProvenanceFileHasher.sha256(of: set.url.appendingPathComponent(ReferenceSetManifest.filename)))
        XCTAssertEqual(key["argv"] as? [String], [
            "salmon", "index", "-t", "gentrome.fa", "-d", "decoys.txt", "-k", "31", "-p", "8", "--ramLimit", "4", "-i", "index",
        ])
        XCTAssertEqual([key["index_seq_hash"], key["index_name_hash"], key["index_decoy_seq_hash"], key["index_decoy_name_hash"]]
            .compactMap { $0 as? String }, Self.builtHashes)
        let record = try String(contentsOf: outcome.url.appendingPathComponent(".lungfish-provenance.json"), encoding: .utf8)
        XCTAssertTrue(record.contains("salmon"))
        for hash in Self.builtHashes { XCTAssertTrue(record.contains(hash), "the record names \(hash)") }
    }

    func testANoDecoysBuildPassesNoDecoyList() async throws {
        let set = try await makeSet()
        _ = try await ensure(SalmonIndexRequest(setID: set.manifest.id, decoys: .none))
        XCTAssertFalse(try XCTUnwrap(log().first).contains(" -d "))
        XCTAssertEqual(try Data(contentsOf: capture.appendingPathComponent("gentrome.fa")),
                       try Data(contentsOf: set.url.appendingPathComponent("derived/transcripts.fa")))
    }

    func testAnInfoFileThatDisagreesWithTheKeyPublishesNothing() async throws {
        let set = try await makeSet()
        try Data().write(to: capture.appendingPathComponent("badk"))
        do {
            _ = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
            XCTFail("an index of k 25 is not published as k 31")
        } catch let error as SalmonIndexError {
            XCTAssertTrue(error.localizedDescription.contains("k"), error.localizedDescription)
        }
        XCTAssertEqual(try entries(setFolder(set.manifest.id)), [])
    }

    /// The genome is read in 1 MiB chunks, so a header may be cut anywhere. A pin, not failing first (SWIFT SF3).
    func testDecoyNamesDoNotDependOnWhereTheChunksSplit() {
        let fasta = Data(">chr1 first\nACGT\n>MT\tmito\r\nAC\n;note\n>x\nA\n>last".utf8)
        let expected = ["chr1", "MT", "x", "last"]
        for cut in 0...fasta.count {
            var names = FASTAHeaderNames()
            names.feed(fasta.prefix(cut))
            names.feed(fasta.suffix(from: cut))
            XCTAssertEqual(names.finish(), expected, "split at byte \(cut)")
        }
    }
}
