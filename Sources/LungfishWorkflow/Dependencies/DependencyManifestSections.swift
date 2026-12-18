// DependencyManifestSections.swift - Manifest sections for the single dependency source of truth
// Copyright (c) 2025 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import CryptoKit

/// The `ManagedToolLock` document, viewed as the app's single dependency manifest:
/// managed CLI tools, optional pack tools, pipeline pins, bundled/catalog databases,
/// and bootstrap (micromamba) metadata.
public typealias DependencyManifest = ManagedToolLock

public struct ManagedPythonRuntimeWheelSource: Sendable, Codable, Hashable {
    public let url: URL
    public let sha256: String
    public let sourceRevision: String
    public let upstreamRevision: String

    public init(url: URL, sha256: String, sourceRevision: String, upstreamRevision: String) {
        self.url = url
        self.sha256 = sha256.lowercased()
        self.sourceRevision = sourceRevision.lowercased()
        self.upstreamRevision = upstreamRevision.lowercased()
    }

    func validateRequestedIdentity() throws {
        let safe = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._+-")
        let components = url.pathComponents
        let validHex: (String, Int) -> Bool = { value, count in
            value.count == count && value.allSatisfy { $0.isASCII && $0.isHexDigit }
        }
        guard url.scheme == "https", url.host == "github.com", url.port == nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              components.count == 7, components[0] == "/",
              components[3] == "releases", components[4] == "download",
              components[1...2].allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(safe.contains) }),
              !components[5].isEmpty, components[5].unicodeScalars.allSatisfy(safe.contains),
              components[6].hasSuffix(".whl"),
              components[6].unicodeScalars.allSatisfy(safe.contains),
              validHex(sha256, 64), validHex(sourceRevision, 40),
              validHex(upstreamRevision, 40) else {
            throw CondaLockfileError.invalidSpecification(
                "Managed Python wheel source requires an immutable GitHub release wheel, SHA-256, and exact source revisions.")
        }
    }
}

public struct ManagedPythonRuntimeSpec: Sendable, Codable, Hashable {
    public let distributionName: String
    public let version: String
    public let pythonABI: String
    public let platform: String
    public let basePackageSpecs: [String]
    public let requirementsResource: String
    public let requirementsSHA256: String
    public let releaseWheelSource: ManagedPythonRuntimeWheelSource?

    public init(
        distributionName: String,
        version: String,
        pythonABI: String,
        platform: String,
        basePackageSpecs: [String],
        requirementsResource: String,
        requirementsSHA256: String,
        releaseWheelSource: ManagedPythonRuntimeWheelSource? = nil
    ) {
        self.distributionName = distributionName
        self.version = version
        self.pythonABI = pythonABI
        self.platform = platform
        self.basePackageSpecs = basePackageSpecs
        self.requirementsResource = requirementsResource
        self.requirementsSHA256 = requirementsSHA256.lowercased()
        self.releaseWheelSource = releaseWheelSource
    }

    func validateRequestedIdentity() throws {
        let simple = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let safeDistribution = !distributionName.isEmpty
            && distributionName != "." && distributionName != ".."
            && distributionName.unicodeScalars.allSatisfy(simple.contains)
        let pinnedBasePackages = basePackageSpecs.allSatisfy { packageSpec in
            let channelAndSpec = packageSpec.split(separator: "::", omittingEmptySubsequences: false)
            guard channelAndSpec.count == 2, !channelAndSpec[0].isEmpty else { return false }
            let identity = channelAndSpec[1].split(separator: "=", omittingEmptySubsequences: false)
            return identity.count == 3 && identity.allSatisfy { !$0.isEmpty }
        }
        guard safeDistribution, !version.isEmpty,
              pythonABI.count >= 4, pythonABI.hasPrefix("cp"),
              pythonABI.dropFirst(2).allSatisfy(\.isNumber),
              platform == "osx-arm64", !basePackageSpecs.isEmpty,
              pinnedBasePackages,
              !requirementsResource.isEmpty,
              requirementsResource.unicodeScalars.allSatisfy(simple.contains),
              requirementsResource.hasSuffix(".txt"),
              requirementsSHA256.count == 64,
              requirementsSHA256.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw CondaLockfileError.invalidSpecification(
                "Python runtime requires a pinned osx-arm64 identity, base packages, and hashed requirements resource."
            )
        }
        try releaseWheelSource?.validateRequestedIdentity()
    }

    func matches(pythonVersion: String) -> Bool {
        let components = pythonVersion.split(separator: ".")
        guard components.count >= 2 else { return false }
        return pythonABI == "cp\(components[0])\(components[1])"
    }
}

