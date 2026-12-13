import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishCore

final class SRAArchiveTests: XCTestCase {
    func testHistorySkipsNewerVersionAndMisnamedSnapshotAndReportsThem() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = MockHTTPClient()
        await client.setDefault(response: .error(statusCode: 404))
        let capture = try await SRAArchiveLoader(client: client, interval: .zero, environment: [:]).capture(run: "SRR123")
        _ = try capture.save(in: root)
        let folder = root.appendingPathComponent("Archive/snapshots")
        try Data(#"{"version":2}"#.utf8).write(to: folder.appendingPathComponent("future.json"))
        try Data("bad".utf8).write(to: folder.appendingPathComponent("broken.json"))
        try JSONEncoder().encode(capture.manifest).write(to: folder.appendingPathComponent("copy.json"))
        let result = try SRAArchive.catalog(in: root)
        XCTAssertEqual(result.entries.map(\.id), [capture.manifest.id])
        XCTAssertEqual(result.unavailable.count, 3)
        XCTAssertTrue(result.unavailable.contains { $0.contains("future.json") && $0.contains("newer format") })
        XCTAssertEqual(try SRAArchive.history(in: root).count, 1)
    }

    func testDuplicatedReviewFileIsReportedAndOthersStillLoad() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let review = SRAArchiveReview(run: "SRR1", experiment: nil, snapshot: UUID(), author: "R", note: "A", correction: "")
        try review.save(in: root)
        let folder = root.appendingPathComponent("Archive/reviews")
        try JSONEncoder().encode(review).write(to: folder.appendingPathComponent("copy.json"))
        let result = try SRAArchiveReview.catalog(in: root, run: "SRR1", experiment: nil)
        XCTAssertEqual(result.entries.map(\.id), [review.id])
        XCTAssertEqual(result.unavailable.count, 1)
        XCTAssertTrue(result.unavailable[0].contains("copy.json"))
    }

    func testDistinguishesSubmittedFieldsAndComparesLikeWithLike() async throws {
        let client = MockHTTPClient()
        await client.setDefault(response: .error(statusCode: 404))
        await client.register(pattern: "db=sra", response: .text("""
        <EXPERIMENT_PACKAGE><EXPERIMENT accession="SRX1"><DESIGN_DESCRIPTION>One  design</DESIGN_DESCRIPTION>
        <LIBRARY_CONSTRUCTION_PROTOCOL>Separate text</LIBRARY_CONSTRUCTION_PROTOCOL></EXPERIMENT>
        <SAMPLE accession="SRS1"><SAMPLE_ATTRIBUTE><TAG>Design</TAG><VALUE>Sample note</VALUE></SAMPLE_ATTRIBUTE></SAMPLE>
        <RUN_SET><RUN accession="SRR1"/></RUN_SET></EXPERIMENT_PACKAGE>
        """))
        let capture = try await SRAArchiveLoader(client: client, interval: .zero, environment: [:]).capture(run: "SRR1")
        let fields = try capture.manifest.records.flatMap { try capture.fields(for: $0) }
        XCTAssertEqual(Set(fields.map(\.label)), ["Design", "Library protocol", "Sample attribute (Design)"])
        XCTAssertTrue(fields.contains { $0.text == "One  design" })
        XCTAssertTrue(SRAArchive.Field.conflicts(fields + [.init(label: "Design", text: " One\ndesign ")]).isEmpty)
        XCTAssertEqual(SRAArchive.Field.conflicts(fields + [.init(label: "Design", text: "Another")]), ["Design"])
    }

    func testDesignBelongsToMatchingExperimentAndOriginalBytesSurviveMove() async throws {
        let client = MockHTTPClient()
        let design = String(repeating: "clearly synthetic sentinel Ω ", count: 500)
        let xml = """
        <EXPERIMENT_PACKAGE_SET>
        <EXPERIMENT_PACKAGE><EXPERIMENT accession="SRX1"><DESIGN_DESCRIPTION>other</DESIGN_DESCRIPTION></EXPERIMENT>
        <RUN_SET><RUN accession="SRR1"/></RUN_SET></EXPERIMENT_PACKAGE>
        <EXPERIMENT_PACKAGE>
        <EXPERIMENT accession="SRX36501425"><DESIGN><DESIGN_DESCRIPTION>\(design)</DESIGN_DESCRIPTION></DESIGN>
        <UNKNOWN units="m">one</UNKNOWN><UNKNOWN units="m">two</UNKNOWN></EXPERIMENT>
        <SAMPLE accession="SRS31852115"><IDENTIFIERS><EXTERNAL_ID namespace="BioSample">SAMN65953121</EXTERNAL_ID></IDENTIFIERS></SAMPLE>
        <STUDY accession="SRP433461"><IDENTIFIERS><EXTERNAL_ID namespace="BioProject">PRJNA957477</EXTERNAL_ID></IDENTIFIERS></STUDY>
        <RUN_SET><RUN accession="SRR42166022"/></RUN_SET>
        </EXPERIMENT_PACKAGE></EXPERIMENT_PACKAGE_SET>
        """
        await client.register(pattern: "db=sra", response: .text(xml))
        await client.register(pattern: "xml/SRX36501425", response: .text("""
        <EXPERIMENT_SET><EXPERIMENT accession="SRX36501425"><DESIGN_DESCRIPTION>conflict</DESIGN_DESCRIPTION></EXPERIMENT></EXPERIMENT_SET>
        """))
        await client.register(pattern: "xml/SRS31852115", response: .error(statusCode: 403))
        await client.setDefault(response: .error(statusCode: 404))
        let loader = SRAArchiveLoader(client: client, interval: .zero)
        let snapshot = try await loader.capture(run: "SRR42166022")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let before = root.appendingPathComponent("before.lungfishfastq")
        let after = root.appendingPathComponent("after.lungfishfastq")
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        _ = try snapshot.save(in: before)
        try FileManager.default.moveItem(at: before, to: after)
        let saved = try XCTUnwrap(SRAArchive.history(in: after).first)
        XCTAssertTrue(saved.partial)
        let experiment = try XCTUnwrap(saved.records.first { $0.kind == .experiment && $0.provider == .ncbi })
        XCTAssertEqual(experiment.accession, "SRX36501425")
        XCTAssertEqual(try experiment.original(in: after), Data(xml.utf8))
        XCTAssertEqual(try experiment.designs(in: after), [design])
        let ena = try XCTUnwrap(saved.records.first { $0.provider == .ena && $0.kind == .experiment })
        XCTAssertEqual(try ena.designs(in: after), ["conflict"])
        XCTAssertTrue(saved.records.contains { $0.accession == "SRS31852115" && $0.status == .restricted })
        XCTAssertTrue(saved.records.contains { $0.accession == "SAMN65953121" })
        XCTAssertTrue(saved.records.contains { $0.accession == "PRJNA957477" })
        XCTAssertEqual(Set(saved.records.compactMap(\.path)).count, 2)
        let firstPath = try XCTUnwrap(experiment.path)
        try Data("changed".utf8).write(to: after.appendingPathComponent(firstPath))
        XCTAssertThrowsError(try experiment.original(in: after))
    }

    func testSecondaryAccessionRetainsTheCorrectOwnerAcrossReopen() async throws {
        let client = MockHTTPClient()
        await client.setDefault(response: .error(statusCode: 404))
        await client.register(pattern: "xml/SRR1", response: .text("""
        <RUN accession="SRR1"><EXPERIMENT_REF accession="SRX2"/></RUN>
        """))
        await client.register(pattern: "xml/SRX2", response: .text("""
        <EXPERIMENT_SET>
        <EXPERIMENT accession="ERX1"><DESIGN_DESCRIPTION>Unrelated</DESIGN_DESCRIPTION></EXPERIMENT>
        <EXPERIMENT accession="ERX2"><IDENTIFIERS><SECONDARY_ID>SRX2</SECONDARY_ID></IDENTIFIERS>
        <DESIGN_DESCRIPTION>Synthetic alias</DESIGN_DESCRIPTION></EXPERIMENT>
        </EXPERIMENT_SET>
        """))
        let capture = try await SRAArchiveLoader(client: client, interval: .zero, environment: [:]).capture(run: "SRR1")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try capture.save(in: folder)
        let saved = try XCTUnwrap(SRAArchive.history(in: folder).first)
        let owner = try XCTUnwrap(saved.records.first { $0.provider == .ena && $0.kind == .experiment })
        XCTAssertEqual(try owner.designs(in: folder), ["Synthetic alias"])
    }

    func testConcurrentDetailsShareARequestAndCancelIndependently() async throws {
        let client = MockHTTPClient()
        await client.setDefault(response: .error(statusCode: 404))
        let gate = ArchiveResponseGate(client: client)
        let loader = SRAArchiveLoader(client: gate, interval: .zero, environment: [:])
        let first = Task { try await loader.capture(run: "SRR123") }
        let second = Task { try await loader.capture(run: "SRR123") }
        let shared = await LungfishTestSupport.waitUntil(budget: .standard) { await loader.waiterCount == 2 }
        XCTAssertTrue(shared)
        first.cancel()
        let independent = await LungfishTestSupport.waitUntil(budget: .standard) { await loader.waiterCount == 1 }
        await gate.release()
        XCTAssertTrue(independent)
        do { _ = try await first.value; XCTFail("A cancelled lookup completed") } catch is CancellationError {}
        let other = try await second.value
        XCTAssertEqual(other.manifest.run, "SRR123")
        let requests = await client.requests
        XCTAssertEqual(requests.filter { $0.url?.query?.contains("retmode=xml") == true }.count, 1)
        let outstanding = await loader.waiterCount
        XCTAssertEqual(outstanding, 0)
    }

    func testOriginalSummariesAreKeptByteForByteWithoutCredentialOrSecondLookup() async throws {
        let client = MockHTTPClient()
        await client.setDefault(response: .error(statusCode: 404))
        let loader = SRAArchiveLoader(client: client, interval: .zero, environment: [:])
        let csv = Data("Run,Unknown\r\nSRR123,001\r\n".utf8)
        let json = Data(#"[{"run_accession":"SRR123","unexpected":[1,2,3]}]"#.utf8)
        await loader.observe(csv, run: "SRR123", provider: .ncbi)
        await loader.observe(json, run: "SRR123", provider: .ena)
        let capture = try await loader.capture(run: "SRR123")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try capture.save(in: root)
        let snapshot = try XCTUnwrap(SRAArchive.history(in: root).first)
        let records = snapshot.records.filter { $0.encoding != .xml }
        XCTAssertEqual(records.count, 2)
        for record in records {
            XCTAssertEqual(try record.original(in: root), record.provider == .ncbi ? csv : json)
            XCTAssertNotNil(record.locator)
            XCTAssertFalse(try XCTUnwrap(record.source).absoluteString.contains("api_key"))
        }
        let requests = await client.requests
        XCTAssertFalse(requests.contains { $0.url?.absoluteString.contains("runinfo") == true || $0.url?.lastPathComponent == "filereport" })
    }

    func testTwoRunsSharingSampleAndProjectKeepIndependentDesigns() async throws {
        let client = MockHTTPClient()
        for index in 1...2 {
            await client.register(pattern: "db=sra&id=SRR\(index)&", response: .text("""
            <EXPERIMENT_PACKAGE><EXPERIMENT accession="SRX\(index)"><DESIGN_DESCRIPTION>synthetic \(index)</DESIGN_DESCRIPTION></EXPERIMENT>
            <SAMPLE accession="SRS10"/><STUDY accession="SRP11"><IDENTIFIERS>
            <EXTERNAL_ID namespace="BioProject">PRJNA12</EXTERNAL_ID></IDENTIFIERS></STUDY>
            <RUN_SET><RUN accession="SRR\(index)"/></RUN_SET></EXPERIMENT_PACKAGE>
            """))
        }
        await client.setDefault(response: .error(statusCode: 404))
        let loader = SRAArchiveLoader(client: client, interval: .zero)
        for index in 1...2 {
            let capture = try await loader.capture(run: "SRR\(index)")
            XCTAssertTrue(capture.manifest.records.contains { $0.accession == "PRJNA12" })
            let experiment = try XCTUnwrap(capture.manifest.records.first { $0.kind == .experiment })
            XCTAssertEqual(try capture.designs(for: experiment), ["synthetic \(index)"])
        }
    }

    func testReviewSavedWithoutExperimentStaysVisibleAfterRefresh() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for experiment in [nil, "SRX1", "SRX2"] as [String?] {
            try SRAArchiveReview(run: "SRR1", experiment: experiment, snapshot: UUID(),
                                 author: "Reviewer", note: experiment ?? "Unknown", correction: "").save(in: root)
        }
        let known = try SRAArchiveReview.load(in: root, run: "SRR1", experiment: "SRX1")
        XCTAssertEqual(Set(known.map(\.note)), ["Unknown", "SRX1"])
        XCTAssertEqual(try SRAArchiveReview.load(in: root, run: "SRR1", experiment: nil).count, 3)
        XCTAssertTrue(try SRAArchiveReview.load(in: root, run: "SRR3", experiment: nil).isEmpty)
    }

    func testReviewsAreScopedToRunAndExperimentAndNeverChangeCapturedData() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = UUID()
        for note in ["First review", "Second review"] {
            let entry = SRAArchiveReview(run: "SRR1", experiment: "SRX1", snapshot: snapshot,
                                         author: "Reviewer", note: note, correction: "Synthetic correction")
            try entry.save(in: root)
            var replacement = SRAArchiveReview(run: "SRR1", experiment: "SRX1", snapshot: snapshot,
                                               author: "Reviewer", note: "Changed", correction: "")
            replacement.id = entry.id
            XCTAssertThrowsError(try replacement.save(in: root))
        }
        let reviews = try SRAArchiveReview.load(in: root, run: "SRR1", experiment: "SRX1")
        XCTAssertEqual(Set(reviews.map(\.note)), ["First review", "Second review"])
        XCTAssertTrue(try SRAArchiveReview.load(in: root, run: "SRR2", experiment: "SRX2").isEmpty)
        XCTAssertTrue(try SRAArchiveReview.load(in: root, run: "SRR1", experiment: "SRX2").isEmpty)
        XCTAssertTrue(try SRAArchive.history(in: root).isEmpty)
    }

    func testOpeningLegacyBundleIsReadOnlyAndMissingProvidersAreExplicit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertTrue(try SRAArchive.history(in: root).isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        let client = MockHTTPClient()
        await client.register(pattern: "db=sra", response: .text(""))
        await client.setDefault(response: .error(statusCode: 404))
        let capture = try await SRAArchiveLoader(client: client, interval: .zero).capture(run: "SRR2")
        XCTAssertTrue(capture.manifest.partial)
        XCTAssertTrue(capture.manifest.records.contains { $0.kind == .run && $0.status == .empty })
        XCTAssertTrue(capture.manifest.records.contains { $0.kind == .run && $0.status == .absent })
        XCTAssertTrue(capture.manifest.records.contains { $0.kind == .experiment && $0.status == .unavailable })
    }
}

/// Hold every mock response until both consumers have joined and one has cancelled.
private actor ArchiveResponseGate: HTTPClient {
    private let client: MockHTTPClient
    private var pending: [CheckedContinuation<Void, Never>] = []
    private var released = false

    init(client: MockHTTPClient) { self.client = client }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if !released { await withCheckedContinuation { pending.append($0) } }
        return try await client.data(for: request)
    }

    func release() {
        released = true
        for waiter in pending { waiter.resume() }
        pending.removeAll()
    }
}
