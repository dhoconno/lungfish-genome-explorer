import Foundation

public struct ManagedStorageBootstrapConfig: Codable, Equatable, Sendable {
    public var activeRootPath: String
    public var previousRootPath: String?
    public var migrationState: MigrationState?

    public enum MigrationState: String, Codable, Equatable, Sendable {
        case pending
        case completed
    }

    public init(
        activeRootPath: String,
        previousRootPath: String? = nil,
        migrationState: MigrationState? = nil
    ) {
        self.activeRootPath = activeRootPath
        self.previousRootPath = previousRootPath
        self.migrationState = migrationState
    }
}

public final class ManagedStorageConfigStore: @unchecked Sendable {
    private static let defaultShared = ManagedStorageConfigStore()

    @MainActor private static var sharedOverride: ManagedStorageConfigStore?

    /// App-wide managed storage config source.
    ///
    /// Public code can read the singleton but cannot replace its identity; tests that need an
    /// isolated home directory should use ``overrideSharedForTesting(_:)`` under `@testable`.
    @MainActor public static var shared: ManagedStorageConfigStore {
        sharedOverride ?? defaultShared
    }

    /// Replaces ``shared`` for tests that must isolate managed storage under a temporary home.
    /// Pass `nil` to restore the process default.
    @MainActor
    static func overrideSharedForTesting(_ store: ManagedStorageConfigStore?) {
        sharedOverride = store
    }

    private static let legacyDatabaseStorageLocationKey = "DatabaseStorageLocation"

    public enum BootstrapConfigLoadState: Sendable, Equatable {
        case missing
        case malformed
        case loaded(ManagedStorageBootstrapConfig)
    }

    public let configURL: URL

    private let fileManager: FileManager
    private let homeDirectory: URL
    private let appIdentity: LungfishAppIdentity
    private let environmentProvider: @Sendable () -> [String: String]
    private var legacyDefaults: UserDefaults

    /// Tests set this before using an isolated store; production keeps standard defaults.
    func overrideLegacyDefaultsForTesting(_ defaults: UserDefaults) {
        legacyDefaults = defaults
    }

    public convenience init(
        fileManager: FileManager = .default,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        appIdentity: LungfishAppIdentity = .current
    ) {
        self.init(fileManager: fileManager, homeDirectory: homeDirectory, appIdentity: appIdentity,
            environmentProvider: { ProcessInfo.processInfo.environment })
    }

    public init(
        fileManager: FileManager = .default,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        appIdentity: LungfishAppIdentity = .current,
        environmentProvider: @escaping @Sendable () -> [String: String]
    ) {
        self.fileManager = fileManager
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.appIdentity = appIdentity
        self.legacyDefaults = appIdentity.preferences
        self.environmentProvider = environmentProvider
        self.configURL = self.homeDirectory
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent(appIdentity.managedStorageConfigDirectoryName, isDirectory: true)
            .appendingPathComponent("storage-location.json")
    }

    public var defaultLocation: ManagedStorageLocation {
        ManagedStorageLocation.defaultLocation(
            homeDirectory: homeDirectory,
            appIdentity: appIdentity
        )
    }

    public func bootstrapConfigLoadState() -> BootstrapConfigLoadState {
        guard fileManager.fileExists(atPath: configURL.path) else {
            return .missing
        }

        do {
            let data = try Data(contentsOf: configURL)
            let config = try JSONDecoder().decode(ManagedStorageBootstrapConfig.self, from: data)
            return .loaded(config)
        } catch {
            return .malformed
        }
    }

    public func currentLocation() -> ManagedStorageLocation {
        currentLocation(environment: environmentProvider())
    }

    /// A standalone upstream CLI uses Stable identity, while a CLI bundled inside
    /// an app follows that app's channel. Every GUI channel still passes its
    /// resolved storage explicitly so child workflows use the same dependencies
    /// even when a custom root or a borrowed Preview root is in effect.
    public func subprocessEnvironment() -> [String: String] {
        subprocessEnvironment(environment: environmentProvider())
    }

    public func subprocessEnvironment(environment: [String: String]) -> [String: String] {
        var result = environment
        result["LUNGFISH_STORAGE_ROOT"] = currentLocation(environment: environment).rootURL.path
        result["LUNGFISH_CONDA_ROOT"] = currentCondaRootURL(environment: environment).path
        return result
    }

    /// The Preview root selected by this Debug launch, without persisting a storage preference.
    /// Launch code sets the marker only after checking dependency compatibility.
    public var automaticallySharedPreviewLocation: ManagedStorageLocation? {
        automaticallySharedPreviewLocation(environment: environmentProvider())
    }