/// A pinned tool belonging to an optional `PluginPack` (as opposed to the always-installed
/// `ManagedToolLock.tools`).
public struct PackToolSpec: Sendable, Codable, Hashable, Identifiable {
    public var id: String { "\(packID)/\(toolID)" }
    public let packID: String
    public let toolID: String
    public let environment: String
    /// A local Apple Silicon build has a version pin and no conda package.
    public let packageSpec: String?
    public let localBinary: Bool?
    public let executables: [String]
    public let version: String
    public let license: String?
    public let sourceUrl: String?
    /// Opt-in: when this environment already exists on disk with all `executables` present but
    /// its conda-meta carries no record of the pinned package, keep what is there instead of
    /// reinstalling over it.
    ///
    /// Absent (or false) means the ordinary policy applies: unreadable provenance is a
    /// `.metadataMismatch` and the environment is reinstalled from the pin. Set this only for a
    /// tool whose pinned build is not an improvement on what a user is likely to have built
    /// themselves, because it trades "the manifest is the authority" for "do not destroy a
    /// working local install". It never suppresses a genuine version or build change, and never
    /// suppresses the first install of a missing environment.
    public let preserveExistingInstall: Bool?
    /// Present when the pack builds this tool FROM SOURCE instead of installing
    /// `packageSpec`. The pins a source build depends on (its toolchain packages and the
    /// pinned tarball) live here so the sweep tooling can see them; the guard tests
    /// forbid conda spec literals outside the manifest. `packageSpec` remains the conda
    /// fallback the reconciler applies when it must rebuild the environment itself.
    public let sourceBuild: SourceBuildSpec?
    public let pythonRuntime: ManagedPythonRuntimeSpec?

    public init(
        packID: String,
        toolID: String,
        environment: String,
        packageSpec: String,
        executables: [String],
        version: String,
        license: String?,
        sourceUrl: String?,
        preserveExistingInstall: Bool? = nil,
        sourceBuild: SourceBuildSpec? = nil,
        pythonRuntime: ManagedPythonRuntimeSpec? = nil
    ) {
        self.packID = packID
        self.toolID = toolID
        self.environment = environment
        self.packageSpec = packageSpec
        self.localBinary = nil
        self.executables = executables
        self.version = version
        self.license = license
        self.sourceUrl = sourceUrl
        self.preserveExistingInstall = preserveExistingInstall
        self.sourceBuild = sourceBuild
        self.pythonRuntime = pythonRuntime
    }

    enum CodingKeys: String, CodingKey {
        case packID, toolID = "id", environment, packageSpec, executables, version, license, sourceUrl
        case preserveExistingInstall, localBinary
        case sourceBuild
        case pythonRuntime
    }
}

/// A source build a pack tool applies instead of its conda `packageSpec`.
public struct SourceBuildSpec: Sendable, Codable, Hashable {
    /// The version the source build produces; this is what the tool actually is.
    public let version: String
    /// The pinned source archive.
    public let url: String
    /// SHA-256 of the archive, lowercase hex.
    public let sha256: String
    /// Conda packages the build and runtime need, installed in place of `packageSpec`.
    public let toolchainPackages: [String]

    public init(version: String, url: String, sha256: String, toolchainPackages: [String]) {
        self.version = version
        self.url = url
        self.sha256 = sha256.lowercased()
        self.toolchainPackages = toolchainPackages
    }
}

/// A pinned external pipeline (e.g. a Nextflow pipeline repository) the app invokes.
public struct PipelineSpec: Sendable, Codable, Hashable, Identifiable {
    public let id: String
    public let repository: String
    public let revision: String
    public let releaseVersion: String
}

/// Whether a database update is merely advisory (the app notes a newer version exists) or
/// required (the app blocks/prompts because the installed database is incompatible).
public enum DatabaseUpdatePolicy: String, Sendable, Codable {
    case advisory
    case required
}

/// A catalog label is not an artifact pin. Live and unpinned sources are
/// identified by the actual received bytes and retained installed payload.
public enum DatabaseSourcePolicy: String, Sendable, Codable, Hashable {
    case pinnedArchive
    case unpinnedArchive
    case liveSnapshot
    case localBuild
    case bundledPayload
}

public struct DatabaseSpec: Sendable, Codable, Hashable, Identifiable {
    public let id: String
    public let tool: String
    public let displayName: String
    public let version: String
    public let url: String?
    public let filename: String?
    public let md5: String?
    public let sha256: String?
    public let md5Sidecar: Bool?
    public let indexFormat: Int?
    public let minimumToolVersion: String?
    public let sizeBytes: Int64?
    public let sizeOnDisk: Int64?
    public let recommendedRAM: Int64?
    public let description: String?
    public let releaseDate: String?
    public let sourceUrl: String?
    public let releasesUrl: String?
    public let updatePolicy: DatabaseUpdatePolicy?
    /// Kraken2 collection raw value when this entry is a Kraken2 catalog entry (e.g. "standard-16").
    public let collection: String?

