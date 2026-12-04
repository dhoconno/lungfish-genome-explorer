import XCTest
import LungfishWorkflow
@testable import LungfishOperations
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

@MainActor
final class ReferenceBundleAnnotationImportServiceTests: XCTestCase {

    private var tempRoot: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnnotationImportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        tempRoot = nil
        try await super.tearDown()
    }

    func testAttachesBEDAsAnnotationTrackToExistingBundle() async throws {
        let bundleURL = try makeBundle(named: "M1")
        let bedURL = tempRoot.appendingPathComponent("M1.bed")
        try "chr1\t1\t12\tgeneA\t0\t+\n".write(to: bedURL, atomically: true, encoding: .utf8)

        let result = try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
            sourceURL: bedURL,
            bundleURL: bundleURL
        )

        let manifest = try BundleManifest.load(from: bundleURL)
        XCTAssertEqual(manifest.annotations.count, 1)
        XCTAssertEqual(manifest.annotations.first?.id, result.track.id)
        XCTAssertEqual(manifest.annotations.first?.name, "M1")
        XCTAssertEqual(manifest.annotations.first?.databasePath, "annotations/m1.db")
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent("annotations/m1.db").path))
        XCTAssertEqual(result.featureCount, 1)
    }

    func testExplicitInvocationIsPreservedInAnnotationImportProvenance() async throws {
        let bundleURL = try makeBundle(named: "ExactInvocation")
        let bedURL = tempRoot.appendingPathComponent("features.bed")
        try "chr1\t1\t12\tprimer\t0\t+\n".write(to: bedURL, atomically: true, encoding: .utf8)
        let argv = ["/Applications/Lungfish.app/Contents/MacOS/Lungfish", "--example-argument", "literal value"]
        _ = try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
            sourceURL: bedURL, bundleURL: bundleURL, trackID: "primers", invocationArgv: argv)
        let url = bundleURL.appendingPathComponent("annotations/primers-import-provenance.json")
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let entries = try XCTUnwrap(object?["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.last?["argv"] as? [String], argv)
    }

    func testAttachesGFFAsAnnotationTrackToExistingBundle() async throws {
        let bundleURL = try makeBundle(named: "M1")
        let gffURL = tempRoot.appendingPathComponent("M1.gff")
        try """
        ##gff-version 3
        chr1\tRefSeq\tgene\t2\t8\t.\t+\t.\tID=geneA;Name=Gene A

        """.write(to: gffURL, atomically: true, encoding: .utf8)

        let result = try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
            sourceURL: gffURL,
            bundleURL: bundleURL
        )

        let manifest = try BundleManifest.load(from: bundleURL)
        XCTAssertEqual(manifest.annotations.count, 1)
        XCTAssertEqual(manifest.annotations.first?.databasePath, "annotations/m1.db")
        XCTAssertEqual(result.featureCount, 1)
    }

    func testAttachesAnnotationTrackWithUserProvidedTrackIDAndName() async throws {
        let bundleURL = try makeBundle(named: "M1")
        let bedURL = tempRoot.appendingPathComponent("source_annotations.bed")
        try "chr1\t1\t12\tgeneA\t0\t+\n".write(to: bedURL, atomically: true, encoding: .utf8)

        let result = try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
            sourceURL: bedURL,
            bundleURL: bundleURL,
            trackID: "curated_orfs",
            trackName: "Curated ORFs"
        )

        let manifest = try BundleManifest.load(from: bundleURL)
        let track = try XCTUnwrap(manifest.annotations.first)
        XCTAssertEqual(track.id, "curated_orfs")
        XCTAssertEqual(track.name, "Curated ORFs")
        XCTAssertEqual(track.databasePath, "annotations/curated_orfs.db")
        XCTAssertEqual(result.track.id, "curated_orfs")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent("annotations/curated_orfs.db").path
        ))

        let provenanceURL = bundleURL
            .appendingPathComponent("annotations/curated_orfs-import-provenance.json")
        let provenance = try String(contentsOf: provenanceURL, encoding: .utf8)
        XCTAssertTrue(provenance.contains("\"trackID\" : \"curated_orfs\""))
        XCTAssertTrue(provenance.contains("\"trackName\" : \"Curated ORFs\""))
    }

    func testAnnotationImportRehydratesSourceCLIProvenanceToFinalDatabasePayload() async throws {
        let bundleURL = try makeBundle(named: "M1")
        let inputURL = tempRoot.appendingPathComponent("source-input.txt")
        try "source\n".write(to: inputURL, atomically: true, encoding: .utf8)
        let bedURL = tempRoot.appendingPathComponent("cli_annotations.bed")
        try "chr1\t1\t12\tgeneA\t0\t+\n".write(to: bedURL, atomically: true, encoding: .utf8)
        let sourceSidecarURL = ProvenanceRecorder.fileSidecarURL(for: bedURL)
        let startedAt = Date()
        let completedAt = startedAt.addingTimeInterval(1)
        let sourceStep = try ProvenanceStep(
            toolName: "lungfish-cli annotation export",
            toolVersion: "test",
            argv: ["lungfish-cli", "test-export", bedURL.path],
            inputs: [
                ProvenanceFileDescriptor.file(url: inputURL, format: .text, role: .input)
            ],
            outputs: [
                ProvenanceFileDescriptor.file(url: bedURL, format: .bed, role: .output)
            ],
            exitStatus: 0,
            wallTimeSeconds: 1,
            startedAt: startedAt,
            completedAt: completedAt
        )
        let sourceEnvelope = try ProvenanceRunBuilder(
            workflowName: "CLI BED export",
            workflowVersion: "test",
            toolName: "lungfish-cli annotation export",
            toolVersion: "test"
        )
        .argv(["lungfish-cli", "test-export", bedURL.path])
        .options(explicit: ["format": .string("bed")], defaults: [:], resolved: ["format": .string("bed")])
        .runtime(ProvenanceRuntimeIdentity())
        .step(sourceStep)
        .complete(exitStatus: 0, startedAt: startedAt, endedAt: completedAt)
        try ProvenanceWriter(signingProvider: nil).write(sourceEnvelope, toSidecar: sourceSidecarURL)

        let result = try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
            sourceURL: bedURL,
            bundleURL: bundleURL,
            trackID: "cli_import",
            trackName: "CLI Import"
        )

        let dbURL = bundleURL.appendingPathComponent("annotations/cli_import.db")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dbURL.path))
        XCTAssertEqual(result.featureCount, 1)

        let dbSidecarURL = bundleURL.appendingPathComponent("provenance/annotations/cli_import.db.lungfish-provenance.json")
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: dbSidecarURL))
        XCTAssertTrue(envelope.steps.contains { $0.toolName == "lungfish-cli annotation export" })
        XCTAssertTrue(envelope.steps.contains { $0.toolName == "lungfish annotation track import" })
        XCTAssertTrue(envelope.outputs.contains { $0.path == dbURL.path })
        let rehydratedOutput = envelope.steps
            .first { $0.toolName == "lungfish-cli annotation export" }?
            .outputs
            .first { $0.path == dbURL.path }
        XCTAssertEqual(rehydratedOutput?.originPath, bedURL.path)
        XCTAssertEqual(rehydratedOutput?.sourceProvenancePath, sourceSidecarURL.path)
        let importStep = try XCTUnwrap(envelope.steps.first { $0.toolName == "lungfish annotation track import" })
        XCTAssertTrue(importStep.inputs.contains { $0.path == bedURL.path })
        XCTAssertTrue(importStep.outputs.contains { $0.path == dbURL.path })
    }

    /// ANNOT-JOIN-SOURCE-STEPS-WRONG-BUILD (backlog zero lane W3B-4). A GFF3 whose own record names the build that made it
    /// attaches to a bundle whose record names another build. The GFF3's steps join the bundle's record, and a reader gives a
    /// step that names no build the root's, so each of them must name the GFF3's build.
    func testTheGFF3sOwnStepsNameTheBuildThatMadeTheGFF3NotTheBundles() async throws {
        let gffBuild = "Lungfish 2026.11.10 (13603)"
        let bundleBuild = "Lungfish 2026.11.16 (14223)"
        let bundleURL = try makeBundle(named: "Joined")
        var standing = ProvenanceEnvelope.fixture()
        standing.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: bundleBuild)
        try ProvenanceWriter().write(standing, to: bundleURL)
        let gffURL = tempRoot.appendingPathComponent("genes.gff3")
        try "##gff-version 3\nchr1\tRefSeq\tgene\t2\t8\t.\t+\t.\tID=geneA;Name=Gene A\n"
            .write(to: gffURL, atomically: true, encoding: .utf8)
        let startedAt = Date(timeIntervalSince1970: 1_000)
        let completedAt = startedAt.addingTimeInterval(1)
        let gffStep = try ProvenanceStep(
            toolName: "lungfish-cli annotation export",
            toolVersion: "test",
            argv: ["lungfish-cli", "test-export", gffURL.path],
            inputs: [],
            outputs: [ProvenanceFileDescriptor.file(url: gffURL, format: .gff3, role: .output)],
            exitStatus: 0,
            wallTimeSeconds: 1,
            startedAt: startedAt,
            completedAt: completedAt
        )
        XCTAssertNil(gffStep.runtimeIdentity, "the GFF3's step names no build, so its record's build is its own")
        let gffRecord = try ProvenanceRunBuilder(
            workflowName: "CLI GFF3 export",
            workflowVersion: "test",
            toolName: "lungfish-cli annotation export",
            toolVersion: "test"
        )
        .argv(["lungfish-cli", "test-export", gffURL.path])
        .options(explicit: ["format": .string("gff3")], defaults: [:], resolved: ["format": .string("gff3")])
        .runtime(ProvenanceRuntimeIdentity(appVersion: gffBuild))
        .step(gffStep)
        .complete(exitStatus: 0, startedAt: startedAt, endedAt: completedAt)
        try ProvenanceWriter(signingProvider: nil).write(gffRecord, toSidecar: ProvenanceRecorder.fileSidecarURL(for: gffURL))

        _ = try await ReferenceBundleAnnotationImportService(
            toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind
        ).attachAnnotationTrack(sourceURL: gffURL, bundleURL: bundleURL, trackID: "genes")

        let record = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        XCTAssertEqual(record.runtimeIdentity.appVersion, bundleBuild, "the bundle's record keeps its root and its build")
        let gffSteps = record.steps.filter { $0.toolName == "lungfish-cli annotation export" }
        XCTAssertEqual(gffSteps.count, 1, "the GFF3's step joins the bundle's record")
        XCTAssertEqual(
            gffSteps.first?.runtimeIdentity?.appVersion, gffBuild,
            "the GFF3's step names the build that made the GFF3, not the bundle's"
        )
    }

    func testAttachesCustomGFFTypeAndWritesProvenance() async throws {
        let bundleURL = try makeBundle(named: "M1")
        let gffURL = tempRoot.appendingPathComponent("custom_feature.gff3")
        try """
        ##gff-version 3
        chr1\tmhc_review\tipd_exact_gdna\t2\t8\t.\t+\t.\tID=ipd1;Name=Mafa-A1*063:01:01:01;match_type=exact_gdna

        """.write(to: gffURL, atomically: true, encoding: .utf8)

        let result = try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
            sourceURL: gffURL,
            bundleURL: bundleURL
        )

        XCTAssertEqual(result.featureCount, 1)
        let manifest = try BundleManifest.load(from: bundleURL)
        XCTAssertEqual(manifest.annotations.first?.databasePath, "annotations/custom_feature.db")

        let dbURL = bundleURL.appendingPathComponent("annotations/custom_feature.db")
        let db = try AnnotationDatabase(url: dbURL)
        let records = db.queryByRegion(chromosome: "chr1", start: 0, end: 16)
        XCTAssertEqual(records.map(\.type), ["ipd_exact_gdna"])
        XCTAssertEqual(records.map(\.name), ["Mafa-A1*063:01:01:01"])

        let provenanceURL = bundleURL
            .appendingPathComponent("annotations/\(result.track.id)-import-provenance.json")
        let provenance = try String(contentsOf: provenanceURL, encoding: .utf8)
        XCTAssertTrue(provenance.contains("\"workflowName\" : \"lungfish annotation track import\""))
        XCTAssertTrue(provenance.contains(gffURL.path))
        XCTAssertTrue(provenance.contains("custom_feature.db"))
        XCTAssertTrue(provenance.contains("\"featureCount\" : 1"))
        XCTAssertTrue(provenance.contains("\"rejectZeroFeatureTracks\" : \"true\""))
    }

    func testRejectsEmptyGFFWithoutPublishingAnnotationTrack() async throws {
        let bundleURL = try makeBundle(named: "M1")
        let gffURL = tempRoot.appendingPathComponent("empty.gff3")
        try """
        ##gff-version 3
        # no features

        """.write(to: gffURL, atomically: true, encoding: .utf8)

        do {
            _ = try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
                sourceURL: gffURL,
                bundleURL: bundleURL
            )
            XCTFail("Expected empty GFF import to fail closed")
        } catch ReferenceBundleAnnotationImportError.noImportableAnnotations(let url) {
            XCTAssertEqual(url, gffURL)
        } catch {
            XCTFail("Expected noImportableAnnotations, got \(error)")
        }

        let manifest = try BundleManifest.load(from: bundleURL)
        XCTAssertTrue(manifest.annotations.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent("annotations/empty.db").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent("annotations/empty-import-provenance.json").path
        ))
    }

    func testAnnotationImportReportsRollbackFailureWhenProvenanceRestoreFails() async throws {
        let bundleURL = try makeBundle(named: "M1")
        let provenanceURL = bundleURL.appendingPathComponent("provenance", isDirectory: true)
        try FileManager.default.createDirectory(at: provenanceURL, withIntermediateDirectories: true)
        let annotationsBlockerURL = provenanceURL.appendingPathComponent("annotations")
        try "not a directory".write(to: annotationsBlockerURL, atomically: true, encoding: .utf8)
        try setUserImmutable(true, at: annotationsBlockerURL)
        defer { try? setUserImmutable(false, at: annotationsBlockerURL) }

        let bedURL = tempRoot.appendingPathComponent("rollback_fail.bed")
        try "chr1\t1\t12\tgeneA\t0\t+\n".write(to: bedURL, atomically: true, encoding: .utf8)

        do {
            _ = try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
                sourceURL: bedURL,
                bundleURL: bundleURL,
                trackID: "rollback_fail",
                trackName: "Rollback Fail"
            )
            XCTFail("Expected annotation import rollback failure to be reported.")
        } catch let error as ProvenancePublicationRollbackError {
            XCTAssertTrue(error.originalErrorDescription.contains("provenance/annotations"))
            XCTAssertTrue(error.rollbackErrorDescription.contains("Cocoa"))
            XCTAssertTrue(error.errorDescription?.contains("rollback failed") == true)
        } catch {
            XCTFail("Expected ProvenancePublicationRollbackError, got \(error).")
        }
    }

    /// Regression test for a round-2 fix: `attachAnnotationTrack`'s `Task.detached` hop
    /// (added so the heavy parse/hash/provenance work runs off-main) removed the implicit
    /// `@MainActor` serialization that used to protect a bundle's manifest.json against
    /// concurrent read-modify-write. Two real call sites (e.g. the Import Center action and
    /// a sidebar-drop handler) attaching to the SAME bundle at the same time could each
    /// independently load/modify/save the manifest, with the second writer's save silently
    /// discarding the first writer's track entry. Fires two concurrent attaches to one
    /// bundle and asserts BOTH tracks land in the final manifest.
    func testConcurrentAttachesToSameBundleBothLandInManifest() async throws {
        let bundleURL = try makeBundle(named: "ConcurrentTarget")
        let bedAURL = tempRoot.appendingPathComponent("track_a.bed")
        try "chr1\t1\t12\tgeneA\t0\t+\n".write(to: bedAURL, atomically: true, encoding: .utf8)
        let bedBURL = tempRoot.appendingPathComponent("track_b.bed")
        try "chr1\t2\t14\tgeneB\t0\t+\n".write(to: bedBURL, atomically: true, encoding: .utf8)

        async let resultA = ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
            sourceURL: bedAURL,
            bundleURL: bundleURL,
            trackID: "track_a",
            trackName: "Track A"
        )
        async let resultB = ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
            sourceURL: bedBURL,
            bundleURL: bundleURL,
            trackID: "track_b",
            trackName: "Track B"
        )
        let (a, b) = try await (resultA, resultB)

        XCTAssertEqual(a.track.id, "track_a")
        XCTAssertEqual(b.track.id, "track_b")

        let manifest = try BundleManifest.load(from: bundleURL)
        XCTAssertEqual(
            Set(manifest.annotations.map(\.id)),
            ["track_a", "track_b"],
            "both concurrently-attached tracks must be present in the final manifest -- " +
            "neither writer's save should silently drop the other's track entry"
        )
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent("annotations/track_a.db").path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent("annotations/track_b.db").path
        ))
    }

    func testDiscoverReferenceBundlesReturnsProjectRelativeDisplayPaths() throws {
        _ = try makeBundle(named: "M1", relativePath: "Reference Sequences/M1.lungfishref")
        _ = try makeBundle(named: "M1", relativePath: "Imported/Nested/M1.lungfishref")

        let choices = try ReferenceBundleAnnotationImportService.discoverReferenceBundles(in: tempRoot)

        XCTAssertEqual(
            choices.map(\.displayPath),
            [
                "Imported/Nested/M1.lungfishref",
                "Reference Sequences/M1.lungfishref",
            ]
        )
    }

    func testManualAnnotationServicePersistsSelectionTrackAndProvenance() async throws {
        let bundleURL = try makeBundle(named: "M1")
        let annotation = SequenceAnnotation(
            type: .gene,
            name: "selection-feature",
            chromosome: "chr1",
            intervals: [AnnotationInterval(start: 2, end: 9)],
            strand: .forward
        )

        let result = try await ReferenceBundleManualAnnotationService(toolName: LungfishAppIdentity.recordedToolName).addAnnotation(
            annotation,
            toBundleAt: bundleURL
        )

        let manifest = try BundleManifest.load(from: bundleURL)
        XCTAssertEqual(result.featureCount, 1)
        XCTAssertEqual(manifest.annotations.map(\.id), ["manual_annotations"])
        XCTAssertEqual(manifest.annotations.first?.featureCount, 1)
        XCTAssertEqual(manifest.annotations.first?.databasePath, "annotations/manual_annotations.db")

        let dbURL = bundleURL.appendingPathComponent("annotations/manual_annotations.db")
        let db = try AnnotationDatabase(url: dbURL)
        let records = db.queryByRegion(chromosome: "chr1", start: 0, end: 16)
        XCTAssertEqual(records.map(\.name), ["selection-feature"])
        XCTAssertEqual(records.first?.type, "gene")
        XCTAssertEqual(records.first?.start, 2)
        XCTAssertEqual(records.first?.end, 9)

        let provenanceURL = bundleURL.appendingPathComponent("annotations/manual-annotation-provenance.json")
        let provenance = try String(contentsOf: provenanceURL, encoding: .utf8)
        XCTAssertTrue(provenance.contains("\"workflowName\" : \"lungfish manual annotation\""))
        XCTAssertTrue(provenance.contains(bundleURL.path))
        XCTAssertTrue(provenance.contains("manual_annotations.db"))
    }

    /// The attach's records name `LungfishAppVersion.short`, the version the `lungfish-cli
    /// sequence` leaves record, never a host's own such as xctest's (2.10 A42 review, Fix 4).
    func testTheAttachRecordsTheReleaseVersionOfThisProcess() async throws {
        let bundleURL = try makeBundle(named: "Versioned")
        let bedURL = tempRoot.appendingPathComponent("features.bed")
        try "chr1\t1\t12\tprimer\t0\t+\n".write(to: bedURL, atomically: true, encoding: .utf8)
        _ = try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(
            sourceURL: bedURL, bundleURL: bundleURL, trackID: "primers")

        let log = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(
            contentsOf: bundleURL.appendingPathComponent("annotations/primers-import-provenance.json")
        )) as? [String: Any])
        let entry = try XCTUnwrap((log["entries"] as? [[String: Any]])?.last)
        XCTAssertEqual(entry["workflowVersion"] as? String, LungfishAppVersion.short)
        XCTAssertEqual(entry["toolVersion"] as? String, LungfishAppVersion.short)
        XCTAssertEqual((entry["runtime"] as? [String: Any])?["appVersion"] as? String, LungfishAppVersion.short)
        let envelope = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(
            contentsOf: bundleURL.appendingPathComponent(".lungfish-provenance.json")
        )) as? [String: Any])
        XCTAssertEqual(envelope["toolVersion"] as? String, LungfishAppVersion.short)
        let step = try XCTUnwrap((envelope["steps"] as? [[String: Any]])?.last)
        XCTAssertEqual(step["toolVersion"] as? String, LungfishAppVersion.short)
    }

    /// A cancel of the calling task sets the attach's flag before `cancel()` returns, so an attach
    /// held in its parse stops as soon as the parse ends, with no pause, and leaves the bundle as
    /// it was (2.10 A42 review, Fix 5).
    func testACancelDuringTheParseStopsTheAttachAndLeavesTheBundleAsItWas() async throws {
        let bundleURL = try makeBundle(named: "Held")
        let fifo = tempRoot.appendingPathComponent("held.gff3")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0, "the held GFF3 is a FIFO")
        let before = try Self.regularFiles(in: bundleURL)
        let attach = Task {
            try await ReferenceBundleAnnotationImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).attachAnnotationTrack(sourceURL: fifo, bundleURL: bundleURL)
        }
        guard let writer = await Self.openWriter(of: fifo) else {
            attach.cancel()
            return XCTFail("The attach never opened the GFF3")
        }
        attach.cancel()
        let feature = "##gff-version 3\nchr1\ttest\tgene\t3\t9\t.\t+\t.\tID=gene1;Name=held\n"
        _ = feature.withCString { write(writer, $0, strlen($0)) }
        close(writer)

        do {
            _ = try await attach.value
            XCTFail("A cancelled attach must not add the track")
        } catch is CancellationError {
            // The flag the cancel set ends the attach once its parse ends.
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
        XCTAssertEqual(
            try Self.regularFiles(in: bundleURL), before,
            "a cancelled attach leaves every file of the bundle as it was, its manifest and records included"
        )
    }

    /// Opens the FIFO at `url` for writing once a reader holds it, waiting up to 30 seconds. A
    /// write after the reader left fails instead of raising SIGPIPE.
    private static func openWriter(of url: URL) async -> Int32? {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            let descriptor = open(url.path, O_WRONLY | O_NONBLOCK)
            if descriptor >= 0 {
                _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) & ~O_NONBLOCK)
                _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
                return descriptor
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    /// Every regular file under `bundle`, hidden ones included, by its path in the bundle.
    private static func regularFiles(in bundle: URL) throws -> [String: Data] {
        let base = bundle.resolvingSymlinksInPath().path + "/"
        var files: [String: Data] = [:]
        let enumerator = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            files[String(url.resolvingSymlinksInPath().path.dropFirst(base.count))] = try Data(contentsOf: url)
        }
        return files
    }

    private func makeBundle(named name: String, relativePath: String? = nil) throws -> URL {
        let bundleURL = tempRoot.appendingPathComponent(relativePath ?? "\(name).lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(
            at: bundleURL.appendingPathComponent("genome", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: bundleURL.appendingPathComponent("annotations", isDirectory: true),
            withIntermediateDirectories: true
        )

        try ">chr1\nACGTACGTACGTACGT\n".write(
            to: bundleURL.appendingPathComponent("genome/sequence.fa"),
            atomically: true,
            encoding: .utf8
        )
        try "chr1\t16\t6\t7\n".write(
            to: bundleURL.appendingPathComponent("genome/sequence.fa.fai"),
            atomically: true,
            encoding: .utf8
        )

        let manifest = BundleManifest(
            name: name,
            identifier: "org.lungfish.test.\(UUID().uuidString.lowercased())",
            source: SourceInfo(organism: "Test", assembly: name),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: 16,
                chromosomes: [
                    ChromosomeInfo(name: "chr1", length: 16, offset: 6, lineBases: 16, lineWidth: 17)
                ]
            )
        )
        try manifest.save(to: bundleURL)
        return bundleURL
    }

    private func setUserImmutable(_ enabled: Bool, at url: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
        process.arguments = [enabled ? "uchg" : "nouchg", url.path]
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw POSIXError(.EPERM)
        }
    }
}
