import Foundation
import XCTest
import LungfishCore
import LungfishWorkflow

final class ArchiveSampleTableTests: XCTestCase {
    func testBundlesUnderPrivateSpelledRootAreListed() async throws {
        let temp = FileManager.default.temporaryDirectory
        let base = temp.path.hasPrefix("/private/") ? temp : URL(fileURLWithPath: "/private" + temp.path)
        let root = base.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let imports = root.appendingPathComponent("Example.lungfish/Imports")
        let real = imports.appendingPathComponent("real.lungfishfastq")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: imports.appendingPathComponent("alias.lungfishfastq"), withDestinationURL: real)
        let client = ArchiveResponses()
        let capture = try await SRAArchiveLoader(client: client, interval: .zero, environment: [:]).capture(run: "SRR1")
        _ = try capture.save(in: real)
        let result = try ArchiveSampleTable.load(imports: imports)
        XCTAssertEqual(result.table.rows.map { $0[0] }, ["real.lungfishfastq"])
    }
}
