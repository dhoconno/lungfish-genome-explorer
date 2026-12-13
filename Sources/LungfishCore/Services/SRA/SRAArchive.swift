import CryptoKit
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Each snapshot is immutable. Multiple record locators can refer to one
/// unmodified response. Opening a bundle never creates or repairs anything.
package struct SRAArchive: Codable, Sendable {
    package enum Provider: String, Codable, Sendable { case ncbi, ena }
    package enum Encoding: String, Codable, Sendable { case xml, csv, json }
    package enum Kind: String, Codable, Sendable, CaseIterable {
        case run, experiment, sample, study, bioProject, bioSample
    }
    package enum Status: String, Codable, Sendable {
        case present, absent, empty, unavailable, restricted, failed
    }

    package struct Record: Codable, Sendable {
        package let provider: Provider
        package let kind: Kind
        package let accession: String?
        package let source: URL?
        package let retrieved: Date
        package let status: Status
        package let locator: String?
        package let digest: String?
        package let size: Int?
        package var representation: Encoding? = nil
        package var encoding: Encoding { representation ?? .xml }
        package var path: String? { digest.map { "Archive/objects/\($0).\(encoding.rawValue)" } }

        package func original(in bundle: URL) throws -> Data {
            guard let digest, let path, digest.wholeMatch(of: /[0-9a-f]{64}/) != nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let url = try SRAArchive.checked(path, in: bundle)
            let data = try Data(contentsOf: url)
            guard data.count == size, SRAArchive.sha256(data) == digest else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return data
        }

        package func designs(in bundle: URL) throws -> [String] {
            guard status == .present, [.experiment, .sample, .bioSample].contains(kind) else { return [] }
            return try designs(in: original(in: bundle))
        }

        fileprivate func designs(in data: Data) throws -> [String] {
            guard status == .present, let locator, let accession else { return [] }
            let doc = try SRAArchive.document(data)
            // Rebuild the selector from the verified document. Do not run
            // XPath expressions supplied by an imported manifest.
            let selector: String
            switch kind {
            case .experiment: selector = "//EXPERIMENT"
            case .sample: selector = "//SAMPLE"
            case .bioSample: selector = "//BioSample | //SAMPLE"
            default: return []
            }
            guard let node = try doc.nodes(forXPath: selector).compactMap({ $0 as? XMLElement })
                .first(where: { $0.xPath == locator }) else { return [] }
            if node.attribute(forName: "accession")?.stringValue != accession {
                // The ENA browser also resolves the requested ID to
                // a secondary or external accession on the returned owner.
                guard provider == .ena,
                      try node.nodes(forXPath: "IDENTIFIERS/SECONDARY_ID | IDENTIFIERS/EXTERNAL_ID")
                        .contains(where: { $0.stringValue == accession }) else { return [] }
            }
            return try node.nodes(forXPath: """
                .//DESIGN_DESCRIPTION | .//LIBRARY_CONSTRUCTION_PROTOCOL |
                .//SAMPLE_ATTRIBUTE[translate(TAG,'DESIGN','design')='design']/VALUE |
                .//Attribute[translate(@attribute_name,'DESIGN','design')='design']
                """).compactMap(\.stringValue)
        }
    }

    package let version: Int
    package let id: UUID
    package let run: String
    package let retrieved: Date
    package let records: [Record]
    package var partial: Bool { records.contains { $0.status != .present } }

    package var experimentID: String? {
        records.first { $0.kind == .experiment && $0.accession != nil }?.accession
    }

    /// Keep historical evidence separate. If the current lookup lost its
    /// experiment ID, show the earlier snapshot under its own identifiers.
    package func earlierDescriptions(in history: [Self], bundle: URL) throws -> Self? {
        guard partial else { return nil }
        for older in history where older.run == run && older.retrieved < retrieved {
            try Task.checkCancellation()
            if let experimentID, older.experimentID != experimentID { continue }
            for record in older.records {
                if try record.designs(in: bundle).contains(where: { !$0.isEmpty }) { return older }
            }
        }
        return nil
    }

    package func manifestURL(in bundle: URL) throws -> URL {
        let path = "Archive/snapshots/" + id.uuidString
        let initial = try Self.checked(path + ".json", in: bundle)
        if FileManager.default.fileExists(atPath: initial.path) { return initial }
        return try Self.checked(path + "/manifest.json", in: bundle)
    }

    package static func history(in bundle: URL) throws -> [Self] {
        let folder = try checked("Archive/snapshots", in: bundle)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return try names.compactMap { name -> Self? in
            guard !name.hasPrefix(".") else { return nil }
            let path: String
            if name.hasSuffix(".json") {
                path = name
            } else if UUID(uuidString: name) != nil {
                path = name + "/manifest.json"
            } else {
                return nil
            }
            let url = try checked("Archive/snapshots/\(path)", in: bundle)
            let snapshot = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
            guard snapshot.version == 1, name == snapshot.id.uuidString + ".json" || name == snapshot.id.uuidString else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return snapshot
        }.sorted {
            $0.retrieved == $1.retrieved ? $0.id.uuidString < $1.id.uuidString : $0.retrieved > $1.retrieved
        }
    }

    package static func checked(_ path: String, in bundle: URL) throws -> URL {
        var url = bundle.resolvingSymlinksInPath()
        for component in path.split(separator: "/") {
            guard component != ".", component != ".." else { throw CocoaError(.fileReadInvalidFileName) }
            url.appendPathComponent(String(component))
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw CocoaError(.fileReadNoPermission)
            }
        }
        return url
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func document(_ data: Data) throws -> XMLDocument {
        guard !data.contains(0), data.range(of: Data("<!ENTITY".utf8)) == nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace])
    }
}

