import XCTest
@testable import LungfishApp
@testable import LungfishCore

final class SRAArchivePresentationTests: XCTestCase {
    typealias Display = SRAArchivePresentation

    private func row(
        _ id: Int, _ values: [(String, String)], sample: String = "SAMN2",
        fields: [(String, String)] = []
    ) -> Display.Row {
        let record = SRAArchive.Record(
            provider: id == 0 ? .ncbi : .ena, kind: .bioSample, accession: sample, source: nil,
            retrieved: Date(), status: .present, locator: nil, digest: nil, size: nil
        )
        let content = SRAArchive.InspectorContent(
            raw: "<xml>secret match</xml>", fields: fields.map { .init(label: $0.0, text: $0.1) },
            attributes: values.map { .init(name: $0.0, key: $0.0, value: $0.1, unit: nil) },
            sampleIDs: [sample]
        )
        return .init(id: id, record: record, content: content)
    }

    func testLinkedValuesRetainSourcesAndConflictsStayVisible() throws {
        let view = Display(rows: [
            row(0, [("geo_loc_name", "New York"), ("collection_date", "2024")]),
            row(1, [("geographic location", "New   York"), ("collection date", "2025")]),
            row(2, [("country", "Canada")], sample: "SAMN3")
        ])
        let location = try XCTUnwrap(view.attributes.first { $0.label == "Location" })
        XCTAssertTrue(location.needsAttribution)
        XCTAssertEqual(view.recordGroups(matching: "").map { $0.map(\.id) }, [[0, 1], [2]])
        XCTAssertEqual(view.recordGroups(matching: "SAMN3").flatMap { $0.map(\.id) }, [2])
        XCTAssertEqual(location.values.map(\.text), ["New York"])
        XCTAssertEqual(location.values[0].sources.map(\.id), [0, 1])
        XCTAssertEqual(view.attributes.filter { $0.label == "Location" }.count, 2)
        XCTAssertEqual(view.attributes.first { $0.label == "Collected" }?.values.map(\.text), ["2024", "2025"])
        XCTAssertTrue(view.attributes.contains(where: \.conflict))
    }

    func testEmptyAndRepeatedFieldsDoNotDisplaceUsefulDetails() {
        let view = Display(rows: [row(0, [
            ("station", "4"), ("collection_date", "Withheld"), ("sample_name", "Site A"),
            ("lat_lon", "41 N 87 W"), ("host", "H"), ("tissue", "T"), ("country", "USA"),
            ("sample id", "SAMN2"), ("empty", "  ")
        ], fields: [("Design", "Weekly"), ("Library protocol", "Weekly")])])
        XCTAssertEqual(view.primary.map(\.label), ["Sample Name", "Location", "Coordinates", "Collected", "Host", "Tissue"])
        XCTAssertEqual(view.additional.map { $0.values[0].text }, ["4"])
        XCTAssertEqual(view.descriptions.map(\.label), ["Experiment Design", "Library Protocol"])
        XCTAssertTrue(view.rows[0].matches("SECRET match"))
        XCTAssertFalse(view.rows[0].matches("absent"))
    }

    func testConflictAfterSixRowsRemainsVisible() {
        let fields = (1...7).map { ("custom_\($0)", "one") }
        let view = Display(rows: [row(0, fields), row(1, [("custom_7", "two")])])
        XCTAssertEqual(view.primary.last?.label, "custom 7")
        XCTAssertEqual(view.primary.last?.values.count, 2)
        XCTAssertTrue(view.additional.isEmpty)
    }

    func testPartialLookupWithGeographyRetainsEarlierDesignAndIsolatesDamage() throws {
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: bundle) }
        let now = Date()
        func snapshot(_ tag: String, _ value: String, date: Date) throws -> SRAArchive {
            let bytes = Data("""
            <SAMPLE accession="SRS1"><SAMPLE_ATTRIBUTES><SAMPLE_ATTRIBUTE>
            <TAG>\(tag)</TAG><VALUE>\(value)</VALUE></SAMPLE_ATTRIBUTE></SAMPLE_ATTRIBUTES></SAMPLE>
            """.utf8)
            let doc = try SRAArchive.document(bytes)
            let digest = SRAArchive.sha256(bytes)
            let sample = SRAArchive.Record(
                provider: .ncbi, kind: .sample, accession: "SRS1", source: nil, retrieved: date,
                status: .present, locator: doc.rootElement()?.xPath, digest: digest, size: bytes.count
            )
            let missing = SRAArchive.Record(
                provider: .ena, kind: .sample, accession: "SRS1", source: nil, retrieved: date,
                status: .failed, locator: nil, digest: nil, size: nil
            )
            let lookup = SRAArchive(version: 1, id: UUID(), run: "SRR1", retrieved: date, records: [sample, missing])
            _ = try SRAArchiveCapture(manifest: lookup, payloads: [digest: bytes]).save(in: bundle)
            return lookup
        }
        let older = try snapshot("Design", "Weekly", date: now.addingTimeInterval(-10))
        let latest = try snapshot("geo_loc_name", "Kenya", date: now)
        let selection = try ArchiveLookup.load(latest, history: [latest, older], in: bundle)
        let view = selection.display
        XCTAssertEqual(view.primary.first?.values.first?.text, "Kenya")
        XCTAssertTrue(view.descriptions.isEmpty)
        XCTAssertTrue(view.unreadable.isEmpty)
        XCTAssertEqual(selection.earlier?.id, older.id)
        let bad = SRAArchive.Record(
            provider: .ena, kind: .experiment, accession: "ERX1", source: nil, retrieved: now,
            status: .present, locator: "EXPERIMENT", digest: String(repeating: "a", count: 64), size: 32
        )
        let damaged = SRAArchive(version: 1, id: UUID(), run: "SRR1", retrieved: now, records: latest.records + [bad])
        let recovery = try ArchiveLookup.load(damaged, history: [damaged, older], in: bundle)
        XCTAssertNil(recovery.earlier)
        let partial = recovery.display
        XCTAssertEqual(partial.unreadable.map(\.record.accession), ["ERX1"])
        XCTAssertEqual(partial.primary.first?.values.first?.text, "Kenya")
    }

    func testRecordDestinationsAreRestricted() {
        XCTAssertEqual(Display.recordURL("BioSample", "SAMN123")?.absoluteString, "https://www.ncbi.nlm.nih.gov/biosample/SAMN123")
        XCTAssertNil(Display.recordURL("BioSample", "SAMN123/../other"))
        XCTAssertNil(Display.recordURL("BioProject", "SAMN123"))
        XCTAssertNil(Display.liveURL(URL(string: "https://www.ebi.ac.uk.example.com/")))
        XCTAssertNil(Display.liveURL(URL(string: "http://www.ebi.ac.uk/")))
        XCTAssertNotNil(Display.liveURL(URL(string: "https://www.ebi.ac.uk/ena/browser/api/xml/SRR123")))
    }
}