    public var sourcePolicy: DatabaseSourcePolicy? = nil
    /// How LGE built the file this entry pins, when LGE hosts it (``DatabaseBuildSpec``).
    public var build: DatabaseBuildSpec? = nil

    public var effectiveSourcePolicy: DatabaseSourcePolicy {
        sourcePolicy ?? ((sha256 != nil || md5 != nil) ? .pinnedArchive : (url != nil ? .unpinnedArchive : .localBuild))
    }

    func validateSourceIdentity() throws {
        func validDigest(_ value: String?, length: Int) -> Bool {
            guard let value else { return false }
            return value.count == length && value.allSatisfy { $0.isASCII && $0.isHexDigit }
        }
        if (sha256 != nil && !validDigest(sha256, length: 64)) || (md5 != nil && !validDigest(md5, length: 32)) {
            throw CondaLockfileError.invalidSpecification("Database '\(id)' has a malformed expected archive digest.")
        }
        if effectiveSourcePolicy == .pinnedArchive {
            guard let url, let source = URL(string: url), source.scheme == "https", source.host != nil,
                  validDigest(sha256, length: 64) || validDigest(md5, length: 32) else {
                throw CondaLockfileError.invalidSpecification("Pinned database '\(id)' requires an HTTPS archive URL and an expected digest.")
            }
        }
        if effectiveSourcePolicy == .liveSnapshot && (sha256 != nil || md5 != nil || version != "live") {
            throw CondaLockfileError.invalidSpecification("Live database '\(id)' cannot claim a fixed version or expected snapshot digest.")
        }
    }

    public var effectiveUpdatePolicy: DatabaseUpdatePolicy { updatePolicy ?? .advisory }
}

/// Pinned micromamba binary metadata used to bootstrap the conda root.
public struct MicromambaSpec: Sendable, Codable, Hashable {
    public let version: String
    /// Keyed by platform ("osx-arm64").
    public let sha256: [String: String]?
    /// Deterministic hashes produced by committed packaging transforms.
    public let packagedSha256: [String: String]?

    public init(
        version: String,
        sha256: [String: String]?,
        packagedSha256: [String: String]? = nil
    ) {
        self.version = version
        self.sha256 = sha256
        self.packagedSha256 = packagedSha256
    }
}

/// Bootstrap-time pins (currently just micromamba itself).
public struct BootstrapSpec: Sendable, Codable, Hashable {
    public let micromamba: MicromambaSpec
}

public extension ManagedToolLock {
    /// The bundled dependency manifest, decoded once and cached.
    ///
    /// Callers that build static tables (`PluginPack.builtIn`) read specs through this
    /// instead of re-decoding the JSON per lookup. If the bundled resource cannot be
    /// loaded, this is an empty manifest, so downstream tables fall back to their own
    /// missing-entry handling rather than trapping at launch.
    static let bundled: ManagedToolLock = bundledResource?.lock
        ?? ManagedToolLock(
            packID: "lungfish-tools",
            displayName: "Third-Party Tools",
            version: "unknown",
            tools: [],
            managedData: []
        )

    /// The identity of the bundled lock file, from the same read as `bundled`. Nil when the
    /// resource cannot be read or decoded, never the hash of empty data.
    static let bundledIdentity: ManagedToolLockIdentity? = bundledResource.map {
        ManagedToolLockIdentity(lock: $0.lock, lockData: $0.data)
    }

    /// The manifest's dependency set, falling back to a legacy synthetic identifier
    /// (`legacy-<version>`) for manifests written before `dependencySet` existed.
    var resolvedDependencySet: String { dependencySet ?? "legacy-\(version)" }

    func packTool(packID: String, id: String) -> PackToolSpec? {
        packTools.first { $0.packID == packID && $0.toolID == id }
    }
    func pipeline(id: String) -> PipelineSpec? { pipelines.first { $0.id == id } }
    func database(id: String) -> DatabaseSpec? { databases.first { $0.id == id } }

    /// The conda package spec (`channel::name=version=build`) for a managed tool or pack tool,
    /// looked up by its `environment` name. Managed `tools` are searched before `packTools`.
    func packageSpec(forEnvironment environment: String) -> String? {
        tools.first { $0.environment == environment }?.packageSpec
            ?? packTools.first { $0.environment == environment }?.packageSpec
    }

    /// The pinned version for a managed tool or pack tool, looked up by its `environment` name.
    func toolVersion(forEnvironment environment: String) -> String? {
        tools.first { $0.environment == environment }?.version
            ?? packTools.first { $0.environment == environment }?.version
    }

    /// Every conda spec the manifest pins (managed tools + pack tools).
    var allCondaSpecs: [String] {
        tools.map(\.packageSpec) + packTools.flatMap {
            $0.pythonRuntime?.basePackageSpecs ?? ($0.packageSpec.map { [$0] } ?? [])
        }
    }

    /// sha256 over canonical (sorted-keys) JSON of the manifest.
    var manifestHash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(self)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