    public func automaticallySharedPreviewLocation(environment: [String: String]) -> ManagedStorageLocation? {
        guard appIdentity.isDebug, !appIdentity.isFork,
              ["LUNGFISH_STORAGE_ROOT", "LUNGFISH_CONDA_ROOT"].allSatisfy({ key in
                  environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
              }),
              case .missing = bootstrapConfigLoadState(),
              let path = environment["LUNGFISH_SHARED_PREVIEW_ROOT"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              path.hasPrefix("/") else { return nil }

        let root = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        var isDirectory = ObjCBool(false)
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue,
              case .valid = ManagedStorageLocation.validateSelection(root, fileManager: fileManager) else {
            return nil
        }
        return ManagedStorageLocation(rootURL: root)
    }

    public func currentLocation(environment: [String: String]) -> ManagedStorageLocation {
        if let override = environment["LUNGFISH_STORAGE_ROOT"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            let overrideURL = URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
            switch ManagedStorageLocation.validateSelection(overrideURL) {
            case .valid:
                return ManagedStorageLocation(rootURL: overrideURL)
            case .invalid(let error):
                NSLog("ManagedStorageConfigStore: ignoring LUNGFISH_STORAGE_ROOT override (%@): %@", overrideURL.path, error.localizedDescription)
            }
        }

        switch bootstrapConfigLoadState() {
        case .loaded(let config) where !config.activeRootPath.isEmpty:
            return ManagedStorageLocation(rootURL: URL(fileURLWithPath: config.activeRootPath, isDirectory: true))
        case .missing:
            if let shared = automaticallySharedPreviewLocation(environment: environment) { return shared }
            return appIdentity.allowsUpstreamLegacyMigration ? (legacyLocation() ?? defaultLocation) : defaultLocation
        case .malformed:
            return defaultLocation
        case .loaded:
            return defaultLocation
        }
    }

    public func currentCondaRootURL() -> URL {
        currentCondaRootURL(environment: environmentProvider())
    }

    public func currentCondaRootURL(environment: [String: String]) -> URL {
        if let override = environment["LUNGFISH_CONDA_ROOT"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            let overrideURL = URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
            guard let refusal = condaRootOverrideRefusal(environment: environment) else { return overrideURL }
            let fallback = currentLocation(environment: environment).condaRootURL
            NSLog("ManagedStorageConfigStore: ignoring LUNGFISH_CONDA_ROOT override (%@): %@ Using %@ instead.", overrideURL.path, refusal.localizedDescription, fallback.path)
            return fallback
        }
        return currentLocation(environment: environment).condaRootURL
    }

    /// Why a `LUNGFISH_CONDA_ROOT` override in `environment` is not used, nil when there is none or it is used. The reasons
    /// are the ones `validateCondaRootSelection` gives, a space, nesting in a project or the app, and a parent that is not a folder.
    public func condaRootOverrideRefusal(environment: [String: String]) -> ManagedStorageLocation.ValidationError? {
        guard let override = environment["LUNGFISH_CONDA_ROOT"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !override.isEmpty,
              case .invalid(let error) = ManagedStorageLocation.validateCondaRootSelection(
                  URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
              ) else { return nil }
        return error
    }

    public func resetToDefaultLocation() throws {
        try removeBootstrapConfigIfPresent()
        if appIdentity.allowsUpstreamLegacyMigration {
            legacyDefaults.removeObject(forKey: Self.legacyDatabaseStorageLocationKey)
        }
    }

    public func setActiveRoot(_ rootURL: URL) throws {
        let location = ManagedStorageLocation(rootURL: rootURL)
        switch ManagedStorageLocation.validateSelection(location.rootURL) {
        case .valid:
            break
        case .invalid(let error):
            throw error
        }

        try saveBootstrapConfig(ManagedStorageBootstrapConfig(activeRootPath: location.rootURL.path))
    }

    private func legacyLocation() -> ManagedStorageLocation? {
        guard let path = legacyDefaults.string(forKey: Self.legacyDatabaseStorageLocationKey),
              !path.isEmpty else {
            return nil
        }

        let location = ManagedStorageLocation(rootURL: URL(fileURLWithPath: path, isDirectory: true))
        guard case .valid = ManagedStorageLocation.validateSelection(location.rootURL) else {
            return nil
        }
        return location
    }

    private func saveBootstrapConfig(_ config: ManagedStorageBootstrapConfig) throws {
        try fileManager.createDirectory(
            at: configURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: configURL, options: [.atomic])
    }

    private func removeBootstrapConfigIfPresent() throws {
        if fileManager.fileExists(atPath: configURL.path) {
            try fileManager.removeItem(at: configURL)
        }
    }
}
