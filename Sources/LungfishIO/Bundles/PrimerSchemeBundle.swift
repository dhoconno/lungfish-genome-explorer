import Foundation

public struct PrimerSchemeManifest: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let name: String
    public let displayName: String
    public let description: String?
    public let organism: String?
    /// The accessions the BED's contig is anchored to. Empty for a bundle that describes its reference in
    /// ``referenceFasta`` instead (catalogue bundles, whose contigs are not always NCBI accessions).
    public let referenceAccessions: [ReferenceAccession]
    public let primerCount: Int
    public let ampliconCount: Int
    public let source: String?
    public let sourceURL: String?
    public let version: String?
    public let created: Date?
    public let imported: Date?
    public let attachments: [AttachmentEntry]?
    /// The `reference.fasta` the bundle holds: path, SHA-256, and each contig with its length.
    public let referenceFasta: ReferenceFASTA?
    /// Where the scheme came from upstream: registry, commit, id, status, licence and attribution.
    public let catalogue: Catalogue?
    /// The nominal amplicon length in bases, from the scheme's design.
    public let ampliconSize: Int?

    public init(
        schemaVersion: Int,
        name: String,
        displayName: String,
        description: String? = nil,
        organism: String? = nil,
        referenceAccessions: [ReferenceAccession],
        primerCount: Int,
        ampliconCount: Int,
        source: String? = nil,
        sourceURL: String? = nil,
        version: String? = nil,
        created: Date? = nil,
        imported: Date? = nil,
        attachments: [AttachmentEntry]? = nil,
        referenceFasta: ReferenceFASTA? = nil,
        catalogue: Catalogue? = nil,
        ampliconSize: Int? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.displayName = displayName
        self.description = description
        self.organism = organism
        self.referenceAccessions = referenceAccessions
        self.primerCount = primerCount
        self.ampliconCount = ampliconCount
        self.source = source
        self.sourceURL = sourceURL
        self.version = version
        self.created = created
        self.imported = imported
        self.attachments = attachments
        self.referenceFasta = referenceFasta
        self.catalogue = catalogue
        self.ampliconSize = ampliconSize
    }

    // `reference_accessions` may be missing when `reference_fasta` is given, so it decodes as empty.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        name = try container.decode(String.self, forKey: .name)
        displayName = try container.decode(String.self, forKey: .displayName)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        organism = try container.decodeIfPresent(String.self, forKey: .organism)
        referenceAccessions = try container.decodeIfPresent([ReferenceAccession].self, forKey: .referenceAccessions) ?? []
        primerCount = try container.decode(Int.self, forKey: .primerCount)
        ampliconCount = try container.decode(Int.self, forKey: .ampliconCount)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL)
        version = try container.decodeIfPresent(String.self, forKey: .version)
        created = try container.decodeIfPresent(Date.self, forKey: .created)
        imported = try container.decodeIfPresent(Date.self, forKey: .imported)
        attachments = try container.decodeIfPresent([AttachmentEntry].self, forKey: .attachments)
        referenceFasta = try container.decodeIfPresent(ReferenceFASTA.self, forKey: .referenceFasta)
        catalogue = try container.decodeIfPresent(Catalogue.self, forKey: .catalogue)
        ampliconSize = try container.decodeIfPresent(Int.self, forKey: .ampliconSize)
    }

    /// The canonical accession, else the first accession, else the first contig of the bundled reference.
    public var canonicalAccession: String {
        referenceAccessions.first(where: \.canonical)?.accession
            ?? referenceAccessions.first?.accession
            ?? referenceFasta?.contigs.first?.name
            ?? ""
    }

    public var equivalentAccessions: [String] {
        referenceAccessions.filter { !$0.canonical }.map(\.accession)
    }

    /// Every reference name the BED may sit on: the canonical accession, its equivalents, then the contigs of the
    /// bundled reference, each once.
    public var knownReferenceNames: [String] {
        var seen = Set<String>()
        let names = [canonicalAccession] + equivalentAccessions + (referenceFasta?.contigs.map(\.name) ?? [])
        return names.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public struct ReferenceAccession: Codable, Sendable, Equatable {
        public let accession: String
        public var canonical: Bool = false
        public var equivalent: Bool = false

        private enum CodingKeys: String, CodingKey {
            case accession
            case canonical
            case equivalent
        }

        public init(accession: String, canonical: Bool = false, equivalent: Bool = false) {
            self.accession = accession
            self.canonical = canonical
            self.equivalent = equivalent
        }

        // Custom decoder required: Swift's synthesized Codable does not honor
        // stored-property defaults for missing keys; it calls `decode(...)` which
        // throws `keyNotFound`. `decodeIfPresent(...) ?? <default>` is the fix.
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.accession = try container.decode(String.self, forKey: .accession)
            self.canonical = try container.decodeIfPresent(Bool.self, forKey: .canonical) ?? false
            self.equivalent = try container.decodeIfPresent(Bool.self, forKey: .equivalent) ?? false
        }
    }

    public struct AttachmentEntry: Codable, Sendable, Equatable {
        public let path: String
        public let description: String?

        public init(path: String, description: String? = nil) {
            self.path = path
            self.description = description
        }
    }

    /// The reference FASTA inside the bundle.
    public struct ReferenceFASTA: Codable, Sendable, Equatable {
        public let path: String
        public let sha256: String
        public let contigs: [Contig]

        public struct Contig: Codable, Sendable, Equatable {
            public let name: String
            public let length: Int

            public init(name: String, length: Int) {
                self.name = name
                self.length = length
            }
        }

        public init(path: String, sha256: String, contigs: [Contig]) {
            self.path = path
            self.sha256 = sha256
            self.contigs = contigs
        }
    }

    /// The scheme's upstream record. `status` is the registry's development status (validated, tested, draft or
    /// deprecated), `license` an SPDX id, nil when the maker published none (``licenseNote`` says so).
    public struct Catalogue: Codable, Sendable, Equatable {
        public let registry: String
        public let commit: String?
        public let id: String?
        public let status: String?
        public let license: String?
        public let licenseNote: String?
        public let authors: [String]
        public let citations: [String]
        public let primerBEDMD5: String?
        public let referenceFASTAMD5: String?
        public let url: String?
        /// True when both files are byte-identical to upstream.
        public let unmodified: Bool?
        /// Other names `--primer-scheme` accepts for this bundle, such as the catalogue id.
        public let aliases: [String]

        public init(registry: String, commit: String? = nil, id: String? = nil, status: String? = nil,
                    license: String? = nil, licenseNote: String? = nil, authors: [String] = [], citations: [String] = [],
                    primerBEDMD5: String? = nil, referenceFASTAMD5: String? = nil, url: String? = nil,
                    unmodified: Bool? = nil, aliases: [String] = []) {
            self.registry = registry
            self.commit = commit
            self.id = id
            self.status = status
            self.license = license
            self.licenseNote = licenseNote
            self.authors = authors
            self.citations = citations
            self.primerBEDMD5 = primerBEDMD5
            self.referenceFASTAMD5 = referenceFASTAMD5
            self.url = url
            self.unmodified = unmodified
            self.aliases = aliases
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            registry = try container.decode(String.self, forKey: .registry)
            commit = try container.decodeIfPresent(String.self, forKey: .commit)
            id = try container.decodeIfPresent(String.self, forKey: .id)
            status = try container.decodeIfPresent(String.self, forKey: .status)
            license = try container.decodeIfPresent(String.self, forKey: .license)
            licenseNote = try container.decodeIfPresent(String.self, forKey: .licenseNote)
            authors = try container.decodeIfPresent([String].self, forKey: .authors) ?? []
            citations = try container.decodeIfPresent([String].self, forKey: .citations) ?? []
            primerBEDMD5 = try container.decodeIfPresent(String.self, forKey: .primerBEDMD5)
            referenceFASTAMD5 = try container.decodeIfPresent(String.self, forKey: .referenceFASTAMD5)
            url = try container.decodeIfPresent(String.self, forKey: .url)
            unmodified = try container.decodeIfPresent(Bool.self, forKey: .unmodified)
            aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
        }

        enum CodingKeys: String, CodingKey {
            case registry, commit, id, status, license, authors, citations, url, unmodified, aliases
            case licenseNote = "license_note"
            case primerBEDMD5 = "primer_bed_md5"
            case referenceFASTAMD5 = "reference_fasta_md5"
        }
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case name
        case displayName = "display_name"
        case description
        case organism
        case referenceAccessions = "reference_accessions"
        case primerCount = "primer_count"
        case ampliconCount = "amplicon_count"
        case source
        case sourceURL = "source_url"
        case version
        case created
        case imported
        case attachments
        case referenceFasta = "reference_fasta"
        case catalogue
        case ampliconSize = "amplicon_size"
    }
}

