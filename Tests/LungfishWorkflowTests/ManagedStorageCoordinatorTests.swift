import XCTest
import LungfishCore
@testable import LungfishWorkflow

final class ManagedStorageCoordinatorTests: XCTestCase {
    private var tempDir: URL!

    private struct CopyRecord: Equatable, Sendable {
        let from: String
        let to: String
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("managed-storage-coordinator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func requireContainedStorage(_ store: ManagedStorageConfigStore, destination: URL? = nil) throws {
        let fixturePath = tempDir.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var roots = [store.currentLocation().rootURL]
        if let destination { roots.append(destination) }
        if case .loaded(let config) = store.bootstrapConfigLoadState() {
            roots.append(URL(fileURLWithPath: config.activeRootPath))
            if let previousRoot = config.previousRootPath {
                roots.append(URL(fileURLWithPath: previousRoot))
            }
        }
        guard roots.allSatisfy({ $0.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(fixturePath) }) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey:
                "Storage fixture refuses to mutate a root outside its temporary directory."])
        }
    }

    func testLeavingBorrowedPreviewStorageNeverOffersOrDeletesItsOldCopies() async throws {
        let root = tempDir.appendingPathComponent("preview")
        let home = tempDir.appendingPathComponent("debug-home")
        let target = tempDir.appendingPathComponent("debug-storage")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("databases"), withIntermediateDirectories: true)
        let payload = root.appendingPathComponent("databases/keep.txt")
        try Data("preview data".utf8).write(to: payload)
        let store = ManagedStorageConfigStore(homeDirectory: home, appIdentity: .debug,
            environmentProvider: { ["LUNGFISH_SHARED_PREVIEW_ROOT": root.path] })
        XCTAssertEqual(store.currentLocation().rootURL.path, root.path)
        let coordinator = ManagedStorageCoordinator(configStore: store,
            databaseMigrator: { _, _ in }, toolInstaller: { _ in }, verifier: { _ in })
        try requireContainedStorage(store, destination: target)
        try await coordinator.changeLocation(to: target)
        guard case .loaded(let config) = store.bootstrapConfigLoadState() else {
            return XCTFail("Expected explicit Debug storage after relocation")
        }
        XCTAssertNil(config.previousRootPath)
        try await coordinator.removeOldLocalCopies()
        XCTAssertEqual(try Data(contentsOf: payload), Data("preview data".utf8))
    }

    func testFixtureRejectsAmbientRootBeforeStorageMutation() throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let outsideRoot = tempDir.deletingLastPathComponent().appendingPathComponent("outside-fixture").path
        let store = ManagedStorageConfigStore(homeDirectory: home,
            environmentProvider: { ["LUNGFISH_STORAGE_ROOT": outsideRoot] })
        XCTAssertThrowsError(try requireContainedStorage(store))
    }

    func testChangeLocationCopiesDatabasesReinstallsToolsAndSwitchesRootAfterVerification() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)

        actor Recorder {
            private var copiedPairs: [CopyRecord] = []
            private var installedRoots: [String] = []
            private var verifiedRoots: [String] = []

            func recordCopy(from: URL, to: URL) {
                copiedPairs.append(CopyRecord(from: from.path, to: to.path))
            }

            func recordInstalledRoot(_ url: URL) {
                installedRoots.append(url.path)
            }

            func recordVerifiedRoot(_ url: URL) {
                verifiedRoots.append(url.path)
            }

            func snapshot() -> (copies: [CopyRecord], installs: [String], verifications: [String]) {
                (copiedPairs, installedRoots, verifiedRoots)
            }
        }

        let recorder = Recorder()
        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { from, to in
                await recorder.recordCopy(from: from, to: to)
                try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
            },
            toolInstaller: { condaRoot in
                await recorder.recordInstalledRoot(condaRoot)
                try FileManager.default.createDirectory(at: condaRoot, withIntermediateDirectories: true)
            },
            verifier: { location in
                await recorder.recordVerifiedRoot(location.rootURL)
            }
        )

        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)

        let snapshot = await recorder.snapshot()
        XCTAssertEqual(configStore.currentLocation().rootURL.standardizedFileURL, newRoot.standardizedFileURL)
        XCTAssertEqual(snapshot.copies, [
            CopyRecord(
                from: oldRoot.appendingPathComponent("databases").path,
                to: newRoot.appendingPathComponent("databases").path
            )
        ])
        XCTAssertEqual(snapshot.installs, [newRoot.appendingPathComponent("conda").path])
        XCTAssertEqual(snapshot.verifications, [newRoot.path])

        guard case .loaded(let config) = configStore.bootstrapConfigLoadState() else {
            return XCTFail("Expected bootstrap config to be written")
        }
        XCTAssertEqual(config.activeRootPath, newRoot.path)
        XCTAssertEqual(config.previousRootPath, oldRoot.path)
        XCTAssertEqual(config.migrationState, .completed)
    }

    func testChangeLocationRestoresOriginalRootWhenVerificationFails() async throws {
        struct ExpectedFailure: Error {}

        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)

        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { _, _ in },
            toolInstaller: { _ in },
            verifier: { _ in throw ExpectedFailure() }
        )

        do {
            try requireContainedStorage(configStore, destination: newRoot)
            try await coordinator.changeLocation(to: newRoot)
            XCTFail("Expected verification failure")
        } catch is ExpectedFailure {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(configStore.currentLocation().rootURL.standardizedFileURL, oldRoot.standardizedFileURL)
        guard case .loaded(let config) = configStore.bootstrapConfigLoadState() else {
            return XCTFail("Expected bootstrap config to remain readable")
        }
        XCTAssertEqual(config.activeRootPath, oldRoot.path)
        XCTAssertNil(config.previousRootPath)
        XCTAssertNil(config.migrationState)
    }

    func testChangeLocationRejectsNestedRootRelationships() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("managed-root", isDirectory: true)
        let newRoot = oldRoot.appendingPathComponent("nested-child", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)

        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { _, _ in XCTFail("Migration should not start for nested roots") },
            toolInstaller: { _ in XCTFail("Install should not start for nested roots") },
            verifier: { _ in XCTFail("Verification should not start for nested roots") }
        )

        do {
            try requireContainedStorage(configStore, destination: newRoot)
            try await coordinator.changeLocation(to: newRoot)
            XCTFail("Expected nested-root migration to fail")
        } catch let error as ManagedStorageCoordinator.Error {
            guard case .nestedRootRelationship(let currentRoot, let requestedRoot) = error else {
                return XCTFail("Unexpected coordinator error: \(error)")
            }
            XCTAssertEqual(currentRoot.standardizedFileURL, oldRoot.standardizedFileURL)
            XCTAssertEqual(requestedRoot.standardizedFileURL, newRoot.standardizedFileURL)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testRemoveOldLocalCopiesDeletesOnlyManagedContentWhenPreviousRootContainsOtherFiles() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)
        try FileManager.default.createDirectory(at: oldRoot.appendingPathComponent("conda"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: oldRoot.appendingPathComponent("databases"), withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: oldRoot.appendingPathComponent("notes.txt").path,
            contents: Data("keep-me".utf8)
        )

        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { _, _ in },
            toolInstaller: { _ in },
            verifier: { _ in }
        )

        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldRoot.path))

        try requireContainedStorage(configStore)
        try await coordinator.removeOldLocalCopies()

        XCTAssertTrue(FileManager.default.fileExists(atPath: oldRoot.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldRoot.appendingPathComponent("conda").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldRoot.appendingPathComponent("databases").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldRoot.appendingPathComponent("notes.txt").path))
        guard case .loaded(let config) = configStore.bootstrapConfigLoadState() else {
            return XCTFail("Expected bootstrap config to remain readable")
        }
        XCTAssertEqual(config.activeRootPath, newRoot.path)
        XCTAssertNil(config.previousRootPath)
        XCTAssertNil(config.migrationState)
    }

    /// STORAGE-MOVE-DATABASES-NOT-COPIED. A move copies only the managed read removal data, so the cleanup must leave
    /// every database the new root does not hold, such as a Kraken 2 database, where it was.
    func testRemoveOldLocalCopiesKeepsDatabasesTheNewRootDoesNotHold() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)
        let oldDatabases = ManagedStorageLocation(rootURL: oldRoot).databaseRootURL
        let migrated = oldDatabases.appendingPathComponent("human-scrubber/human_filter.db")
        let kraken = oldDatabases.appendingPathComponent("kraken2/standard/hash.k2d")
        for file in [migrated, kraken] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("payload".utf8).write(to: file)
        }

        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { from, to in
                // As `DatabaseRegistry.copyManagedDatabases`, copy the managed id and nothing else.
                try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
                try FileManager.default.copyItem(
                    at: from.appendingPathComponent("human-scrubber"), to: to.appendingPathComponent("human-scrubber"))
            },
            toolInstaller: { _ in },
            verifier: { _ in }
        )

        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)
        try requireContainedStorage(configStore)
        try await coordinator.removeOldLocalCopies()

        XCTAssertTrue(FileManager.default.fileExists(atPath: kraken.path), "the cleanup kept the database it never copied")
        XCTAssertFalse(FileManager.default.fileExists(atPath: migrated.deletingLastPathComponent().path), "and took the copied one")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: ManagedStorageLocation(rootURL: newRoot).databaseRootURL.appendingPathComponent("human-scrubber/human_filter.db").path))
    }

    /// A database downloaded again at the new root after the move shares its tool folder (`kraken2`) with the old root's
    /// databases. The cleanup takes only what the new root holds at the same path, so the old Standard database stays.
    func testRemoveOldLocalCopiesKeepsAnOldDatabaseBesideOneDownloadedAtTheNewRoot() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)
        let oldStandard = ManagedStorageLocation(rootURL: oldRoot).databaseRootURL
            .appendingPathComponent("kraken2/standard/hash.k2d")
        let newViral = ManagedStorageLocation(rootURL: newRoot).databaseRootURL
            .appendingPathComponent("kraken2/viral/hash.k2d")
        try FileManager.default.createDirectory(at: oldStandard.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("standard".utf8).write(to: oldStandard)

        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { _, _ in },
            toolInstaller: { _ in },
            verifier: { _ in }
        )

        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)
        try FileManager.default.createDirectory(at: newViral.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("viral".utf8).write(to: newViral)
        try requireContainedStorage(configStore)
        try await coordinator.removeOldLocalCopies()

        XCTAssertEqual(try? Data(contentsOf: oldStandard), Data("standard".utf8), "the old Standard database stayed")
        XCTAssertEqual(try? Data(contentsOf: newViral), Data("viral".utf8))
    }

    /// An old `databases` folder that is a link into a store other roots read is removed as a link, as before the fix,
    /// and the cleanup never walks into the store, even where the new root holds the same database.
    func testRemoveOldLocalCopiesRemovesALinkedDatabasesFolderAsALinkOnly() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let store = tempDir.appendingPathComponent("shared-store", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)
        let shared = store.appendingPathComponent("human-scrubber/human_filter.db")
        let copied = ManagedStorageLocation(rootURL: newRoot).databaseRootURL.appendingPathComponent("human-scrubber/human_filter.db")
        for file in [shared, copied] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("payload".utf8).write(to: file)
        }
        let oldLink = ManagedStorageLocation(rootURL: oldRoot).databaseRootURL
        try FileManager.default.createDirectory(at: oldRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: oldLink.path, withDestinationPath: store.path)

        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { _, _ in },
            toolInstaller: { _ in },
            verifier: { _ in }
        )

        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)
        try requireContainedStorage(configStore)
        try await coordinator.removeOldLocalCopies()

        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: oldLink.path), "the old link is gone")
        XCTAssertEqual(try? Data(contentsOf: shared), Data("payload".utf8), "and the store it pointed at is whole")
    }

    /// L1-ARCH fix 3.2. `databases/metagenomics-db-registry.json` lists the databases kept in the old folder, and the
    /// new root writes a manifest of its own on its first load, so the cleanup must not take the old manifest by name
    /// while a database it lists stays.
    func testRemoveOldLocalCopiesKeepsTheRegistryManifestWhileADatabaseStays() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)
        let oldDatabases = ManagedStorageLocation(rootURL: oldRoot).databaseRootURL
        let newDatabases = ManagedStorageLocation(rootURL: newRoot).databaseRootURL
        let oldManifest = oldDatabases.appendingPathComponent("metagenomics-db-registry.json")
        let kraken = oldDatabases.appendingPathComponent("kraken2/standard/hash.k2d")
        try FileManager.default.createDirectory(at: kraken.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: oldManifest)
        try Data("payload".utf8).write(to: kraken)

        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { _, _ in },
            toolInstaller: { _ in },
            verifier: { _ in }
        )

        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)
        try FileManager.default.createDirectory(at: newDatabases, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: newDatabases.appendingPathComponent("metagenomics-db-registry.json"))
        try requireContainedStorage(configStore)
        try await coordinator.removeOldLocalCopies()

        XCTAssertEqual(try? Data(contentsOf: oldManifest), Data("old".utf8), "the manifest of the databases kept here stayed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: kraken.path))
    }

    /// L1-ARCH fix 3.2. With no database left to list, the old manifest goes with the rest, and so does the old
    /// `databases` folder.
    func testRemoveOldLocalCopiesTakesTheRegistryManifestWithTheLastDatabase() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)
        let oldDatabases = ManagedStorageLocation(rootURL: oldRoot).databaseRootURL
        let migrated = oldDatabases.appendingPathComponent("human-scrubber/human_filter.db")
        try FileManager.default.createDirectory(at: migrated.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("payload".utf8).write(to: migrated)
        try Data("old".utf8).write(to: oldDatabases.appendingPathComponent("metagenomics-db-registry.json"))

        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { from, to in
                // As `DatabaseRegistry.copyManagedDatabases`, copy the managed id and nothing else.
                try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
                try FileManager.default.copyItem(
                    at: from.appendingPathComponent("human-scrubber"), to: to.appendingPathComponent("human-scrubber"))
                try Data("new".utf8).write(to: to.appendingPathComponent("metagenomics-db-registry.json"))
            },
            toolInstaller: { _ in },
            verifier: { _ in }
        )

        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)
        try requireContainedStorage(configStore)
        try await coordinator.removeOldLocalCopies()

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldDatabases.path), "nothing else was kept, so the folder went")
    }

    func testChangeLocationCarriesDependencyReceiptToTheNewRoot() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)
        try FileManager.default.createDirectory(at: oldRoot, withIntermediateDirectories: true)
        let receiptPayload = Data(#"{"schemaVersion":1}"#.utf8)
        FileManager.default.createFile(
            atPath: ManagedStorageLocation(rootURL: oldRoot).dependencyReceiptURL.path,
            contents: receiptPayload
        )

        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { _, _ in },
            toolInstaller: { _ in },
            verifier: { _ in }
        )

        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)

        let movedReceipt = ManagedStorageLocation(rootURL: newRoot).dependencyReceiptURL
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedReceipt.path))
        XCTAssertEqual(try Data(contentsOf: movedReceipt), receiptPayload)

        // Cleanup takes the stale copy with the rest of the managed content.
        try requireContainedStorage(configStore)
        try await coordinator.removeOldLocalCopies()
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: ManagedStorageLocation(rootURL: oldRoot).dependencyReceiptURL.path
            )
        )
    }

    /// STORAGE-MOVE-RECEIPT-EMPTY-CONDA. The receipt says the tools are installed where it sits, so a move carries it
    /// only when the new root holds each tool the old root holds. The old root here holds samtools.
    private func moveCarryingAReceipt(
        toolInstaller: @escaping ManagedStorageCoordinator.ToolInstaller
    ) async throws -> (payload: Data, newReceipt: URL) {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)
        try FileManager.default.createDirectory(
            at: ManagedStorageLocation(rootURL: oldRoot).condaRootURL.appendingPathComponent("envs/samtools", isDirectory: true),
            withIntermediateDirectories: true
        )
        let payload = Data(#"{"schemaVersion":1}"#.utf8)
        FileManager.default.createFile(
            atPath: ManagedStorageLocation(rootURL: oldRoot).dependencyReceiptURL.path,
            contents: payload
        )
        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { _, _ in },
            toolInstaller: toolInstaller,
            verifier: { _ in }
        )
        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)
        return (payload, ManagedStorageLocation(rootURL: newRoot).dependencyReceiptURL)
    }

    func testChangeLocationLeavesTheDependencyReceiptBehindWhenTheNewRootLacksATool() async throws {
        let moved = try await moveCarryingAReceipt(toolInstaller: { _ in })

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: moved.newReceipt.path),
            "the new root holds no tool, so no receipt says it does"
        )
    }

    func testChangeLocationCarriesTheDependencyReceiptWhenTheNewRootHoldsEachTool() async throws {
        let moved = try await moveCarryingAReceipt(toolInstaller: { conda in
            try FileManager.default.createDirectory(
                at: conda.appendingPathComponent("envs/samtools", isDirectory: true),
                withIntermediateDirectories: true
            )
        })

        XCTAssertEqual(try Data(contentsOf: moved.newReceipt), moved.payload)
    }

    /// STORAGE-CLEANUP-DELETES-CONDA. A move installs no tools (the app builds its coordinator with the default tool
    /// installer, which does nothing), so the new root's `conda` is empty and the old one may hold the only copy. The
    /// cleanup keeps it until the new root holds each environment it holds, as it keeps a database the new root lacks.
    private func makeMovedRoots(
        oldEnvironments: [String],
        newEnvironments: [String]
    ) async throws -> (coordinator: ManagedStorageCoordinator, oldConda: URL, newConda: URL, configStore: ManagedStorageConfigStore) {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })
        try configStore.setActiveRoot(oldRoot)
        let oldConda = ManagedStorageLocation(rootURL: oldRoot).condaRootURL
        let newConda = ManagedStorageLocation(rootURL: newRoot).condaRootURL
        for (conda, names) in [(oldConda, oldEnvironments), (newConda, newEnvironments)] {
            for name in names {
                let tool = conda.appendingPathComponent("envs/\(name)/bin/\(name)")
                try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("tool".utf8).write(to: tool)
            }
        }
        let coordinator = ManagedStorageCoordinator(
            configStore: configStore,
            validator: { ManagedStorageLocation(rootURL: $0) },
            databaseMigrator: { _, _ in },
            toolInstaller: { _ in },
            verifier: { _ in }
        )
        try requireContainedStorage(configStore, destination: newRoot)
        try await coordinator.changeLocation(to: newRoot)
        try requireContainedStorage(configStore)
        return (coordinator, oldConda, newConda, configStore)
    }

    func testRemoveOldLocalCopiesKeepsToolsTheNewRootDoesNotHold() async throws {
        let moved = try await makeMovedRoots(oldEnvironments: ["samtools"], newEnvironments: [])
        try FileManager.default.createDirectory(at: moved.newConda, withIntermediateDirectories: true)

        try await moved.coordinator.removeOldLocalCopies()

        XCTAssertEqual(
            try? Data(contentsOf: moved.oldConda.appendingPathComponent("envs/samtools/bin/samtools")),
            Data("tool".utf8),
            "the old samtools stayed, since the new root holds no tool"
        )
        guard case .loaded(let config) = moved.configStore.bootstrapConfigLoadState() else { return XCTFail("config not loaded") }
        XCTAssertNil(config.previousRootPath, "the cleanup forgets the old folder, so the dialog says it will not offer the tools again")
    }

    func testRemoveOldLocalCopiesKeepsEveryOldToolWhileTheNewRootLacksOne() async throws {
        let moved = try await makeMovedRoots(oldEnvironments: ["samtools", "bcftools"], newEnvironments: ["samtools"])

        try await moved.coordinator.removeOldLocalCopies()

        for name in ["samtools", "bcftools"] {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: moved.oldConda.appendingPathComponent("envs/\(name)/bin/\(name)").path),
                "the old \(name) stayed while the new root lacks bcftools"
            )
        }
    }

    func testRemoveOldLocalCopiesTakesTheOldToolsOnceTheNewRootHoldsEachOne() async throws {
        let moved = try await makeMovedRoots(oldEnvironments: ["samtools", "bcftools"], newEnvironments: ["bcftools", "samtools", "bwa"])

        try await moved.coordinator.removeOldLocalCopies()

        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.oldConda.path), "each old tool is at the new root, so the old folder went")
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.newConda.appendingPathComponent("envs/samtools/bin/samtools").path))
    }

    /// `toolsKeptByCleanup` names what the new root lacks, sorted, and passes over a hidden item such as `.DS_Store`.
    func testToolsKeptByCleanupNamesWhatTheNewRootLacksAndSkipsHiddenItems() async throws {
        let moved = try await makeMovedRoots(oldEnvironments: ["samtools", "bcftools", "bwa"], newEnvironments: ["bwa"])
        try Data().write(to: moved.oldConda.appendingPathComponent("envs/.DS_Store"))
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let newRoot = tempDir.appendingPathComponent("new-root", isDirectory: true)

        XCTAssertEqual(
            ManagedStorageCoordinator.toolsKeptByCleanup(previousRoot: oldRoot, activeRoot: newRoot),
            ["bcftools", "samtools"]
        )
        XCTAssertEqual(
            ManagedStorageCoordinator.toolsKeptByCleanup(previousRoot: newRoot, activeRoot: oldRoot),
            [],
            "the new root holds nothing the old one lacks"
        )
    }

    func testRemoveOldLocalCopiesRejectsNestedRootRelationships() async throws {
        let home = tempDir.appendingPathComponent("home", isDirectory: true)
        let oldRoot = tempDir.appendingPathComponent("old-root", isDirectory: true)
        let activeRoot = oldRoot.appendingPathComponent("nested-active", isDirectory: true)
        let configStore = ManagedStorageConfigStore(homeDirectory: home, environmentProvider: { [:] })

        try FileManager.default.createDirectory(at: oldRoot.appendingPathComponent("conda"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: oldRoot.appendingPathComponent("databases"), withIntermediateDirectories: true)

        let config = ManagedStorageBootstrapConfig(
            activeRootPath: activeRoot.path,
            previousRootPath: oldRoot.path,
            migrationState: .completed
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(
            at: configStore.configURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try encoder.encode(config).write(to: configStore.configURL, options: [.atomic])

        let coordinator = ManagedStorageCoordinator(configStore: configStore)

        do {
            try requireContainedStorage(configStore)
            try await coordinator.removeOldLocalCopies()
            XCTFail("Expected nested-root cleanup to fail")
        } catch let error as ManagedStorageCoordinator.Error {
            guard case .nestedRootRelationship(let currentRoot, let requestedRoot) = error else {
                return XCTFail("Unexpected coordinator error: \(error)")
            }
            XCTAssertEqual(currentRoot.standardizedFileURL, activeRoot.standardizedFileURL)
            XCTAssertEqual(requestedRoot.standardizedFileURL, oldRoot.standardizedFileURL)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: oldRoot.appendingPathComponent("conda").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldRoot.appendingPathComponent("databases").path))
        guard case .loaded(let persisted) = configStore.bootstrapConfigLoadState() else {
            return XCTFail("Expected cleanup metadata to remain after rejection")
        }
        XCTAssertEqual(persisted.previousRootPath, oldRoot.path)
        XCTAssertEqual(persisted.migrationState, .completed)
    }
}
