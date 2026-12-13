import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

extension SRAArchive {
    /// These are display attributes, never submitted design fields used in reviews or exports.
    package struct SampleAttribute: Sendable {
        package let name: String
        package let key: String
        package let value: String
        package let unit: String?
    }

    package struct InspectorContent: Sendable {
        package let raw: String
        package var fields: [Field] = []
        package var attributes: [SampleAttribute] = []
        package var sampleIDs: Set<String> = []
    }

    /// Local to one lookup. Several owners may refer to the same saved response.
    package struct InspectorReader {
        private let bundle: URL
        private var originals: [String: (size: Int, raw: String)] = [:]
        private var documents: [String: XMLDocument] = [:]

        package init(bundle: URL) { self.bundle = bundle }

        package mutating func read(_ record: Record) throws -> InspectorContent {
            guard let path = record.path else {
                guard record.status != .present else { throw CocoaError(.fileReadCorruptFile) }
                return InspectorContent(raw: "")
            }
            let parse = record.status == .present && [.sample, .bioSample, .experiment].contains(record.kind)
            if originals[path] == nil || (parse && documents[path] == nil) {
                let data = try record.original(in: bundle)
                originals[path] = (data.count, String(decoding: data, as: UTF8.self))
                if parse {
                    guard record.encoding == .xml else { throw CocoaError(.fileReadCorruptFile) }
                    documents[path] = try SRAArchive.document(data)
                }
            }
            guard let original = originals[path], original.size == record.size else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var result = InspectorContent(raw: original.raw)
            guard parse else { return result }
            guard let doc = documents[path], let owner = try record.verifiedOwner(in: doc) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            result.fields = try record.descriptionFields(in: owner)
            guard record.kind != .experiment else { return result }
            let identifiers = try owner.nodes(forXPath: """
                IDENTIFIERS/SECONDARY_ID | IDENTIFIERS/EXTERNAL_ID[@namespace='BioSample'] |
                Ids/Id[@db='SRA'] | Ids/Id[@db='BioSample']
                """)
            result.sampleIDs = Set(identifiers.compactMap(\.stringValue).filter {
                $0.wholeMatch(of: /(?:[SED]RS|SAM[NED][A-Z]*)[0-9]+/) != nil
            })
            if let id = record.accession, !id.isEmpty { result.sampleIDs.insert(id) }
            if let id = owner.attribute(forName: "accession")?.stringValue, !id.isEmpty {
                result.sampleIDs.insert(id)
            }
            result.attributes = try Self.attributes(in: owner)
            return result
        }

        private static func attributes(in owner: XMLElement) throws -> [SampleAttribute] {
            let nodes = try owner.nodes(forXPath: """
                Attributes/Attribute | SAMPLE_ATTRIBUTES/SAMPLE_ATTRIBUTE | SAMPLE_ATTRIBUTE |
                Description/Title | TITLE | SAMPLE_NAME/COMMON_NAME
                """)
            return nodes.compactMap { item in
                guard let element = item as? XMLElement else { return nil }
                func child(_ name: String) -> String? { element.elements(forName: name).first?.stringValue }
                func attribute(_ name: String) -> String? { element.attribute(forName: name)?.stringValue }
                let label: String?
                let text: String?
                switch element.name {
                case "Attribute":
                    label = attribute("attribute_name") ?? attribute("harmonized_name")
                    text = element.stringValue
                case "SAMPLE_ATTRIBUTE":
                    label = child("TAG")
                    text = child("VALUE")
                case "COMMON_NAME":
                    label = "Common Name"
                    text = element.stringValue
                default:
                    label = "Sample Title"
                    text = element.stringValue
                }
                guard let name = label?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty, name.lowercased() != "design",
                      let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                let key = attribute("harmonized_name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let unit = child("UNITS") ?? attribute("unit") ?? attribute("units")
                return SampleAttribute(name: name, key: key.isEmpty ? name : key, value: text, unit: unit)
            }
        }
    }
}
