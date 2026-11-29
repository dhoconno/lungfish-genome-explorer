import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow
import XCTest
@testable import LungfishApp

/// GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN. A feature shows only on a sequence of the name it was written with, and
/// the bundle builder names a sequence by the text before the first space of its FASTA header. This class runs the
/// real reference import and the real annotation import, so it needs the native bundle tools and skips without them.
/// The stand-in beside it, which needs no tools, is `GeneiousImportCollectionServiceTests`.
final class GeneiousImportNameSpaceConformanceTests: XCTestCase {
    private var tempRoots: [URL] = []

    override func tearDownWithError() throws {
        for url in tempRoots {
            try? FileManager.default.removeItem(at: url)
        }
        tempRoots.removeAll()
        try super.tearDownWithError()
    }

    func testImportedFeatureLandsOnTheSequenceNameOfTheBundle() async throws {
        if let missingInfo = await NativeBundleBuilder().checkRequiredTools() {
            throw XCTSkip("Native reference bundle tools are unavailable: \(missingInfo.description)")
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("geneious-name-space-\(UUID().uuidString)", isDirectory: true)
        tempRoots.append(root)
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let archiveURL = try makeSpacedNameGeneiousArchive(sequenceNames: ["HBB region"], in: root)
        let service = GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind
        )

        let result = try await service.importGeneiousExport(
            sourceURL: archiveURL,
            projectURL: projectURL,
            options: .default
        )

        let bundleURL = try XCTUnwrap(result.nativeBundleURLs.first)
        let manifest = try BundleManifest.load(from: bundleURL)
        let sequenceNames = try XCTUnwrap(manifest.genome).chromosomes.map(\.name)
        XCTAssertEqual(sequenceNames.count, 1)
        let track = try XCTUnwrap(manifest.annotations.first)
        let database = try AnnotationDatabase(
            url: bundleURL.appendingPathComponent(try XCTUnwrap(track.databasePath))
        )
        XCTAssertEqual(
            Set(database.allChromosomes()),
            Set(sequenceNames),
            "The features are stored under a sequence name the bundle does not have."
        )
        for name in sequenceNames {
            XCTAssertEqual(
                database.queryByRegion(chromosome: name, start: 0, end: 100).count,
                1,
                "The feature does not show on the bundle's sequence \(name)."
            )
        }
    }

    /// GENEIOUS-REPEATED-NAME-COLLIDES. Geneious allows two documents of one name. The bundle must keep both
    /// sequences, and each feature must show on the sequence it was written for.
    func testTwoSequencesOfOneNameStayTwoSequencesAndEachFeatureStaysOnItsOwn() async throws {
        if let missingInfo = await NativeBundleBuilder().checkRequiredTools() {
            throw XCTSkip("Native reference bundle tools are unavailable: \(missingInfo.description)")
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("geneious-repeated-name-\(UUID().uuidString)", isDirectory: true)
        tempRoots.append(root)
        let projectURL = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let archiveURL = try makeSpacedNameGeneiousArchive(
            sequenceNames: ["HBB region", "HBB region"],
            bases: ["ACGTACGT", "TTGGCCAA"],
            in: root
        )
        let service = GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind
        )

        let result = try await service.importGeneiousExport(
            sourceURL: archiveURL,
            projectURL: projectURL,
            options: .default
        )

        let bundleURL = try XCTUnwrap(result.nativeBundleURLs.first)
        let manifest = try BundleManifest.load(from: bundleURL)
        let sequenceNames = try XCTUnwrap(manifest.genome).chromosomes.map(\.name)
        XCTAssertEqual(sequenceNames, ["HBB_region", "HBB_region_2"], "The repeated name must not drop a sequence.")
        let track = try XCTUnwrap(manifest.annotations.first)
        let database = try AnnotationDatabase(
            url: bundleURL.appendingPathComponent(try XCTUnwrap(track.databasePath))
        )
        XCTAssertEqual(
            database.queryByRegion(chromosome: "HBB_region", start: 0, end: 100).map(\.name),
            ["Test gene 1"]
        )
        XCTAssertEqual(
            database.queryByRegion(chromosome: "HBB_region_2", start: 0, end: 100).map(\.name),
            ["Test gene 2"]
        )
    }
}

/// A `.geneious` archive of one sequence set. Each name gets an 8-base sequence (`bases[index]` when given) and one gene
/// feature named `Test gene N` for its place N in the set, built the way `GeneiousImportCollectionServiceTests`
/// builds its packed fixture.
func makeSpacedNameGeneiousArchive(sequenceNames names: [String], bases: [String] = [], in root: URL) throws -> URL {
    let source = root.appendingPathComponent("spaced-name-source", isDirectory: true)
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    var entries = ["Example.geneious"]
    var sequences = ""
    for (index, name) in names.enumerated() {
        let dataName = "fileData.\(index)"
        try writeTwoBitPackedSequence(index < bases.count ? bases[index] : "ACGTACGT", to: source.appendingPathComponent(dataName))
        entries.append(dataName)
        sequences += """
                    <nucleotideSequence type="DefaultNucleotideSequence">
                      <fields>
                        <cache_name>\(name)</cache_name>
                        <sequence_length type="int">8</sequence_length>
                      </fields>
                      <name>\(name)</name>
                      <sequenceAnnotations>
                        <annotation>
                          <description>Test gene \(index + 1)</description>
                          <type>gene</type>
                          <intervals>
                            <interval>
                              <minimumIndex>1</minimumIndex>
                              <maximumIndex>4</maximumIndex>
                              <direction>leftToRight</direction>
                            </interval>
                          </intervals>
                        </annotation>
                      </sequenceAnnotations>
                      <charSequence xmlFileData="\(dataName)" fileSize="12" length="8" />
                    </nucleotideSequence>

        """
    }
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <geneious version="2026.0.2" minimumVersion="2025.2">
      <geneiousDocument class="com.biomatters.geneious.publicapi.documents.sequence.DefaultSequenceListDocument">
        <hiddenFields>
          <override_cache_name>Spaced Names</override_cache_name>
        </hiddenFields>
        <originalElement>
          <XMLSerialisableRootElement>
    \(sequences)      </XMLSerialisableRootElement>
        </originalElement>
      </geneiousDocument>
    </geneious>
    """
    try xml.write(to: source.appendingPathComponent("Example.geneious"), atomically: true, encoding: .utf8)

    let archiveURL = root.appendingPathComponent("Spaced Names.geneious")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    process.currentDirectoryURL = source
    process.arguments = ["-q", archiveURL.path] + entries
    try process.run()
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 0)
    return archiveURL
}

/// Writes the Java stream that holds two bits a base, in the form `GeneiousPackedSequenceExtractor` reads.
private func writeTwoBitPackedSequence(_ sequence: String, to url: URL) throws {
    let values = sequence.map { base -> UInt8 in
        switch base {
        case "C": return 1
        case "G": return 2
        case "T": return 3
        default: return 0
        }
    }
    var packed = Data()
    var index = 0
    while index < values.count {
        var byte: UInt8 = 0
        for offset in 0..<4 {
            let value = index + offset < values.count ? values[index + offset] : 0
            byte |= value << UInt8(6 - (offset * 2))
        }
        packed.append(byte)
        index += 4
    }
    var payload = Data([0x20])
    var packedLength = UInt32(packed.count).bigEndian
    payload.append(Data(bytes: &packedLength, count: MemoryLayout<UInt32>.size))
    payload.append(packed)
    var stream = Data([0xAC, 0xED, 0x00, 0x05, 0x77, UInt8(payload.count)])
    stream.append(payload)
    try stream.write(to: url)
}
