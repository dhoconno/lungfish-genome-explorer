import Foundation
import XCTest
@testable import LungfishCore

final class SRAArchiveSampleAttributesTests: XCTestCase {
    private let bundle = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: bundle.path) { try FileManager.default.removeItem(at: bundle) }
    }

    private func saved(
        _ xml: String, accession: String, locator: String, provider: SRAArchive.Provider = .ncbi
    ) throws -> SRAArchive.Record {
        let bytes = Data(xml.utf8)
        let document = try XMLDocument(data: bytes, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace])
        let path = try document.nodes(forXPath: locator).first?.xPath
        let record = SRAArchive.Record(
            provider: provider, kind: .bioSample, accession: accession, source: nil, retrieved: Date(),
            status: .present, locator: try XCTUnwrap(path), digest: SRAArchive.sha256(bytes), size: bytes.count
        )
        let file = bundle.appendingPathComponent(try XCTUnwrap(record.path))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: file)
        return record
    }

    func testOnlySelectedBioSampleSuppliesAttributesAndLocationIsNotDesign() throws {
        let xml = """
        <BioSampleSet>
          <BioSample accession="SAMN1"><Attributes><Attribute attribute_name="country">Other</Attribute></Attributes></BioSample>
          <BioSample accession="SAMN2"><Attributes>
            <Attribute attribute_name="country" harmonized_name="geo_loc_name">USA: Illinois</Attribute>
            <Attribute attribute_name="collection_date">2024</Attribute>
            <Attribute attribute_name="station">  </Attribute>
          </Attributes></BioSample>
        </BioSampleSet>
        """
        let record = try saved(xml, accession: "SAMN2", locator: "/BioSampleSet/BioSample[2]")
        var reader = SRAArchive.InspectorReader(bundle: bundle)
        let result = try reader.read(record)
        XCTAssertEqual(result.attributes.map(\.value), ["USA: Illinois", "2024"])
        XCTAssertEqual(result.attributes.first?.key, "geo_loc_name")
        XCTAssertEqual(result.attributes.first?.name, "country")
        XCTAssertTrue(result.fields.isEmpty)
        XCTAssertTrue(try record.designs(in: bundle).isEmpty)
        let mismatch = try saved(xml, accession: "SAMN1", locator: "/BioSampleSet/BioSample[2]")
        XCTAssertThrowsError(try reader.read(mismatch))
    }

    func testENAExternalIDPreservesCustomUnitsAndSeparatesDesign() throws {
        let xml = """
        <SAMPLE accession="ERS1"><IDENTIFIERS><EXTERNAL_ID namespace="BioSample">SAMN2</EXTERNAL_ID></IDENTIFIERS>
        <SAMPLE_ATTRIBUTES>
        <SAMPLE_ATTRIBUTE><TAG>depth</TAG><VALUE>2</VALUE><UNITS>m</UNITS></SAMPLE_ATTRIBUTE>
        <SAMPLE_ATTRIBUTE><TAG>Design</TAG><VALUE>Weekly</VALUE></SAMPLE_ATTRIBUTE>
        </SAMPLE_ATTRIBUTES></SAMPLE>
        """
        let record = try saved(xml, accession: "SAMN2", locator: "/SAMPLE", provider: .ena)
        var reader = SRAArchive.InspectorReader(bundle: bundle)
        let result = try reader.read(record)
        XCTAssertEqual(result.fields.map(\.text), ["Weekly"])
        XCTAssertEqual(result.attributes.map(\.name), ["depth"])
        XCTAssertEqual(result.attributes.first?.unit, "m")
        XCTAssertEqual(result.raw, xml)
    }

    func testRejectsDamagedContentAndExternalEntities() throws {
        let record = try saved("<BioSample accession=\"SAMN1\"/>", accession: "SAMN1", locator: "/BioSample")
        try Data("corrupt".utf8).write(to: bundle.appendingPathComponent(try XCTUnwrap(record.path)))
        var reader = SRAArchive.InspectorReader(bundle: bundle)
        XCTAssertThrowsError(try reader.read(record))
        let entity = try saved(
            "<!DOCTYPE BioSample [<!ENTITY a 'hidden'>]><BioSample accession=\"SAMN1\"/>",
            accession: "SAMN1", locator: "/BioSample"
        )
        XCTAssertThrowsError(try reader.read(entity))
    }
}
