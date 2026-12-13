import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishWorkflow
@testable import LungfishCLI

final class SRAArchiveRefreshTests: XCTestCase {
    func testProjectTableExportIsOfflineAndIncludesOnlyTheChosenSourceRows() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let imports = root.appendingPathComponent("Project.lungfish/Imports")
        let bundle = imports.appendingPathComponent("sample.lungfishfastq")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let snapshot = try await SRAArchiveLoader(client: ArchiveResponses(), interval: .zero).capture(run: "SRR1")
        _ = try snapshot.save(in: bundle)
        let marker = bundle.appendingPathComponent("reads.fastq")
        try Data("unrelated".utf8).write(to: marker)
        let before = try ArchiveSampleTable.load(imports: imports)
        let review = SRAArchiveReview(run: "SRR1", experiment: nil, snapshot: snapshot.manifest.id,
                                      author: "Test reviewer", note: "Synthetic note", correction: "Synthetic correction")
        try review.save(in: bundle)
        let after = try ArchiveSampleTable.load(imports: imports)
        XCTAssertNotEqual(before.digest, after.digest)
        XCTAssertEqual(try after.table.rowIDs(query: "Synthetic correction", order: []).count, 1)
        let folder = root.appendingPathComponent("report")
        let command = try BundleExportReport.parse([
            "--archive-samples", "--input", imports.path, "--output", folder.path, "--file-type", "tsv",
            "--query", "Synthetic correction", "--source-digest", after.digest, "--quiet"
        ])
        try await command.run()
        let saved = try ReportTable(contentsOf: folder.appendingPathComponent("subset.tsv"))
        XCTAssertEqual(saved.rows.count, 1)
        let column = try XCTUnwrap(saved.headers.firstIndex(of: "Correction"))
        XCTAssertEqual(saved.rows[0][column], "Synthetic correction")
        let provenance = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: folder))
        XCTAssertTrue(provenance.argv.contains("--archive-samples"))
        let inputs = provenance.files.filter { $0.role == .input }
        XCTAssertTrue(inputs.contains { $0.path.contains("/reviews/") })
        XCTAssertFalse(inputs.contains { $0.path.hasSuffix(".fastq") })
        XCTAssertEqual(try Data(contentsOf: marker), Data("unrelated".utf8))
    }

    func testPartialRefreshShowsEarlierDescriptionAsHistoricalWithItsOwnReview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let imports = root.appendingPathComponent("Project.lungfish/Imports")
        let bundle = imports.appendingPathComponent("example.lungfishfastq")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let original = try await SRAArchiveLoader(
            client: ArchiveResponses(withDescription: true), interval: .zero, environment: [:]
        ).capture(run: "SRR1")
        _ = try original.save(in: bundle)
        let review = SRAArchiveReview(run: "SRR1", experiment: "SRX2", snapshot: original.manifest.id,
                                      author: "Reviewer", note: "Prior note", correction: "")
        try review.save(in: bundle)
        let newer = try await SRAArchiveLoader(
            client: ArchiveResponses(), interval: .zero, environment: [:]
        ).capture(run: "SRR1")
        _ = try newer.save(in: bundle)
        let saved = try ArchiveSampleTable.load(imports: imports)
        let table = saved.table
        let design = try XCTUnwrap(table.headers.firstIndex(of: "Design"))
        let status = try XCTUnwrap(table.headers.firstIndex(of: "Review status"))
        let snapshot = try XCTUnwrap(table.headers.firstIndex(of: "Snapshot"))
        let earlier = try XCTUnwrap(table.rows.first { $0[design] == "Synthetic older description" })
        XCTAssertEqual(earlier[status], "Historical description")
        XCTAssertEqual(earlier[snapshot], original.manifest.id.uuidString)
        XCTAssertTrue(table.rows.contains { $0[snapshot] == newer.manifest.id.uuidString && $0[status] == "Unknown" })
        XCTAssertEqual(try table.rowIDs(query: "Prior note", order: []).count, 1)
        let prior = try original.manifest.manifestURL(in: bundle)
        XCTAssertTrue(saved.inputs.contains { $0.path == prior.path })
        XCTAssertEqual(Set(saved.inputs).count, saved.inputs.count)
    }

    func testArchiveSaveFailureStillKeepsStagedReadsAndRecordsPartialStatus() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("sample.lungfishfastq")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let reads = bundle.appendingPathComponent("reads.fastq")
        let original = Data("synthetic sentinel".utf8)
        try original.write(to: reads)
        // A file in place of a directory fails even when permission bits are ignored.
        try Data().write(to: bundle.appendingPathComponent("Archive"))
        let loader = SRAArchiveLoader(client: ArchiveResponses(), interval: .zero, environment: [:])
        let saved = try await SRADownloadBundleRun.storeMetadata(
            fastqURL: reads, bundle: bundle, accession: "SRR1", loader: loader,
            summary: nil, enaRecord: nil, source: "ENA"
        )
        XCTAssertTrue(saved.partial)
        XCTAssertTrue(saved.archived.isEmpty)
        XCTAssertTrue(saved.warnings.contains { $0.contains("archive records") })
        XCTAssertEqual(try FASTQMetadataStore.loadIfPresent(for: reads)?.downloadSource, "ENA")
        XCTAssertEqual(try Data(contentsOf: reads), original)
    }

    func testCorruptMetadataIsPreservedAndDoesNotPreventArchiveWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let reads = root.appendingPathComponent("reads.fastq")
        try Data().write(to: reads)
        let sidecar = FASTQMetadataStore.metadataURL(for: reads)
        let original = Data("broken sidecar".utf8)
        try original.write(to: sidecar)
        let loader = SRAArchiveLoader(client: ArchiveResponses(), interval: .zero, environment: [:])
        let saved = try await SRADownloadBundleRun.storeMetadata(
            fastqURL: reads, bundle: root, accession: "SRR1", loader: loader,
            summary: nil, enaRecord: nil, source: "ENA"
        )
        XCTAssertTrue(saved.partial)
        XCTAssertTrue(saved.warnings.contains { $0.contains("sidecar") })
        XCTAssertEqual(try Data(contentsOf: sidecar), original)
        XCTAssertEqual(try SRAArchive.history(in: root).count, 1)
    }

    func testOneCorruptBundleDoesNotHideOtherBundlesOrBlockRefresh() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let imports = root.appendingPathComponent("Example.lungfish/Imports")
        let good = imports.appendingPathComponent("good.lungfishfastq")
        let broken = imports.appendingPathComponent("broken.lungfishfastq")
        let loader = SRAArchiveLoader(client: ArchiveResponses(), interval: .zero, environment: [:])
        let original = try await loader.capture(run: "SRR1")
        _ = try original.save(in: good)
        for bundle in [good, broken] {
            let folder = bundle.appendingPathComponent("Archive/snapshots")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("bad".utf8).write(to: folder.appendingPathComponent("broken.json"))
        }
        let result = try ArchiveSampleTable.load(imports: imports)
        XCTAssertTrue(result.table.rows.contains { $0[0] == "broken.lungfishfastq" && $0.joined().contains("broken.json") })
        XCTAssertTrue(result.table.rows.contains { $0[0] == "good.lungfishfastq" && $0[1] == "SRR1" })
        let command = try SRADownloadSubcommand.parse(["SRR1", "--refresh-metadata", good.path, "--quiet"])
        _ = try await command.refreshArchive(in: good, using: loader)
        XCTAssertEqual(try SRAArchive.history(in: good).count, 2)
    }

    func testRefreshKeepsEarlierSnapshotAndDoesNotNeedReadsOrModifyUserFields() async throws {
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".lungfishfastq")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundle) }
        let loader = SRAArchiveLoader(client: ArchiveResponses(), interval: .zero)
        let first = try await loader.capture(run: "SRR1")
        _ = try first.save(in: bundle)
        let note = bundle.appendingPathComponent("notes.txt")
        try Data("reviewer note".utf8).write(to: note)
        let args = ["SRR1", "--refresh-metadata", bundle.path, "--quiet"]
        let command = try SRADownloadSubcommand.parse(args)
        let manifest = try await command.refreshArchive(in: bundle, using: loader)
        let history = try SRAArchive.history(in: bundle)
        XCTAssertEqual(history.count, 2)
        XCTAssertTrue(history.contains { $0.id == first.manifest.id })
        let objects = try FileManager.default.contentsOfDirectory(atPath: bundle.appendingPathComponent("Archive/objects").path)
        XCTAssertEqual(objects.filter { $0.hasSuffix(".xml") }.count, 1)
        XCTAssertEqual(try Data(contentsOf: note), Data("reviewer note".utf8))
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: manifest.deletingLastPathComponent()))
        XCTAssertTrue(record.argv.contains("--refresh-metadata"))
        XCTAssertEqual(record.exitStatus, 0)
        for output in record.outputs {
            XCTAssertEqual(try ProvenanceFileHasher.sha256(of: URL(fileURLWithPath: output.path)), output.checksumSHA256)
        }
        do {
            _ = try await command.refreshArchive(in: bundle, using: SRAArchiveLoader(client: ArchiveResponses(missing: true), interval: .zero))
            XCTFail("An empty refresh must not replace a useful snapshot")
        } catch {
            XCTAssertEqual(try SRAArchive.history(in: bundle).count, 2)
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await command.refreshArchive(in: bundle, using: loader)
        }
        do {
            _ = try await cancelled.value
            XCTFail("Cancellation published a new snapshot")
        } catch is CancellationError {
            XCTAssertEqual(try SRAArchive.history(in: bundle).count, 2)
        }
        XCTAssertThrowsError(try SRADownloadSubcommand.parse(args + ["--use-toolkit"]))
    }
}

struct ArchiveResponses: HTTPClient {
    var missing = false
    var withDescription = false
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        if withDescription && url.query?.contains("db=sra") == true && url.query?.contains("retmode=xml") == true {
            let data = Data("""
            <EXPERIMENT_PACKAGE><EXPERIMENT accession="SRX2"><DESIGN_DESCRIPTION>Synthetic older description</DESIGN_DESCRIPTION></EXPERIMENT>
            <RUN_SET><RUN accession="SRR1"/></RUN_SET></EXPERIMENT_PACKAGE>
            """.utf8)
            return (data, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
        let present = !missing && url.path.hasSuffix("/xml/SRR1")
        let response = try XCTUnwrap(HTTPURLResponse(
            url: url, statusCode: present ? 200 : 404, httpVersion: nil, headerFields: nil
        ))
        return (Data(#"<RUN_SET><RUN accession="SRR1"/></RUN_SET>"#.utf8), response)
    }

    func download(for request: URLRequest) async throws -> (URL, URLResponse) {
        XCTFail("Refresh must never download sequencing files")
        throw URLError(.unsupportedURL)
    }
}