package struct SRAArchiveCapture: Sendable {
    package let manifest: SRAArchive
    let payloads: [String: Data]

    package func designs(for record: SRAArchive.Record) throws -> [String] {
        guard let key = record.digest, let data = payloads[key],
              [.experiment, .sample, .bioSample].contains(record.kind) else { return [] }
        return try record.designs(in: data)
    }

    /// Publish the manifest last. Cancellation can leave unreferenced objects,
    /// but never makes a partial write the newest visible snapshot.
    private func saveObjects(in bundle: URL) throws -> [URL] {
        try Task.checkCancellation()
        let objects = try SRAArchive.checked("Archive/objects", in: bundle)
        let snapshots = try SRAArchive.checked("Archive/snapshots", in: bundle)
        for directory in [objects, snapshots] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        var saved = [URL]()
        for key in payloads.keys.sorted() {
            try Task.checkCancellation()
            guard let bytes = payloads[key], SRAArchive.sha256(bytes) == key else {
                throw CocoaError(.fileReadCorruptFile)
            }
            guard let path = manifest.records.first(where: { $0.digest == key })?.path else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let url = try SRAArchive.checked(path, in: bundle)
            if FileManager.default.fileExists(atPath: url.path) {
                guard try Data(contentsOf: url) == bytes else { throw CocoaError(.fileReadCorruptFile) }
            } else {
                _ = try DurableReplace.replace(bytes, named: url.lastPathComponent, in: objects)
            }
            saved.append(url)
        }
        return saved
    }

    package func save(in bundle: URL, stagingManifestIn stage: URL? = nil) throws -> [URL] {
        let saved = try saveObjects(in: bundle)
        let snapshots = try stage ?? SRAArchive.checked("Archive/snapshots", in: bundle)
        let name = stage == nil ? manifest.id.uuidString + ".json" : "manifest.json"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try Task.checkCancellation()
        _ = try DurableReplace.replace(encoder.encode(manifest), named: name, in: snapshots)
        return saved + [snapshots.appendingPathComponent(name)]
    }
}