public struct PrimerSchemeBundle: Sendable {
    /// The file name of the reference FASTA a bundle may hold beside `primers.bed`.
    public static let referenceFilename = "reference.fasta"

    public let url: URL
    public let manifest: PrimerSchemeManifest
    public let bedURL: URL
    public let fastaURL: URL?
    public let provenanceURL: URL
    /// The reference FASTA the bundle holds, nil when it holds none.
    public let referenceURL: URL?

    public enum LoadError: Error, LocalizedError, Sendable {
        case missingManifest
        case missingBED
        case missingProvenance
        case invalidManifest(underlying: Error & Sendable)

        public var errorDescription: String? {
            switch self {
            case .missingManifest: return "Bundle is missing manifest.json."
            case .missingBED: return "Bundle is missing primers.bed."
            case .missingProvenance: return "Bundle is missing PROVENANCE.md."
            case .invalidManifest(let underlying):
                return "manifest.json is invalid: \(underlying.localizedDescription)"
            }
        }
    }

    public static func load(from url: URL) throws -> PrimerSchemeBundle {
        let fm = FileManager.default
        let manifestURL = url.appendingPathComponent("manifest.json")
        let bedURL = url.appendingPathComponent("primers.bed")
        let fastaURL = url.appendingPathComponent("primers.fasta")
        let provenanceURL = url.appendingPathComponent("PROVENANCE.md")

        guard fm.fileExists(atPath: manifestURL.path) else { throw LoadError.missingManifest }
        guard fm.fileExists(atPath: bedURL.path) else { throw LoadError.missingBED }
        guard fm.fileExists(atPath: provenanceURL.path) else { throw LoadError.missingProvenance }

        let data = try Data(contentsOf: manifestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest: PrimerSchemeManifest
        do {
            manifest = try decoder.decode(PrimerSchemeManifest.self, from: data)
        } catch {
            throw LoadError.invalidManifest(underlying: error)
        }

        // The manifest names a file inside the bundle only, never a path out of it.
        let named = manifest.referenceFasta?.path ?? referenceFilename
        let referenceURL = url.appendingPathComponent(named.contains("/") || named.hasPrefix(".") ? referenceFilename : named)
        let holdsReference = fm.fileExists(atPath: referenceURL.path)
        guard !manifest.referenceAccessions.isEmpty || (manifest.referenceFasta != nil && holdsReference) else {
            throw LoadError.invalidManifest(
                underlying: DecodingError.dataCorrupted(
                    .init(codingPath: [], debugDescription:
                        "reference_accessions must contain at least one entry, or reference_fasta must name the bundle's FASTA")
                )
            )
        }

        return PrimerSchemeBundle(
            url: url,
            manifest: manifest,
            bedURL: bedURL,
            fastaURL: fm.fileExists(atPath: fastaURL.path) ? fastaURL : nil,
            provenanceURL: provenanceURL,
            referenceURL: holdsReference ? referenceURL : nil
        )
    }
}
