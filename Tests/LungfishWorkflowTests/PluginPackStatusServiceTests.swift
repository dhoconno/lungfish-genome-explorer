import CryptoKit
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

final class PluginPackStatusServiceTests: XCTestCase {
    func testSelectedInstallRepairsStalePrimalSchemeWithoutChangingUnhealthyPrimer3() async throws {
        let fixture = try await makeSelectedPrimerRuntimeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.sandbox) }
        let service = PluginPackStatusService(
            condaManager: fixture.manager,
            installAction: { _, environment, reinstall, _ in
                guard environment == "primalscheme3", reinstall else {
                    throw NSError(domain: "UnexpectedUnrelatedInstall", code: 1)
                }
                try FileManager.default.createDirectory(
                    at: fixture.primalEnvironment, withIntermediateDirectories: true)
            },
            pythonRuntimeInstallAction: { requirement, environment, _ in
                try Self.writeSelectedPrimerRuntime(
                    spec: XCTUnwrap(requirement.pythonRuntime), environment: environment)
            })
        let initial = await service.status(for: fixture.pack)
        XCTAssertEqual(initial.toolStatuses.map(\.isReady), [false, false])
        XCTAssertTrue(initial.toolStatuses[1].smokeTestFailure?.contains("3.3.0+lge.2") == true)

        try await service.install(
            pack: fixture.pack, requirementIDs: ["primalscheme3"], progress: nil)

        let status = await service.status(for: fixture.pack)
        XCTAssertEqual(status.pack.id, fixture.pack.id)
        XCTAssertEqual(status.pack.toolRequirements.map(\.id), ["primer3", "primalscheme3"])
        XCTAssertEqual(status.state, .needsInstall, "Selected recovery must not claim the whole pack is ready.")
        XCTAssertEqual(status.toolStatuses.map(\.isReady), [false, true])
        XCTAssertEqual(try String(contentsOf: fixture.primerSentinel, encoding: .utf8), "keep primer3")
        let receipt = try ManagedPythonRuntimeReceipt.load(from: fixture.receiptURL)
        XCTAssertTrue(receipt.validates(spec: fixture.currentSpec, environmentURL: fixture.primalEnvironment))

        // A second selected recovery must skip the now-ready runtime, even while
        // the other requirement remains unhealthy and would fail installation.
        let noInstallService = PluginPackStatusService(
            condaManager: fixture.manager,
            installAction: { _, _, _, _ in throw NSError(domain: "UnexpectedRepeatInstall", code: 2) })
        try await noInstallService.install(
            pack: fixture.pack, requirementIDs: ["primalscheme3"], progress: nil)
        let stillPartial = await noInstallService.status(for: fixture.pack)
        XCTAssertEqual(stillPartial.state, .needsInstall)
        XCTAssertEqual(stillPartial.toolStatuses.map(\.isReady), [false, true])
    }

    func testSelectedInstallVerificationFailureRestoresPreviousRuntime() async throws {
        let fixture = try await makeSelectedPrimerRuntimeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.sandbox) }
        let previousReceipt = try Data(contentsOf: fixture.receiptURL)
        let service = PluginPackStatusService(
            condaManager: fixture.manager,
            installAction: { _, environment, reinstall, _ in
                guard environment == "primalscheme3", reinstall else {
                    throw NSError(domain: "UnexpectedUnrelatedInstall", code: 1)
                }
                try FileManager.default.createDirectory(
                    at: fixture.primalEnvironment, withIntermediateDirectories: true)
            },
            pythonRuntimeInstallAction: { _, environment, _ in
                let python = environment.appendingPathComponent("bin/python")
                let executable = environment.appendingPathComponent("bin/primalscheme3")
                try FileManager.default.createDirectory(
                    at: python.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("#!/bin/sh\nexec /usr/bin/python3 \"$@\"\n".utf8).write(to: python)
                try Data("#!/bin/sh\necho 'PrimalScheme3-LGE version: invalid'\n".utf8)
                    .write(to: executable)
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o755], ofItemAtPath: python.path)
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o755], ofItemAtPath: executable.path)
            })

        do {
            try await service.install(
                pack: fixture.pack, requirementIDs: ["primalscheme3"], progress: nil)
            XCTFail("An unverified selected runtime must fail and restore its previous installation.")
        } catch let error as PluginPackStatusServiceError {
            guard case .verificationFailed(let requirementID, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(requirementID, "primalscheme3", "Unrelated Primer3 failure must not mask this failure.")
        }

        XCTAssertEqual(try Data(contentsOf: fixture.receiptURL), previousReceipt)
        XCTAssertEqual(try String(contentsOf: fixture.primerSentinel, encoding: .utf8), "keep primer3")
        let status = await service.status(for: fixture.pack)
        XCTAssertEqual(status.toolStatuses.map(\.isReady), [false, false])
    }

    func testCancellationDuringSelectedFinalVerificationRestoresPreviousRuntime() async throws {
        final class VerificationCancellation: @unchecked Sendable {
            private let lock = NSLock()
            private var armed = false
            private var enteredVerification = false

            func arm() { lock.withLock { armed = true } }
            func cancelOnVerificationEntry() {
                let shouldCancel = lock.withLock {
                    guard armed else { return false }
                    armed = false
                    enteredVerification = true
                    return true
                }
                if shouldCancel { withUnsafeCurrentTask { $0?.cancel() } }
            }
            var didEnterVerification: Bool { lock.withLock { enteredVerification } }
        }

        let fixture = try await makeSelectedPrimerRuntimeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.sandbox) }
        let previousReceipt = try Data(contentsOf: fixture.receiptURL)
        let cancellation = VerificationCancellation()
        let service = PluginPackStatusService(
            condaManager: fixture.manager,
            installAction: { _, environment, reinstall, _ in
                guard environment == "primalscheme3", reinstall else {
                    throw NSError(domain: "UnexpectedUnrelatedInstall", code: 1)
                }
                try FileManager.default.createDirectory(
                    at: fixture.primalEnvironment, withIntermediateDirectories: true)
            },
            pythonRuntimeInstallAction: { requirement, environment, _ in
                try Self.writeSelectedPrimerRuntime(
                    spec: XCTUnwrap(requirement.pythonRuntime), environment: environment)
                cancellation.arm()
            },
            storageAvailability: {
                // Storage is checked at entry to final readiness evaluation,
                // after the post-install cancellation checks have passed.
                cancellation.cancelOnVerificationEntry()
                return .available(.init(rootURL: fixture.sandbox))
            })
        let install = Task {
            try await service.install(pack: fixture.pack, requirementIDs: ["primalscheme3"], progress: nil)
        }

        do {
            try await install.value
            XCTFail("Cancellation during verification must not commit the replacement runtime.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }

        XCTAssertTrue(cancellation.didEnterVerification)
        XCTAssertEqual(try Data(contentsOf: fixture.receiptURL), previousReceipt)
        XCTAssertEqual(try String(contentsOf: fixture.primerSentinel, encoding: .utf8), "keep primer3")
        let status = await service.status(for: fixture.pack)
        XCTAssertEqual(status.toolStatuses.map(\.isReady), [false, false])
        let lease = try await CondaEnvironmentMutationLock.acquireCancellable(
            root: fixture.manager.rootPrefix, environment: "primalscheme3")
        lease.release()
    }

    func testSelectedInstallRejectsEmptyAndUnknownIDsBeforeMutation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("selected-invalid-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = CondaManager(
            rootPrefix: root, bundledMicromambaProvider: { nil }, bundledMicromambaVersionProvider: { nil })
        let pack = try XCTUnwrap(PluginPack.builtInPack(id: "pcr-primer-design"))
        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, _, _, _ in throw NSError(domain: "UnexpectedInvalidInstall", code: 1) })

        let selections: [Set<String>] = [[], ["missing"], ["primalscheme3", "missing"]]
        for ids in selections {
            do {
                try await service.install(pack: pack, requirementIDs: ids, progress: nil)
                XCTFail("Invalid selection must be rejected: \(ids)")
            } catch let error as PluginPackStatusServiceError {
                guard case .invalidRequirementSelection = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path),
                "Selection validation must precede locks, status caching, and installation.")
        }
    }

    func testProviderWithoutSelectedInstallSupportNeverFallsBackToWholePackInstall() async throws {
        actor LegacyProvider: PluginPackStatusProviding {
            var wholePackInstallCalls = 0
            func visibleStatuses() async -> [PluginPackStatus] { [] }
            func status(for pack: PluginPack) async -> PluginPackStatus {
                .init(pack: pack, state: .needsInstall, toolStatuses: [], failureMessage: nil)
            }
            func invalidateVisibleStatusesCache() async {}
            func install(pack: PluginPack, reinstall: Bool,
                         progress: (@Sendable (PluginPackInstallProgress) -> Void)?) async throws {
                wholePackInstallCalls += 1
            }
            func installCount() -> Int { wholePackInstallCalls }
        }
        let provider = LegacyProvider()
        let pack = try XCTUnwrap(PluginPack.builtInPack(id: "pcr-primer-design"))

        do {
            try await provider.install(pack: pack, requirementIDs: ["primalscheme3"], progress: nil)
            XCTFail("A provider without selected-install support must reject the request.")
        } catch let error as PluginPackStatusServiceError {
            XCTAssertEqual(error, .selectedRequirementInstallUnsupported)
        }
        let count = await provider.installCount()
        XCTAssertEqual(count, 0)
    }

    func testPythonVersionCannotSatisfyMissingManagedDistributionReceipt() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("python-runtime-status-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: sandbox) }
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        let micromamba = try makeFakeMicromamba(at: sandbox.appendingPathComponent("micromamba"), version: "2.0.5-0")
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" })
        _ = try await manager.ensureMicromamba()
        let environment = await manager.environmentURL(named: "primalscheme3")
        let bin = environment.appendingPathComponent("bin", isDirectory: true)
        let metadata = environment.appendingPathComponent("conda-meta", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        let executable = bin.appendingPathComponent("primalscheme3")
        try Data("#!/bin/sh\necho 3.3.0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data(#"{"name":"python","version":"3.3.0","build":"fake","subdir":"osx-arm64"}"#.utf8)
            .write(to: metadata.appendingPathComponent("python.json"))
        let runtime = ManagedPythonRuntimeSpec(
            distributionName: "primalscheme3", version: "3.3.0", pythonABI: "cp312",
            platform: "osx-arm64", basePackageSpecs: ["conda-forge::python=3.12.11=build"],
            requirementsResource: "requirements.txt",
            requirementsSHA256: String(repeating: "a", count: 64))
        let requirement = PackToolRequirement(
            id: "primalscheme3", displayName: "PrimalScheme3", environment: "primalscheme3",
            installPackages: runtime.basePackageSpecs, executables: ["primalscheme3"],
            smokeTest: .command(arguments: ["--version"]), version: "3.3.0",
            pythonRuntime: runtime)
        let pack = PluginPack(
            id: "python-runtime-test", name: "Python runtime", description: "test",
            sfSymbol: "wrench", packages: ["primalscheme3"], category: "Tests",
            requirements: [requirement])

        let status = await PluginPackStatusService(condaManager: manager).status(for: pack)

        XCTAssertEqual(status.state, .needsInstall)
        XCTAssertTrue(status.toolStatuses[0].smokeTestFailure?.contains("receipt is missing") == true)
    }

    func testStatusForRequiredSetupPackDoesNotEvaluateActiveOptionalPackRequirements() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("required-status-excludes-optional-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        for requirement in PluginPack.requiredSetupPack.toolRequirements where requirement.managedDatabaseID == nil {
            let binDir = await manager.environmentURL(named: requirement.environment).appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            for executable in requirement.executables {
                try writeSmokeReadyExecutable(
                    for: requirement,
                    executable: executable,
                    at: binDir.appendingPathComponent(executable)
                )
            }
        }

        let optionalRequirement = try XCTUnwrap(
            PluginPack.activeOptionalPacks
                .flatMap(\.toolRequirements)
                .first { $0.managedDatabaseID == nil && $0.smokeTest != nil }
        )
        let optionalExecutable = try XCTUnwrap(
            optionalRequirement.smokeTest?.executable ?? optionalRequirement.executables.first
        )
        let optionalBinDir = await manager.environmentURL(named: optionalRequirement.environment)
            .appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: optionalBinDir, withIntermediateDirectories: true)
        let optionalSmokeLog = sandbox.appendingPathComponent("optional-smoke.log")
        let optionalScript = """
        #!/bin/sh
        printf 'smoke\\n' >> "\(optionalSmokeLog.path)"
        printf 'Usage\\n' >&2
        exit 0
        """
        let optionalExecutableURL = optionalBinDir.appendingPathComponent(optionalExecutable)
        try optionalScript.write(to: optionalExecutableURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: optionalExecutableURL.path)

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in true },
            cacheLifetime: 60
        )

        let status = await service.status(for: .requiredSetupPack)

        let requiredRequirementIDs = PluginPack.requiredSetupPack.toolRequirements.map(\.id)
        XCTAssertEqual(status.pack.id, PluginPack.requiredSetupPack.id)
        XCTAssertEqual(status.state, .ready)
        XCTAssertEqual(status.toolStatuses.map { $0.requirement.id }, requiredRequirementIDs)
        XCTAssertEqual(try smokeInvocationCount(at: optionalSmokeLog), 0)
    }

    func testStatusForVisiblePackDoesNotEvaluateUnrelatedVisiblePackRequirements() async throws {
        actor DatabaseRecorder {
            var callCount = 0

            func recordCall() {
                callCount += 1
            }

            func recordedCallCount() -> Int { callCount }
        }

        let recorder = DatabaseRecorder()
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in
                await recorder.recordCall()
                return false
            },
            cacheLifetime: 60
        )

        _ = await service.status(forPackID: "assembly")

        let callCount = await recorder.recordedCallCount()
        XCTAssertEqual(callCount, 0)
    }

    func testStatusForPackReusesPerPackCachedResultWithinTTL() async throws {
        actor DatabaseRecorder {
            var calls: [String] = []

            func recordCall(_ databaseID: String) {
                calls.append(databaseID)
            }

            func recordedCalls() -> [String] { calls }
        }

        let recorder = DatabaseRecorder()
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { databaseID in
                await recorder.recordCall(databaseID)
                return false
            },
            cacheLifetime: 60
        )

        _ = await service.status(for: .requiredSetupPack)
        _ = await service.status(for: .requiredSetupPack)

        let calls = await recorder.recordedCalls()
        XCTAssertEqual(calls.sorted(), ["deacon-panhuman", "deacon-ribokmers"], "each database check runs once; concurrent evaluation makes the order arbitrary")
    }

    func testVisibleStatusesReuseCachedResultWithinTTL() async throws {
        final class DatabaseGate: @unchecked Sendable {
            var callCount = 0
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Void, Never>?
            private var released = false

            func waitForRelease() async {
                let shouldWait = lock.withLock {
                    callCount += 1
                    return !released
                }
                guard shouldWait else {
                    return
                }
                await withCheckedContinuation { continuation in
                    lock.withLock {
                        self.continuation = continuation
                    }
                }
            }

            func release() {
                let continuation = lock.withLock {
                    self.released = true
                    let continuation = self.continuation
                    self.continuation = nil
                    return continuation
                }
                continuation?.resume()
            }

            func recordedCallCount() -> Int { lock.withLock { callCount } }

            /// Polls (rather than sleeping a fixed budget) until at least
            /// `target` calls have been recorded, or `timeout` elapses.
            /// A fixed `Task.sleep` here raced the actor's own scheduling
            /// under load (this suite runs alongside many other processes in
            /// the full gate), so this waits for the actual condition instead
            /// of a wall-clock guess.
            func waitUntilCallCount(atLeast target: Int, timeout: Duration = .seconds(5)) async -> Int {
                let deadline = ContinuousClock.now + timeout
                while recordedCallCount() < target, ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                return recordedCallCount()
            }
        }

        let gate = DatabaseGate()
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in
                await gate.waitForRelease()
                return false
            },
            cacheLifetime: 60
        )

        async let firstStatuses = service.visibleStatuses()

        let initialCallCount = await gate.waitUntilCallCount(atLeast: 1)
        XCTAssertEqual(initialCallCount, 1)

        gate.release()
        _ = await firstStatuses
        _ = await service.visibleStatuses()

        let finalCallCount = gate.recordedCallCount()
        XCTAssertEqual(finalCallCount, 2)
    }

    func testVisibleStatusesUsePersistedSnapshotAcrossServiceInstancesWithinTTL() async throws {
        actor DatabaseRecorder {
            var calls: [String] = []

            func recordCall(_ databaseID: String) {
                calls.append(databaseID)
            }

            func recordedCalls() -> [String] { calls }
        }

        let rootPrefix = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = CondaManager(
            rootPrefix: rootPrefix,
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let recorder = DatabaseRecorder()
        let firstService = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { databaseID in
                await recorder.recordCall(databaseID)
                return false
            },
            cacheLifetime: 60
        )

        _ = await firstService.visibleStatuses()

        let secondService = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in
                XCTFail("a snapshot within its TTL must be reused, not re-evaluated")
                return false
            },
            cacheLifetime: 60
        )

        _ = await secondService.visibleStatuses()

        let calls = await recorder.recordedCalls()
        XCTAssertEqual(calls.sorted(), ["deacon-panhuman", "deacon-ribokmers"], "each database check runs once; concurrent evaluation makes the order arbitrary")
    }

    /// A snapshot persisted by an older build carries that build's pack
    /// description. The Plugin Manager card must show the running build's
    /// description (one source: PluginPack.requiredSetupDescription), while
    /// still reusing the cached readiness.
    func testPersistedSnapshotFromOlderBuildShowsCurrentPackDescription() async throws {
        let rootPrefix = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: rootPrefix) }
        let manager = CondaManager(
            rootPrefix: rootPrefix,
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let firstService = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in false },
            cacheLifetime: 60
        )
        _ = await firstService.visibleStatuses()
        _ = await firstService.status(for: .requiredSetupPack)

        let snapshotURL = rootPrefix
            .appendingPathComponent("cache", isDirectory: true)
            .appendingPathComponent("plugin-pack-statuses.json")
        let staleDescription = "Needed before you can create or open a project."
        let current = PluginPack.requiredSetupDescription
        let persisted = try String(contentsOf: snapshotURL, encoding: .utf8)
        XCTAssertTrue(persisted.contains(current))
        try persisted.replacingOccurrences(of: current, with: staleDescription)
            .write(to: snapshotURL, atomically: true, encoding: .utf8)

        let secondService = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in
                XCTFail("a matching snapshot must be reused, not re-evaluated")
                return false
            },
            cacheLifetime: 60
        )
        let visible = await secondService.visibleStatuses()
        let requiredCard = try XCTUnwrap(visible.first(where: { $0.pack.isRequiredBeforeLaunch }))
        XCTAssertEqual(requiredCard.pack.description, PluginPack.requiredSetupDescription)
        XCTAssertEqual(requiredCard.pack.description, PluginPack.requiredSetupPack.description)

        let direct = await secondService.status(for: .requiredSetupPack)
        XCTAssertEqual(direct.pack.description, PluginPack.requiredSetupDescription)
        XCTAssertFalse(visible.contains { $0.pack.description == staleDescription })
    }

    func testStatusForPackEvaluatesToolRequirementsConcurrentlyWithOrderPreservingResults() async throws {
        actor DelayRecorder {
            var callOrder: [String] = []
            var overlapped: Set<String> = []

            func recordStart(_ databaseID: String) {
                callOrder.append(databaseID)
            }

            func recordOverlap(_ databaseID: String) {
                overlapped.insert(databaseID)
            }

            func recordedCallOrder() -> [String] { callOrder }
        }

        let recorder = DelayRecorder()
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        // Three stub tool requirements with staggered artificial delays, so they
        // finish out of requirement order. A serial await-per-tool loop would
        // start "medium" only after "slow" finishes. A concurrent (bounded
        // TaskGroup) implementation starts all three together, so each check
        // sees the other two start before it sleeps.
        let pack = PluginPack(
            id: "concurrency-parity",
            name: "Concurrency Parity",
            description: "Test pack",
            sfSymbol: "wrench",
            packages: [],
            category: "Tests",
            requirements: [
                .managedDatabase("slow-db", displayName: "Slow DB"),
                .managedDatabase("medium-db", displayName: "Medium DB"),
                .managedDatabase("fast-db", displayName: "Fast DB"),
            ]
        )

        let delaysMilliseconds: [String: UInt64] = [
            "slow-db": 300,
            "medium-db": 150,
            "fast-db": 20,
        ]
        let installedStatus: [String: Bool] = [
            "slow-db": true,
            "medium-db": false,
            "fast-db": true,
        ]

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { databaseID in
                await recorder.recordStart(databaseID)
                // A serial loop never starts the next check while this one
                // waits, so the wait times out and the check is not recorded
                // as overlapping. The 30 s timeout leaves room for the parallel
                // unit tier and returns as soon as all three have started.
                let allStarted = await waitUntil(timeout: .seconds(30)) {
                    await recorder.recordedCallOrder().count >= 3
                }
                if allStarted { await recorder.recordOverlap(databaseID) }
                if let delay = delaysMilliseconds[databaseID] {
                    try? await Task.sleep(for: .milliseconds(delay))
                }
                return installedStatus[databaseID] ?? false
            },
            cacheLifetime: 60
        )

        let status = await service.status(for: pack)

        // Order-preserving: results must come back in requirement order regardless
        // of which subprocess/check finished first.
        XCTAssertEqual(status.toolStatuses.map(\.requirement.id), ["slow-db", "medium-db", "fast-db"])
        XCTAssertEqual(status.toolStatuses.map(\.environmentExists), [true, false, true])
        XCTAssertEqual(
            status.toolStatuses.map(\.smokeTestFailure),
            [nil, "Medium DB is not installed", nil]
        )
        XCTAssertEqual(status.state, .needsInstall)

        // Concurrency evidence: every check was running while the others
        // started, with no wall-clock bound that load could break.
        let overlapped = await recorder.overlapped
        XCTAssertEqual(overlapped, Set(delaysMilliseconds.keys))

        // All three checks must have been started before any had a chance to
        // naturally complete serially, i.e. they were dispatched concurrently.
        let callOrder = await recorder.recordedCallOrder()
        XCTAssertEqual(Set(callOrder), Set(delaysMilliseconds.keys))
    }

    func testVisibleStatusesRetryTransientSmokeFailuresBeforeSurfacingReinstall() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-visible-smoke-failure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let transientFailureMarker = sandbox.appendingPathComponent("snakemake-smoke-failed")
        for requirement in PluginPack.requiredSetupPack.toolRequirements where requirement.managedDatabaseID == nil {
            let binDir = await manager.environmentURL(named: requirement.environment).appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            for executable in requirement.executables {
                let path = binDir.appendingPathComponent(executable)
                if requirement.environment == "snakemake", executable == "snakemake" {
                    try writeTransientSmokeFailureExecutable(
                        at: path,
                        marker: transientFailureMarker,
                        requiredOutputSubstring: "usage:"
                    )
                } else {
                    try writeSmokeReadyExecutable(
                        for: requirement,
                        executable: executable,
                        at: path
                    )
                }
            }
        }

        let firstService = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in true },
            cacheLifetime: 60
        )
        let firstStatuses = await firstService.visibleStatuses()
        let firstRequiredSetup = try XCTUnwrap(firstStatuses.first(where: { $0.pack.id == PluginPack.requiredSetupPack.id }))
        XCTAssertEqual(firstRequiredSetup.state, .ready)
        XCTAssertNil(
            firstRequiredSetup.toolStatuses.first(where: { $0.requirement.environment == "snakemake" })?.smokeTestFailure
        )

        let secondService = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in true },
            cacheLifetime: 60
        )
        let secondStatuses = await secondService.visibleStatuses()
        let secondRequiredSetup = try XCTUnwrap(secondStatuses.first(where: { $0.pack.id == PluginPack.requiredSetupPack.id }))

        XCTAssertEqual(secondRequiredSetup.state, .ready)
        XCTAssertNil(
            secondRequiredSetup.toolStatuses.first(where: { $0.requirement.environment == "snakemake" })?.smokeTestFailure
        )
    }

    func testStatusMarksVersionDriftAsNeedsReinstall() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-version-drift-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        // Mirror the shipped pin so the drift check exercises the production spec, not a
        // hand-written one: install the manifest's minimap2, then plant an older conda-meta.
        let minimap2Spec = try XCTUnwrap(ManagedToolLock.bundled.packTool(packID: "read-mapping", id: "minimap2"))
        let installedVersion = try XCTUnwrap(previousVersion(of: minimap2Spec.version))
        let requirement = PackToolRequirement(
            id: "minimap2",
            displayName: "minimap2",
            environment: "minimap2",
            installPackages: [try XCTUnwrap(minimap2Spec.packageSpec)],
            executables: ["minimap2"],
            smokeTest: .command(arguments: ["--version"], timeoutSeconds: 10),
            version: minimap2Spec.version
        )
        let envURL = await manager.environmentURL(named: requirement.environment)
        let binURL = envURL.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binURL, withIntermediateDirectories: true)
        try writeSmokeReadyExecutable(
            for: requirement,
            executable: "minimap2",
            at: binURL.appendingPathComponent("minimap2")
        )
        try writeCondaMetaPackage(
            envURL: envURL,
            name: "minimap2",
            version: installedVersion,
            subdir: "osx-arm64"
        )

        let pack = PluginPack(
            id: "mapping-version-drift",
            name: "Mapping Version Drift",
            description: "Test pack",
            sfSymbol: "wrench",
            packages: [],
            category: "Tests",
            requirements: [requirement]
        )
        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in true }
        )

        let status = await service.status(for: pack)

        XCTAssertEqual(status.state, .needsInstall)
        let toolStatus = try XCTUnwrap(status.toolStatuses.first)
        XCTAssertEqual(toolStatus.statusText, "Needs reinstall")
        XCTAssertEqual(
            toolStatus.smokeTestFailure,
            "minimap2 is version \(installedVersion), but Lungfish requires \(minimap2Spec.version). Reinstall this tool."
        )
    }

    func testStatusMarksBuildOnlyDriftAsNeedsReinstall() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-build-drift-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        // Same version as the manifest pin, but a different build string: the version
        // comparison alone would pass, so this exercises the build-aware CondaSpec check.
        let minimap2Spec = try XCTUnwrap(ManagedToolLock.bundled.packTool(packID: "read-mapping", id: "minimap2"))
        let parsedSpec = try XCTUnwrap(CondaSpec(spec: try XCTUnwrap(minimap2Spec.packageSpec)))
        let requiredBuild = try XCTUnwrap(parsedSpec.build)
        let installedBuild = "\(requiredBuild)_stale"
        let requirement = PackToolRequirement(
            id: "minimap2",
            displayName: "minimap2",
            environment: "minimap2",
            installPackages: [try XCTUnwrap(minimap2Spec.packageSpec)],
            executables: ["minimap2"],
            smokeTest: .command(arguments: ["--version"], timeoutSeconds: 10),
            version: minimap2Spec.version
        )
        let envURL = await manager.environmentURL(named: requirement.environment)
        let binURL = envURL.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binURL, withIntermediateDirectories: true)
        try writeSmokeReadyExecutable(
            for: requirement,
            executable: "minimap2",
            at: binURL.appendingPathComponent("minimap2")
        )
        try writeCondaMetaPackage(
            envURL: envURL,
            name: "minimap2",
            version: minimap2Spec.version,
            subdir: "osx-arm64",
            build: installedBuild
        )

        let pack = PluginPack(
            id: "mapping-build-drift",
            name: "Mapping Build Drift",
            description: "Test pack",
            sfSymbol: "wrench",
            packages: [],
            category: "Tests",
            requirements: [requirement]
        )
        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in true }
        )

        let status = await service.status(for: pack)

        XCTAssertEqual(status.state, .needsInstall)
        let toolStatus = try XCTUnwrap(status.toolStatuses.first)
        XCTAssertEqual(toolStatus.statusText, "Needs reinstall")
        XCTAssertEqual(
            toolStatus.smokeTestFailure,
            "minimap2 is build \(installedBuild), but Lungfish requires \(requiredBuild). Reinstall this tool."
        )
    }

    func testVisibleStatusesAreInvalidatedAfterExplicitCacheClear() async throws {
        actor DatabaseRecorder {
            var calls: [String] = []

            func recordCall(_ databaseID: String) {
                calls.append(databaseID)
            }

            func recordedCalls() -> [String] { calls }
        }

        let recorder = DatabaseRecorder()
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { databaseID in
                await recorder.recordCall(databaseID)
                return false
            },
            cacheLifetime: 60
        )

        _ = await service.visibleStatuses()
        _ = await service.visibleStatuses()
        await service.invalidateVisibleStatusesCache()
        _ = await service.visibleStatuses()

        let calls = await recorder.recordedCalls()
        XCTAssertEqual(calls, [
            "deacon-panhuman",
            "deacon-ribokmers",
            "deacon-panhuman",
            "deacon-ribokmers",
        ])
    }

    func testVisibleStatusesShareInFlightRefreshWork() async throws {
        final class DatabaseGate: @unchecked Sendable {
            var callCount = 0
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Void, Never>?
            private var released = false

            func waitForRelease() async {
                let shouldWait = lock.withLock {
                    callCount += 1
                    return !released
                }
                guard shouldWait else {
                    return
                }
                await withCheckedContinuation { continuation in
                    lock.withLock {
                        self.continuation = continuation
                    }
                }
            }

            func release() {
                let continuation = lock.withLock {
                    self.released = true
                    let continuation = self.continuation
                    self.continuation = nil
                    return continuation
                }
                continuation?.resume()
            }

            func recordedCallCount() -> Int { lock.withLock { callCount } }

            /// Polls (rather than sleeping a fixed budget) until at least
            /// `target` calls have been recorded, or `timeout` elapses.
            /// A fixed `Task.sleep` here raced the actor's own scheduling
            /// under load (this suite runs alongside many other processes in
            /// the full gate), so this waits for the actual condition instead
            /// of a wall-clock guess.
            func waitUntilCallCount(atLeast target: Int, timeout: Duration = .seconds(5)) async -> Int {
                let deadline = ContinuousClock.now + timeout
                while recordedCallCount() < target, ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                return recordedCallCount()
            }
        }

        let gate = DatabaseGate()
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in
                await gate.waitForRelease()
                return false
            },
            cacheLifetime: 60
        )

        async let firstStatuses = service.visibleStatuses()
        async let secondStatuses = service.visibleStatuses()

        let initialCallCount = await gate.waitUntilCallCount(atLeast: 1)
        XCTAssertEqual(initialCallCount, 1)

        gate.release()
        _ = await firstStatuses
        _ = await secondStatuses

        let finalCallCount = gate.recordedCallCount()
        XCTAssertEqual(finalCallCount, 2)
    }

    func testStatusForPackUsesPersistedSnapshotAcrossServiceInstancesWithinTTL() async throws {
        actor DatabaseRecorder {
            var calls: [String] = []

            func recordCall(_ databaseID: String) {
                calls.append(databaseID)
            }

            func recordedCalls() -> [String] { calls }
        }

        let rootPrefix = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = CondaManager(
            rootPrefix: rootPrefix,
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let recorder = DatabaseRecorder()
        let firstService = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { databaseID in
                await recorder.recordCall(databaseID)
                return false
            },
            cacheLifetime: 60
        )

        _ = await firstService.status(for: .requiredSetupPack)

        let secondService = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in
                XCTFail("a snapshot within its TTL must be reused, not re-evaluated")
                return false
            },
            cacheLifetime: 60
        )

        _ = await secondService.status(for: .requiredSetupPack)

        let calls = await recorder.recordedCalls()
        XCTAssertEqual(calls.sorted(), ["deacon-panhuman", "deacon-ribokmers"], "each database check runs once; concurrent evaluation makes the order arbitrary")
    }

    func testStatusForPackUsesPersistedSnapshotBeyondTTLWhenFingerprintUnchanged() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-fingerprint-stable-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let toolLogURL = sandbox.appendingPathComponent("smoke.log")
        let pack = try await makeSmokeCountingPack(
            manager: manager,
            toolID: "fingerprint-stable",
            toolLogURL: toolLogURL
        )

        let firstService = PluginPackStatusService(
            condaManager: manager,
            cacheLifetime: 0
        )
        _ = await firstService.status(for: pack)
        XCTAssertEqual(try smokeInvocationCount(at: toolLogURL), 1)

        let secondService = PluginPackStatusService(
            condaManager: manager,
            cacheLifetime: 0
        )
        _ = await secondService.status(for: pack)
        try? await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(try smokeInvocationCount(at: toolLogURL), 1)
    }

    func testStatusForPackRefreshesPersistedSnapshotWhenFingerprintChanges() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-fingerprint-change-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let toolLogURL = sandbox.appendingPathComponent("smoke.log")
        let pack = try await makeSmokeCountingPack(
            manager: manager,
            toolID: "fingerprint-change",
            toolLogURL: toolLogURL
        )

        let firstService = PluginPackStatusService(
            condaManager: manager,
            cacheLifetime: 0
        )
        _ = await firstService.status(for: pack)
        XCTAssertEqual(try smokeInvocationCount(at: toolLogURL), 1)

        let executableURL = await manager.environmentURL(named: "fingerprint-change")
            .appendingPathComponent("bin/fingerprint-change")
        let updatedScript = """
        #!/bin/sh
        printf 'smoke\\n' >> "\(toolLogURL.path)"
        if [ "$1" = "--help" ]; then
            printf 'usage: fingerprint-change v2\\n'
        fi
        exit 0
        """
        try updatedScript.write(to: executableURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)

        let secondService = PluginPackStatusService(
            condaManager: manager,
            cacheLifetime: 0
        )
        _ = await secondService.status(for: pack)
        try? await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(try smokeInvocationCount(at: toolLogURL), 2)
    }

    func testStatusForPackRefreshesFreshPersistedSnapshotWhenFingerprintChanges() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-fingerprint-fresh-change-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let toolLogURL = sandbox.appendingPathComponent("smoke.log")
        let pack = try await makeSmokeCountingPack(
            manager: manager,
            toolID: "fingerprint-fresh-change",
            toolLogURL: toolLogURL
        )

        let firstService = PluginPackStatusService(
            condaManager: manager,
            cacheLifetime: 60
        )
        let readyStatus = await firstService.status(for: pack)
        XCTAssertEqual(readyStatus.state, .ready)
        XCTAssertEqual(try smokeInvocationCount(at: toolLogURL), 1)

        let executableURL = await manager.environmentURL(named: "fingerprint-fresh-change")
            .appendingPathComponent("bin/fingerprint-fresh-change")
        try FileManager.default.removeItem(at: executableURL)

        let secondService = PluginPackStatusService(
            condaManager: manager,
            cacheLifetime: 60
        )
        let refreshedStatus = await secondService.status(for: pack)

        XCTAssertEqual(refreshedStatus.state, .needsInstall)
    }

    func testRequiredPackNeedsInstallWhenBBToolsExecutablesAreMissing() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-status-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let nextflowBin = await manager.environmentURL(named: "nextflow").appendingPathComponent("bin/nextflow")
        let snakemakeBin = await manager.environmentURL(named: "snakemake").appendingPathComponent("bin/snakemake")
        try FileManager.default.createDirectory(at: nextflowBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: snakemakeBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: nextflowBin.path, contents: Data("#!/bin/sh\n".utf8))
        FileManager.default.createFile(atPath: snakemakeBin.path, contents: Data("#!/bin/sh\n".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: nextflowBin.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: snakemakeBin.path)

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in true }
        )
        let status = await service.status(for: .requiredSetupPack)

        XCTAssertEqual(status.pack.id, "lungfish-tools")
        XCTAssertEqual(status.state, .needsInstall)
        XCTAssertEqual(status.toolStatuses.first(where: { $0.requirement.environment == "bbtools" })?.isReady, false)
        XCTAssertEqual(status.toolStatuses.first(where: { $0.requirement.environment == "fastp" })?.isReady, false)
    }

    func testRequiredPackReadyWhenAllCoreExecutablesExist() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-status-ready-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        for requirement in PluginPack.requiredSetupPack.toolRequirements {
            let binDir = await manager.environmentURL(named: requirement.environment).appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            for executable in requirement.executables {
                let path = binDir.appendingPathComponent(executable)
                try writeSmokeReadyExecutable(
                    for: requirement,
                    executable: executable,
                    at: path
                )
            }
        }

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in true }
        )
        let status = await service.status(for: .requiredSetupPack)

        XCTAssertEqual(status.state, .ready)
        XCTAssertTrue(status.toolStatuses.allSatisfy(\.isReady))
    }

    func testRequiredPackAcceptsBBToolsJavaUnderLibJvmBin() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-status-bbtools-java-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        for requirement in PluginPack.requiredSetupPack.toolRequirements {
            let binDir = await manager.environmentURL(named: requirement.environment).appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            for executable in requirement.executables where executable != "java" {
                let path = binDir.appendingPathComponent(executable)
                try writeSmokeReadyExecutable(
                    for: requirement,
                    executable: executable,
                    at: path
                )
            }
        }

        let javaPath = await manager.environmentURL(named: "bbtools")
            .appendingPathComponent("lib/jvm/bin/java")
        try FileManager.default.createDirectory(
            at: javaPath.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: javaPath.path, contents: Data("#!/bin/sh\n".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: javaPath.path)

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in true }
        )
        let status = await service.status(for: .requiredSetupPack)

        XCTAssertEqual(status.state, .ready)
        XCTAssertTrue(status.toolStatuses.allSatisfy(\.isReady))
    }

    func testRequiredPackNeedsInstallWhenBBToolsSmokeCheckFails() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-status-bbtools-smoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        for requirement in PluginPack.requiredSetupPack.toolRequirements {
            let binDir = await manager.environmentURL(named: requirement.environment).appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            for executable in requirement.executables {
                let path = binDir.appendingPathComponent(executable)
                try writeSmokeReadyExecutable(
                    for: requirement,
                    executable: executable,
                    at: path,
                    forceFailure: requirement.environment == "bbtools" && executable == "reformat.sh"
                )
            }
        }

        let service = PluginPackStatusService(condaManager: manager)
        let status = await service.status(for: .requiredSetupPack)

        XCTAssertEqual(status.state, .needsInstall)
        XCTAssertEqual(status.toolStatuses.first(where: { $0.requirement.environment == "bbtools" })?.isReady, false)
    }

    func testMetagenomicsPackAcceptsEsVirituExecutableName() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-status-metagenomics-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "metagenomics" }))
        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        for requirement in pack.toolRequirements {
            for executable in requirement.executables {
                let executableURL = await manager.environmentURL(named: requirement.environment)
                    .appendingPathComponent("bin/\(executable)")
                try FileManager.default.createDirectory(
                    at: executableURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try writeSmokeReadyExecutable(for: requirement, executable: executable, at: executableURL)
            }
        }
        let brackenRequirement = try XCTUnwrap(pack.toolRequirements.first(where: { $0.environment == "bracken" }))
        try await writeManagedBrackenOverlayRecord(for: brackenRequirement, manager: manager)

        let service = PluginPackStatusService(condaManager: manager)
        let status = await service.status(for: pack)

        XCTAssertEqual(status.state, .ready)
        XCTAssertTrue(status.toolStatuses.allSatisfy(\.isReady))
    }

    func testManagedBrackenReadinessRunsAllInstalledRuntimeProbes() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-status-bracken-probes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let requirement = try XCTUnwrap(
            PluginPack.activeOptionalPacks
                .flatMap(\.toolRequirements)
                .first { $0.id == "bracken" }
        )
        let pack = PluginPack(
            id: "bracken-runtime-probes",
            name: "Bracken Runtime Probes",
            description: "Bracken must pass each managed runtime probe.",
            sfSymbol: "wrench",
            packages: [],
            category: "Tests",
            requirements: [requirement]
        )
        let environmentURL = await manager.environmentURL(named: requirement.environment)
        let probeLog = sandbox.appendingPathComponent("bracken-probes.log")
        for (relativePath, label) in [
            ("bin/bracken", "bracken"),
            ("bin/bracken-build", "bracken-build"),
            ("bin/src/kmer2read_distr", "kmer2read_distr"),
        ] {
            let executable = environmentURL.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: executable.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let script = "#!/bin/sh\nprintf '%s %s\\n' '\(label)' \"$1\" >> '\(probeLog.path)'\nexit 0\n"
            try script.write(to: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: executable.path
            )
        }
        try await writeManagedBrackenOverlayRecord(for: requirement, manager: manager)

        let status = await PluginPackStatusService(condaManager: manager).status(for: pack)

        XCTAssertEqual(status.state, .ready)
        let probes = (try? String(contentsOf: probeLog, encoding: .utf8)) ?? ""
        XCTAssertTrue(probes.contains("bracken --help"))
        XCTAssertTrue(probes.contains("bracken-build -v"))
        XCTAssertTrue(probes.contains("kmer2read_distr --help"))
    }

    func testConcurrentBrackenMutationsSerializeOverlayAndFinalReadiness() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-install-mutation-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let requirement = try XCTUnwrap(
            PluginPack.activeOptionalPacks
                .flatMap(\.toolRequirements)
                .first { $0.id == "bracken" }
        )
        let finalReadinessRequirement = PackToolRequirement.managedDatabase(
            "bracken-mutation-lock-final-readiness",
            displayName: "Final readiness gate"
        )
        let pack = PluginPack(
            id: "bracken-mutation-lock",
            name: "Bracken Mutation Lock",
            description: "Concurrent Bracken installs must be serialized.",
            sfSymbol: "lock",
            packages: [],
            category: "Tests",
            requirements: [requirement, finalReadinessRequirement]
        )
        let environmentURL = await manager.environmentURL(named: requirement.environment)
        for (relativePath, executable) in [
            ("bin/bracken", "bracken"),
            ("bin/bracken-build", "bracken-build"),
            ("bin/src/kmer2read_distr", "kmer2read_distr"),
        ] {
            let url = environmentURL.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try "#!/bin/sh\nprintf '%s\\n' '\(executable)'\nexit 0\n".write(
                to: url,
                atomically: true,
                encoding: .utf8
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try await writeManagedBrackenOverlayRecord(for: requirement, manager: manager)

        let templateURL = sandbox.appendingPathComponent("bracken-template", isDirectory: true)
        try FileManager.default.copyItem(at: environmentURL, to: templateURL)
        try FileManager.default.removeItem(at: environmentURL)

        let gate = BrackenMutationGate()
        let installAction: PluginPackStatusService.InstallAction = { _, environment, _, _ in
            let targetURL = await manager.environmentURL(named: environment)
            try? FileManager.default.removeItem(at: targetURL)
            try FileManager.default.copyItem(at: templateURL, to: targetURL)
        }
        let firstService = PluginPackStatusService(
            condaManager: manager,
            installAction: installAction,
            databaseInstalledCheck: { _ in
                await gate.waitAtFirstFinalReadinessIfNeeded()
                return true
            },
            sourceOverlayInstallAction: { _, _, _ in
                await gate.firstOverlayEnteredAndWaitForRelease()
                await gate.markFirstOverlayPublicationComplete()
            },
            cacheLifetime: 0
        )
        let secondService = PluginPackStatusService(
            condaManager: manager,
            installAction: installAction,
            databaseInstalledCheck: { _ in true },
            sourceOverlayInstallAction: { _, _, _ in
                await gate.recordSecondOverlayEntry()
            },
            cacheLifetime: 0
        )

        let firstInstall = Task.detached {
            try? await firstService.install(pack: pack, reinstall: true, progress: nil)
        }
        await gate.waitUntilFirstOverlayEntered()
        await gate.releaseFirstOverlay()
        await gate.waitUntilFirstFinalReadinessEntered()

        let secondInstall = Task.detached {
            try? await secondService.install(pack: pack, reinstall: true, progress: nil)
        }
        try await Task.sleep(for: .milliseconds(150))
        let secondEnteredOverlay = await gate.didSecondOverlayEnter()
        XCTAssertFalse(
            secondEnteredOverlay,
            "The second mutation must not enter source-overlay publication while the first transaction is in final readiness."
        )

        await gate.releaseFirstFinalReadiness()
        await firstInstall.value
        await secondInstall.value
    }

    func testPublicCondaReinstallCannotEnterWhilePackOverlayTransactionIsHeld() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-direct-reinstall-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let requirement = try XCTUnwrap(
            PluginPack.activeOptionalPacks
                .flatMap(\.toolRequirements)
                .first { $0.id == "bracken" }
        )
        let pack = PluginPack(
            id: "bracken-direct-reinstall-lock",
            name: "Bracken Direct Reinstall Lock",
            description: "Direct conda reinstalls must wait for a pack transaction.",
            sfSymbol: "lock",
            packages: [],
            category: "Tests",
            requirements: [requirement]
        )
        let environmentURL = await manager.environmentURL(named: requirement.environment)
        for relativePath in ["bin/bracken", "bin/bracken-build", "bin/src/kmer2read_distr"] {
            let executable = environmentURL.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: executable.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try "#!/bin/sh\nexit 0\n".write(to: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        }
        try await writeManagedBrackenOverlayRecord(for: requirement, manager: manager)

        let templateURL = sandbox.appendingPathComponent("bracken-template", isDirectory: true)
        try FileManager.default.copyItem(at: environmentURL, to: templateURL)
        try FileManager.default.removeItem(at: environmentURL)

        let gate = BrackenMutationGate()
        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, environment, _, _ in
                let target = await manager.environmentURL(named: environment)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.copyItem(at: templateURL, to: target)
            },
            sourceOverlayInstallAction: { _, _, _ in
                await gate.firstOverlayEnteredAndWaitForRelease()
            },
            cacheLifetime: 0
        )

        let packInstall = Task.detached {
            try? await service.install(pack: pack, reinstall: true, progress: nil)
        }
        await gate.waitUntilFirstOverlayEntered()

        let directReinstall = Task.detached {
            try? await manager.reinstall(
                packages: ["race-package"],
                environment: requirement.environment,
                progress: nil
            )
        }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(
            FileManager.default.isExecutableFile(
                atPath: environmentURL.appendingPathComponent("bin/bracken-build").path
            ),
            "A public CondaManager reinstall must not remove the pack environment before source-overlay publication finishes."
        )

        await gate.releaseFirstOverlay()
        await packInstall.value
        await directReinstall.value
    }

    func testOfflineImportCannotOverwriteEnvironmentWhilePackOverlayTransactionIsHeld() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-offline-import-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let requirement = try XCTUnwrap(
            PluginPack.activeOptionalPacks
                .flatMap(\.toolRequirements)
                .first { $0.id == "bracken" }
        )
        let pack = PluginPack(
            id: "bracken-offline-import-lock",
            name: "Bracken Offline Import Lock",
            description: "Offline imports must wait for a pack transaction.",
            sfSymbol: "lock",
            packages: [],
            category: "Tests",
            requirements: [requirement]
        )
        let environmentURL = await manager.environmentURL(named: requirement.environment)
        for relativePath in ["bin/bracken", "bin/bracken-build", "bin/src/kmer2read_distr"] {
            let executable = environmentURL.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: executable.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try "#!/bin/sh\nexit 0\n".write(to: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        }
        try await writeManagedBrackenOverlayRecord(for: requirement, manager: manager)

        let templateURL = sandbox.appendingPathComponent("bracken-template", isDirectory: true)
        try FileManager.default.copyItem(at: environmentURL, to: templateURL)
        try FileManager.default.removeItem(at: environmentURL)

        let incomingCondaRoot = sandbox.appendingPathComponent("incoming-conda", isDirectory: true)
        let incomingEnvironment = incomingCondaRoot.appendingPathComponent("envs/bracken", isDirectory: true)
        try FileManager.default.createDirectory(at: incomingEnvironment, withIntermediateDirectories: true)
        try Data("incoming offline environment\n".utf8).write(
            to: incomingEnvironment.appendingPathComponent("incoming-payload")
        )
        let incomingPack = PluginPack(
            id: "incoming-bracken",
            name: "Incoming Bracken",
            description: "Offline import fixture",
            sfSymbol: "archivebox",
            packages: [],
            category: "Tests",
            requirements: [
                .init(
                    id: "incoming-bracken",
                    displayName: "Incoming Bracken",
                    environment: "bracken",
                    executables: ["incoming-payload"]
                ),
            ]
        )
        let exported = try await CondaOfflinePackService().exportPack(
            pack: incomingPack,
            condaRoot: incomingCondaRoot,
            outputDirectory: sandbox.appendingPathComponent("exports", isDirectory: true),
            commandLine: ["lungfish-cli", "conda", "offline-export", "--pack", incomingPack.id]
        )

        let gate = BrackenMutationGate()
        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, environment, _, _ in
                let target = await manager.environmentURL(named: environment)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.copyItem(at: templateURL, to: target)
            },
            sourceOverlayInstallAction: { _, _, _ in
                await gate.firstOverlayEnteredAndWaitForRelease()
            },
            cacheLifetime: 0
        )

        let packInstall = Task.detached {
            try? await service.install(pack: pack, reinstall: true, progress: nil)
        }
        await gate.waitUntilFirstOverlayEntered()

        let offlineImport = Task.detached {
            try? await CondaOfflinePackService().installPack(
                from: exported.packDirectory,
                condaRoot: manager.rootPrefix,
                overwrite: true,
                commandLine: ["lungfish-cli", "conda", "offline-install", exported.packDirectory.path]
            )
        }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(
            FileManager.default.isExecutableFile(
                atPath: environmentURL.appendingPathComponent("bin/bracken-build").path
            ),
            "An offline overwrite must not replace the pack environment before source-overlay publication finishes."
        )

        await gate.releaseFirstOverlay()
        await packInstall.value
        _ = await offlineImport.value
        XCTAssertTrue(FileManager.default.fileExists(atPath: environmentURL.appendingPathComponent("incoming-payload").path))
    }

    func testMetagenomicsPackRepairsManagedLaunchersBeforeSmokeChecks() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-status-metagenomics-repair-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "metagenomics" }))
        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        for requirement in pack.toolRequirements where requirement.environment != "bracken" {
            for executable in requirement.executables {
                let executableURL = await manager.environmentURL(named: requirement.environment)
                    .appendingPathComponent("bin/\(executable)")
                try FileManager.default.createDirectory(
                    at: executableURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try writeSmokeReadyExecutable(for: requirement, executable: executable, at: executableURL)
            }
        }

        let brackenBin = await manager.environmentURL(named: "bracken").appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: brackenBin, withIntermediateDirectories: true)
        try "#!/bin/sh\nexit 0\n".write(
            to: brackenBin.appendingPathComponent("python"),
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: brackenBin.appendingPathComponent("python").path
        )
        try "#!/usr/bin/env python\nprint('ok')\n".write(
            to: brackenBin.appendingPathComponent("est_abundance.py"),
            atomically: true,
            encoding: .utf8
        )
        let brackenRequirement = try XCTUnwrap(pack.toolRequirements.first(where: { $0.environment == "bracken" }))
        try writeSmokeReadyExecutable(
            for: brackenRequirement,
            executable: "bracken-build",
            at: brackenBin.appendingPathComponent("bracken-build")
        )
        await manager.repairManagedLaunchers(environment: "bracken")
        try await writeManagedBrackenOverlayRecord(for: brackenRequirement, manager: manager)

        let service = PluginPackStatusService(condaManager: manager)
        let status = await service.status(for: pack)

        XCTAssertEqual(status.state, .ready)
        XCTAssertTrue(status.toolStatuses.allSatisfy(\.isReady))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: brackenBin.appendingPathComponent("bracken").path))
    }

    func testRequiredPackNeedsInstallWhenMicromambaBootstrapIsMissingOrNotExecutable() async throws {
        for bootstrapMode in ["missing", "not-executable"] {
            let sandbox = FileManager.default.temporaryDirectory
                .appendingPathComponent("pack-status-bootstrap-\(bootstrapMode)-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: sandbox) }

            let manager = CondaManager(
                rootPrefix: sandbox.appendingPathComponent("conda"),
                bundledMicromambaProvider: { nil },
                bundledMicromambaVersionProvider: { nil }
            )

            for requirement in PluginPack.requiredSetupPack.toolRequirements {
                let binDir = await manager.environmentURL(named: requirement.environment).appendingPathComponent("bin")
                try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
                for executable in requirement.executables {
                    let path = binDir.appendingPathComponent(executable)
                    FileManager.default.createFile(atPath: path.path, contents: Data("#!/bin/sh\n".utf8))
                    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
                }
            }

            let micromambaPath = await manager.micromambaPath
            switch bootstrapMode {
            case "missing":
                break
            case "not-executable":
                try FileManager.default.createDirectory(
                    at: micromambaPath.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                FileManager.default.createFile(atPath: micromambaPath.path, contents: Data("#!/bin/sh\n".utf8))
                try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: micromambaPath.path)
            default:
                XCTFail("Unexpected bootstrap mode: \(bootstrapMode)")
            }

            let service = PluginPackStatusService(
                condaManager: manager,
                databaseInstalledCheck: { _ in true }
            )
            let status = await service.status(for: .requiredSetupPack)

            XCTAssertEqual(status.state, .needsInstall, "Bootstrap mode \(bootstrapMode) should require install")
            XCTAssertTrue(status.toolStatuses.allSatisfy(\.isReady))
        }
    }

    func testVisibleStatusesReturnStorageUnavailableWhenConfiguredRootIsMissing() async throws {
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            databaseInstalledCheck: { _ in true },
            storageAvailability: {
                .unavailable(URL(fileURLWithPath: "/Volumes/LungfishSSD", isDirectory: true))
            }
        )

        let statuses = await service.visibleStatuses()
        guard let requiredSetup = statuses.first(where: { $0.pack.id == PluginPack.requiredSetupPack.id }) else {
            return XCTFail("Expected required setup pack status")
        }

        XCTAssertEqual(requiredSetup.state, .failed)
        XCTAssertEqual(requiredSetup.failureMessage, "Storage location unavailable")
    }

    func testInstallPackFailsFastWhenStorageIsUnavailable() async throws {
        actor CallRecorder {
            var installCalls = 0
            var databaseCalls = 0

            func recordInstall() {
                installCalls += 1
            }

            func recordDatabase() {
                databaseCalls += 1
            }

            func snapshot() -> (Int, Int) {
                (installCalls, databaseCalls)
            }
        }

        let recorder = CallRecorder()
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let unavailableRoot = URL(fileURLWithPath: "/Volumes/LungfishSSD", isDirectory: true)
        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, _, _, _ in
                await recorder.recordInstall()
            },
            databaseInstallAction: { _, _, _ in
                await recorder.recordDatabase()
                return URL(fileURLWithPath: "/tmp/db")
            },
            storageAvailability: {
                .unavailable(unavailableRoot)
            }
        )

        do {
            try await service.install(pack: .requiredSetupPack, reinstall: false, progress: nil)
            XCTFail("Expected install to fail for unavailable storage")
        } catch let error as PluginPackStatusServiceError {
            guard case .storageUnavailable(let root) = error else {
                return XCTFail("Unexpected service error: \(error)")
            }
            XCTAssertEqual(root.standardizedFileURL, unavailableRoot.standardizedFileURL)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let snapshot = await recorder.snapshot()
        XCTAssertEqual(snapshot.0, 0)
        XCTAssertEqual(snapshot.1, 0)
    }

    func testInstallFailureRollsBackNewlyCreatedEnvironmentsAndRefreshesStatus() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-install-failure-rollback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let firstRequirement = PackToolRequirement(
            id: "rollback-first",
            displayName: "Rollback First",
            environment: "rollback-first",
            installPackages: ["rollback-first"],
            executables: ["rollback-first"]
        )
        let secondRequirement = PackToolRequirement(
            id: "rollback-second",
            displayName: "Rollback Second",
            environment: "rollback-second",
            installPackages: ["rollback-second"],
            executables: ["rollback-second"]
        )
        let pack = PluginPack(
            id: "rollback-pack",
            name: "Rollback Pack",
            description: "Test pack for partial install rollback",
            sfSymbol: "wrench.and.screwdriver",
            packages: [],
            category: "Testing",
            requirements: [firstRequirement, secondRequirement]
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, environment, _, _ in
                if environment == firstRequirement.environment {
                    let binDir = await manager.environmentURL(named: environment).appendingPathComponent("bin")
                    try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
                    let executable = binDir.appendingPathComponent(environment)
                    try "#!/bin/sh\nexit 0\n".write(to: executable, atomically: true, encoding: .utf8)
                    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
                    return
                }
                throw NSError(domain: "PluginPackStatusServiceTests", code: 42)
            },
            cacheLifetime: 60
        )

        _ = await service.status(for: pack)

        do {
            try await service.install(pack: pack, reinstall: false, progress: nil)
            XCTFail("Expected install to fail after the second tool")
        } catch {
            XCTAssertEqual((error as NSError).code, 42)
        }

        let firstEnvironmentURL = await manager.environmentURL(named: firstRequirement.environment)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: firstEnvironmentURL.path),
            "A failed multi-tool install should remove environments created earlier in the same install attempt."
        )

        let refreshedStatus = await service.status(for: pack)
        XCTAssertEqual(refreshedStatus.state, .needsInstall)
        XCTAssertEqual(
            refreshedStatus.toolStatuses.first(where: { $0.requirement.id == firstRequirement.id })?.environmentExists,
            false
        )
        XCTAssertEqual(
            refreshedStatus.toolStatuses.first(where: { $0.requirement.id == firstRequirement.id })?.missingExecutables,
            ["rollback-first"]
        )
    }

    func testInstallFailureRollsBackEnvironmentCreatedByFailingInstallAction() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-install-failure-current-env-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let requirement = PackToolRequirement(
            id: "rollback-current",
            displayName: "Rollback Current",
            environment: "rollback-current",
            installPackages: ["rollback-current"],
            executables: ["rollback-current"]
        )
        let pack = PluginPack(
            id: "rollback-current-pack",
            name: "Rollback Current Pack",
            description: "Test pack for current install rollback",
            sfSymbol: "wrench.and.screwdriver",
            packages: [],
            category: "Testing",
            requirements: [requirement]
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, environment, _, _ in
                let binDir = await manager.environmentURL(named: environment).appendingPathComponent("bin")
                try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
                let executable = binDir.appendingPathComponent(environment)
                try "#!/bin/sh\nexit 0\n".write(to: executable, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
                throw NSError(domain: "PluginPackStatusServiceTests", code: 43)
            },
            cacheLifetime: 60
        )

        do {
            try await service.install(pack: pack, reinstall: false, progress: nil)
            XCTFail("Expected install to fail after creating the current environment")
        } catch {
            XCTAssertEqual((error as NSError).code, 43)
        }

        let environmentURL = await manager.environmentURL(named: requirement.environment)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: environmentURL.path),
            "The environment created by a failing install action should be rolled back."
        )

        let refreshedStatus = await service.status(for: pack)
        XCTAssertEqual(
            refreshedStatus.toolStatuses.first?.environmentExists,
            false
        )
    }

    func testInstallRejectsNonReadyManagedSourceOverlayAndRollsBackEnvironment() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-install-overlay-verification-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let requirement = PackToolRequirement(
            id: "bracken",
            displayName: "Bracken",
            environment: "bracken",
            installPackages: ["conda-forge::python=3.11"],
            executables: ["bracken", "bracken-build"],
            smokeTest: .command(arguments: ["--help"]),
            sourceOverlay: PackToolSourceOverlay(
                kind: .bracken,
                version: "3.1",
                sourceURL: URL(string: "https://example.test/Bracken-v3.1.tar.gz")!,
                sha256: String(repeating: "a", count: 64)
            )
        )
        let pack = PluginPack(
            id: "bracken-overlay-verification",
            name: "Bracken Overlay Verification",
            description: "A successful package install without an overlay record is not ready.",
            sfSymbol: "wrench",
            packages: [],
            category: "Tests",
            requirements: [requirement]
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, environment, _, _ in
                let bin = await manager.environmentURL(named: environment).appendingPathComponent("bin")
                try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
                for executable in ["bracken", "bracken-build"] {
                    let url = bin.appendingPathComponent(executable)
                    try "#!/bin/sh\nprintf 'help\\n'\n".write(to: url, atomically: true, encoding: .utf8)
                    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
            },
            sourceOverlayInstallAction: { _, _, _ in
                // Deliberately leave the required durable overlay record absent.
            },
            cacheLifetime: 60
        )

        do {
            try await service.install(pack: pack, reinstall: false, progress: nil)
            XCTFail("Expected final managed-source verification to reject the incomplete install")
        } catch {
            XCTAssertEqual(
                error as? PluginPackStatusServiceError,
                .verificationFailed(requirementID: "bracken", reason: "Managed Bracken source metadata is missing or does not match version 3.1")
            )
        }

        let environmentURL = await manager.environmentURL(named: "bracken")
        XCTAssertFalse(FileManager.default.fileExists(atPath: environmentURL.path))
    }

    func testFailedExplicitReinstallRestoresKnownGoodEnvironmentAndRefreshesStatus() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-install-failure-reinstall-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let requirement = PackToolRequirement(
            id: "rollback-reinstall",
            displayName: "Rollback Reinstall",
            environment: "rollback-reinstall",
            installPackages: ["rollback-reinstall"],
            executables: ["rollback-reinstall"]
        )
        let pack = PluginPack(
            id: "rollback-reinstall-pack",
            name: "Rollback Reinstall Pack",
            description: "Test pack for reinstall rollback",
            sfSymbol: "wrench.and.screwdriver",
            packages: [],
            category: "Testing",
            requirements: [requirement]
        )

        let environmentURL = await manager.environmentURL(named: requirement.environment)
        let initialBinDir = environmentURL.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: initialBinDir, withIntermediateDirectories: true)
        let initialExecutable = initialBinDir.appendingPathComponent(requirement.environment)
        let knownGoodContents = "#!/bin/sh\nprintf 'known-good\\n'\nexit 0\n"
        try knownGoodContents.write(to: initialExecutable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: initialExecutable.path)

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, environment, reinstall, _ in
                XCTAssertTrue(reinstall)
                let envURL = await manager.environmentURL(named: environment)
                try? FileManager.default.removeItem(at: envURL)
                let binDir = envURL.appendingPathComponent("bin", isDirectory: true)
                try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
                try "partial\n".write(
                    to: binDir.appendingPathComponent("partial"),
                    atomically: true,
                    encoding: .utf8
                )
                throw NSError(domain: "PluginPackStatusServiceTests", code: 44)
            },
            cacheLifetime: 60
        )

        let readyStatus = await service.status(for: pack)
        XCTAssertEqual(readyStatus.state, .ready)

        do {
            try await service.install(pack: pack, reinstall: true, progress: nil)
            XCTFail("Expected reinstall to fail after recreating the environment")
        } catch {
            XCTAssertEqual((error as NSError).code, 44)
        }

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: environmentURL.path),
            "A failed explicit reinstall must restore the known-good environment."
        )
        XCTAssertEqual(
            try String(contentsOf: initialExecutable, encoding: .utf8),
            knownGoodContents
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: environmentURL.appendingPathComponent("bin/partial").path),
            "The failed replacement must not remain after rollback."
        )

        let refreshedStatus = await service.status(for: pack)
        XCTAssertEqual(refreshedStatus.state, .ready)
        XCTAssertEqual(refreshedStatus.toolStatuses.first?.environmentExists, true)
    }

    func testInstallPackExplicitReinstallRefreshesAllToolRequirements() async throws {
        actor InstallRecorder {
            var calls: [(packages: [String], environment: String, reinstall: Bool)] = []
            func record(_ packages: [String], _ environment: String, _ reinstall: Bool) {
                calls.append((packages, environment, reinstall))
            }
            func recordedCalls() -> [(packages: [String], environment: String, reinstall: Bool)] { calls }
        }

        actor DatabaseRecorder {
            var calls: [(databaseID: String, reinstall: Bool)] = []
            func record(_ databaseID: String, _ reinstall: Bool) {
                calls.append((databaseID, reinstall))
            }
            func recordedCalls() -> [(databaseID: String, reinstall: Bool)] { calls }
        }

        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("targeted-reinstall-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let recorder = InstallRecorder()
        let databaseRecorder = DatabaseRecorder()
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        for requirement in PluginPack.requiredSetupPack.toolRequirements where requirement.managedDatabaseID == nil {
            let binDir = await manager.environmentURL(named: requirement.environment).appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            if requirement.environment == "bcftools" {
                continue
            }

            for executable in requirement.executables {
                let path = binDir.appendingPathComponent(executable)
                try writeSmokeReadyExecutable(
                    for: requirement,
                    executable: executable,
                    at: path
                )
            }
        }

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { packages, environment, reinstall, _ in
                await recorder.record(packages, environment, reinstall)
            },
            databaseInstallAction: { databaseID, reinstall, _ in
                await databaseRecorder.record(databaseID, reinstall)
                return URL(fileURLWithPath: "/tmp/\(databaseID)")
            },
            databaseInstalledCheck: { _ in true }
        )

        let status = await service.status(for: .requiredSetupPack)
        XCTAssertTrue(status.shouldReinstall)

        do {
            try await service.install(pack: .requiredSetupPack, reinstall: true, progress: nil)
            XCTFail("The recorder-only install action deliberately does not create a ready pack")
        } catch let error as PluginPackStatusServiceError {
            guard case .verificationFailed = error else { throw error }
        }

        let calls = await recorder.recordedCalls()
        XCTAssertEqual(
            calls.map(\.environment),
            PluginPack.requiredSetupPack.toolRequirements
                .filter { $0.managedDatabaseID == nil }
                .map(\.environment)
        )
        XCTAssertTrue(calls.allSatisfy(\.reinstall))

        let databaseCalls = await databaseRecorder.recordedCalls()
        XCTAssertTrue(databaseCalls.isEmpty)
    }

    func testRequiredPackInstallsBBToolsEnvironmentFromBBMapPackage() async throws {
        actor InstallRecorder {
            var calls: [(packages: [String], environment: String, reinstall: Bool)] = []
            func record(_ packages: [String], _ environment: String, _ reinstall: Bool) {
                calls.append((packages, environment, reinstall))
            }
            func recordedCalls() -> [(packages: [String], environment: String, reinstall: Bool)] { calls }
        }

        let recorder = InstallRecorder()
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { packages, environment, reinstall, _ in
                await recorder.record(packages, environment, reinstall)
            },
            databaseInstallAction: { _, _, _ in
                URL(fileURLWithPath: "/tmp/deacon-panhuman")
            }
        )

        do {
            try await service.install(pack: .requiredSetupPack, reinstall: false, progress: nil)
            XCTFail("The recorder-only install action deliberately does not create a ready pack")
        } catch let error as PluginPackStatusServiceError {
            guard case .verificationFailed = error else { throw error }
        }

        let calls = await recorder.recordedCalls()
        let bbtoolsCall = try XCTUnwrap(calls.first(where: { $0.environment == "bbtools" }))
        XCTAssertEqual(
            bbtoolsCall.packages,
            [try XCTUnwrap(ManagedToolLock.loadFromBundle().tool(named: "bbtools")?.packageSpec)]
        )
        XCTAssertFalse(bbtoolsCall.reinstall)
    }

    func testRequiredPackInstallsHumanScrubberDatabase() async throws {
        actor DatabaseRecorder {
            var calls: [String] = []
            var fractions: [Double] = []
            func record(_ databaseID: String) {
                calls.append(databaseID)
            }
            func recordProgress(_ fraction: Double) {
                fractions.append(fraction)
            }
            func recordedCalls() -> [String] { calls }
            func recordedFractions() -> [Double] { fractions }
        }

        let recorder = DatabaseRecorder()
        final class EventRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var events: [PluginPackInstallProgress] = []

            func record(_ event: PluginPackInstallProgress) {
                lock.withLock {
                    events.append(event)
                }
            }

            func recordedEvents() -> [PluginPackInstallProgress] {
                lock.withLock { events }
            }
        }
        let eventRecorder = EventRecorder()
        let manager = CondaManager(
            rootPrefix: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            bundledMicromambaProvider: { nil },
            bundledMicromambaVersionProvider: { nil }
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, _, _, _ in },
            databaseInstallAction: { databaseID, _, progress in
                await recorder.record(databaseID)
                progress?(0.55, "Downloading Human Read Removal Data…")
                await recorder.recordProgress(0.55)
                return URL(fileURLWithPath: "/tmp/\(databaseID)")
            },
            databaseInstalledCheck: { _ in false }
        )

        do {
            try await service.install(pack: .requiredSetupPack, reinstall: false) { event in
                eventRecorder.record(event)
            }
            XCTFail("The test intentionally leaves tool environments incomplete")
        } catch let error as PluginPackStatusServiceError {
            guard case .verificationFailed = error else { throw error }
        }

        let calls = await recorder.recordedCalls()
        XCTAssertEqual(calls.sorted(), ["deacon-panhuman", "deacon-ribokmers"], "each database check runs once; concurrent evaluation makes the order arbitrary")
        let fractions = await recorder.recordedFractions()
        XCTAssertEqual(fractions, [0.55, 0.55])
        let events = eventRecorder.recordedEvents()
        XCTAssertTrue(events.contains {
            $0.requirementID == "deacon-panhuman"
                && $0.requirementDisplayName == "Human Read Removal Data"
                && abs($0.itemFraction - 0.55) < 0.0001
        })
        XCTAssertTrue(events.contains {
            $0.requirementID == "deacon-ribokmers"
                && $0.requirementDisplayName == "Ribosomal RNA Removal Data"
                && abs($0.itemFraction - 0.55) < 0.0001
        })
    }

    func testInstallPackRunsPostInstallHooksAfterPackageInstalls() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-hooks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )

        let pack = PluginPack.builtIn.first { $0.id == "wastewater-surveillance" }!
        let hookLog = manager.rootPrefix.appendingPathComponent("hook-log.txt")

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, environment, _, _ in
                let requirement = try XCTUnwrap(
                    pack.toolRequirements.first(where: { $0.environment == environment })
                )
                let envBin = await manager.environmentURL(named: environment).appendingPathComponent("bin")
                try FileManager.default.createDirectory(at: envBin, withIntermediateDirectories: true)
                for executable in requirement.executables {
                    let script: String
                    if environment == "freyja" || environment == "pangolin" {
                        script = """
                        #!/bin/sh
                        if [ "$1" = "--help" ]; then
                            printf 'usage: \(environment)\\n'
                        fi
                        printf '%s %s\n' "$0" "$*" >> "$MAMBA_ROOT_PREFIX/hook-log.txt"
                        exit 0
                        """
                    } else {
                        script = "#!/bin/sh\nexit 0\n"
                    }
                    let path = envBin.appendingPathComponent(executable)
                    try script.write(to: path, atomically: true, encoding: .utf8)
                    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
                }
            }
        )

        try await service.install(pack: pack, reinstall: false, progress: nil)

        let log = try String(contentsOf: hookLog, encoding: .utf8)
        XCTAssertTrue(log.contains("freyja update"))
        XCTAssertTrue(log.contains("pangolin --update-data"))
        XCTAssertLessThan(
            log.range(of: "freyja update")!.lowerBound,
            log.range(of: "pangolin --update-data")!.lowerBound
        )
    }

    func testInstallPackRunsHooksOnlyForEnvironmentsInstalledInCurrentOperation() async throws {
        actor InstallRecorder {
            var calls: [String] = []

            func record(_ environment: String) {
                calls.append(environment)
            }

            func recordedCalls() -> [String] { calls }
        }

        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("targeted-hook-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )
        _ = try await manager.ensureMicromamba()

        let pack = try XCTUnwrap(PluginPack.builtIn.first(where: { $0.id == "wastewater-surveillance" }))
        let hookLog = manager.rootPrefix.appendingPathComponent("hook-log.txt")
        let installRecorder = InstallRecorder()

        for requirement in pack.toolRequirements where requirement.environment != "pangolin" {
            let binDir = await manager.environmentURL(named: requirement.environment).appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            for executable in requirement.executables {
                let path = binDir.appendingPathComponent(executable)
                try writeSmokeReadyExecutable(
                    for: requirement,
                    executable: executable,
                    at: path
                )
            }
        }

        if let freyjaRequirement = pack.toolRequirements.first(where: { $0.environment == "freyja" }) {
            let envBin = await manager.environmentURL(named: freyjaRequirement.environment).appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: envBin, withIntermediateDirectories: true)
            for executable in freyjaRequirement.executables {
                let script = """
                #!/bin/sh
                if [ "$1" = "--help" ]; then
                    printf 'usage: freyja\\n'
                fi
                printf '%s %s\n' "$0" "$*" >> "$MAMBA_ROOT_PREFIX/hook-log.txt"
                exit 0
                """
                let path = envBin.appendingPathComponent(executable)
                try script.write(to: path, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
            }
        }

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { packages, environment, reinstall, _ in
                await installRecorder.record(environment)
                XCTAssertEqual(environment, "pangolin")
                XCTAssertFalse(reinstall)

                let requirement = try XCTUnwrap(
                    pack.toolRequirements.first(where: { $0.environment == environment })
                )
                let binDir = await manager.environmentURL(named: environment).appendingPathComponent("bin")
                try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
                for executable in requirement.executables {
                    let path = binDir.appendingPathComponent(executable)
                    let script: String
                    if environment == "pangolin" {
                        script = """
                        #!/bin/sh
                        printf '%s %s\n' "$0" "$*" >> "$MAMBA_ROOT_PREFIX/hook-log.txt"
                        exit 0
                        """
                    } else {
                        script = "#!/bin/sh\nexit 0\n"
                    }
                    try script.write(to: path, atomically: true, encoding: .utf8)
                    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
                }
                XCTAssertEqual(packages, requirement.installPackages)
            }
        )

        _ = await service.status(for: pack)
        try await service.install(pack: pack, reinstall: false, progress: nil)

        let installCalls = await installRecorder.recordedCalls()
        XCTAssertEqual(installCalls, ["pangolin"])

        let log = try String(contentsOf: hookLog, encoding: .utf8)
        XCTAssertFalse(log.contains("freyja update"))
        XCTAssertTrue(log.contains("pangolin --update-data"))
    }

    func testInstallPackSkipsMissingHookEnvironmentsAndContinuesAfterFailure() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("pack-hooks-nonfatal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let micromamba = try makeFakeMicromamba(
            at: sandbox.appendingPathComponent("micromamba"),
            version: "2.0.5-0"
        )
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.5-0" }
        )

        let logURL = manager.rootPrefix.appendingPathComponent("hook-log.txt")
        let missingHook = PostInstallHook(
            description: "Missing hook environment",
            environment: "missing-env",
            command: ["missing-tool"]
        )
        let failingHook = PostInstallHook(
            description: "Failing hook",
            environment: "failing-env",
            command: ["failing-tool"]
        )
        let succeedingHook = PostInstallHook(
            description: "Succeeding hook",
            environment: "succeeding-env",
            command: ["succeeding-tool"]
        )
        let pack = PluginPack(
            id: "nonfatal-hooks",
            name: "Nonfatal Hooks",
            description: "Test pack for hook handling",
            sfSymbol: "wrench.and.screwdriver",
            packages: [],
            category: "Testing",
            requirements: [
                PackToolRequirement(
                    id: "failing-tool",
                    displayName: "Failing Tool",
                    environment: "failing-env",
                    executables: ["failing-tool"]
                ),
                PackToolRequirement(
                    id: "succeeding-tool",
                    displayName: "Succeeding Tool",
                    environment: "succeeding-env",
                    executables: ["succeeding-tool"]
                ),
            ],
            postInstallHooks: [missingHook, failingHook, succeedingHook]
        )

        let service = PluginPackStatusService(
            condaManager: manager,
            installAction: { _, environment, _, _ in
                let envBin = await manager.environmentURL(named: environment).appendingPathComponent("bin")
                try FileManager.default.createDirectory(at: envBin, withIntermediateDirectories: true)
                let command = environment == "failing-env" ? "failing-tool" : "succeeding-tool"
                let shouldFail = environment == "failing-env"
                let script = """
                #!/bin/sh
                printf '%s %s\n' "$0" "$*" >> "$MAMBA_ROOT_PREFIX/hook-log.txt"
                \(shouldFail ? "exit 1" : "exit 0")
                """
                let executable = envBin.appendingPathComponent(command)
                try script.write(to: executable, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            }
        )

        try await service.install(pack: pack, reinstall: false, progress: nil)

        let log = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertFalse(log.contains("missing-tool"))
        XCTAssertTrue(log.contains("failing-tool"))
        XCTAssertTrue(log.contains("succeeding-tool"))
        XCTAssertLessThan(
            log.range(of: "failing-tool")!.lowerBound,
            log.range(of: "succeeding-tool")!.lowerBound
        )
    }

    private struct SelectedPrimerRuntimeFixture: Sendable {
        let sandbox: URL
        let manager: CondaManager
        let pack: PluginPack
        let primalEnvironment: URL
        let primerSentinel: URL
        let receiptURL: URL
        let currentSpec: ManagedPythonRuntimeSpec
    }

    private func makeSelectedPrimerRuntimeFixture() async throws -> SelectedPrimerRuntimeFixture {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("selected-primer-runtime-\(UUID().uuidString)")
        let micromamba = try makeFakeMicromamba(at: sandbox.appendingPathComponent("micromamba"), version: "2.0.5-0")
        let manager = CondaManager(
            rootPrefix: sandbox.appendingPathComponent("conda"),
            bundledMicromambaProvider: { micromamba }, bundledMicromambaVersionProvider: { "2.0.5-0" })
        _ = try await manager.ensureMicromamba()
        let currentSpec = Self.selectedPrimerRuntimeSpec(version: "3.3.0+lge.2")
        let primalEnvironment = await manager.environmentURL(named: "primalscheme3")
        try Self.writeSelectedPrimerRuntime(
            spec: Self.selectedPrimerRuntimeSpec(version: "3.3.0+lge.1"), environment: primalEnvironment)
        let primerEnvironment = await manager.environmentURL(named: "primer3")
        try FileManager.default.createDirectory(at: primerEnvironment, withIntermediateDirectories: true)
        let primerSentinel = primerEnvironment.appendingPathComponent("keep.txt")
        try Data("keep primer3".utf8).write(to: primerSentinel)
        let pack = PluginPack(
            id: "pcr-primer-design", name: "PCR Primer Design", description: "Selected runtime test",
            sfSymbol: "wrench", packages: [], category: "Tests", requirements: [
                .init(id: "primer3", displayName: "Primer3", environment: "primer3",
                      installPackages: ["primer3"], executables: ["primer3_core"]),
                .init(id: "primalscheme3", displayName: "PrimalScheme3", environment: "primalscheme3",
                      installPackages: currentSpec.basePackageSpecs, executables: ["primalscheme3"],
                      pythonRuntime: currentSpec)
            ])
        return .init(
            sandbox: sandbox, manager: manager, pack: pack, primalEnvironment: primalEnvironment,
            primerSentinel: primerSentinel,
            receiptURL: ManagedPythonRuntimeReceipt.receiptURL(for: currentSpec, environmentURL: primalEnvironment),
            currentSpec: currentSpec)
    }

    private static func selectedPrimerRuntimeSpec(version: String) -> ManagedPythonRuntimeSpec {
        let requirements = Data("primalscheme3==\(version)\n".utf8)
        return .init(
            distributionName: "primalscheme3", version: version, pythonABI: "cp312", platform: "osx-arm64",
            basePackageSpecs: ["conda-forge::python=3.12.11=fixture"], requirementsResource: "requirements.txt",
            requirementsSHA256: SHA256.hash(data: requirements).map { String(format: "%02x", $0) }.joined())
    }

    private static func writeSelectedPrimerRuntime(spec: ManagedPythonRuntimeSpec, environment: URL) throws {
        let fm = FileManager.default
        let python = environment.appendingPathComponent("bin/python")
        let executable = environment.appendingPathComponent("bin/primalscheme3")
        let metadata = environment.appendingPathComponent("conda-meta/python.json")
        let requirements = environment.appendingPathComponent("share/lungfish/requirements.txt")
        let wheel = environment.appendingPathComponent("share/lungfish/wheels/primalscheme3.whl")
        for file in [python, executable, metadata, requirements, wheel] {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try Data("#!/bin/sh\nexec /usr/bin/python3 \"$@\"\n".utf8).write(to: python)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: python.path)
        try Data("#!/bin/sh\necho 'PrimalScheme3-LGE version: \(spec.version)'\n".utf8).write(to: executable)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data(#"{"name":"python","version":"3.12.11","build":"fixture","subdir":"osx-arm64"}"#.utf8)
            .write(to: metadata)
        try Data("primalscheme3==\(spec.version)\n".utf8).write(to: requirements)
        try Data("synthetic wheel inventory \(spec.version)".utf8).write(to: wheel)
        let receipt = ManagedPythonRuntimeReceipt(
            requested: spec, environmentPath: environment.path, pythonVersion: "3.12.11",
            condaPackages: [.init(name: "python", version: "3.12.11", build: "fixture", subdir: "osx-arm64")],
            requirements: try ManagedPythonRuntimeReceipt.fileRecord(for: requirements, relativeTo: environment),
            downloadedWheels: [try ManagedPythonRuntimeReceipt.fileRecord(for: wheel, relativeTo: environment)],
            installedDistributions: [.init(name: "primalscheme3", version: spec.version)],
            installedFiles: [try ManagedPythonRuntimeReceipt.fileRecord(for: executable, relativeTo: environment)],
            commands: [.init(argv: ["fixture-install"], reproducibleCommand: "fixture-install",
                             exitStatus: 0, wallTimeSeconds: 0, stderr: "")],
            versionProbe: .init(argv: [executable.path, "--version"], exitStatus: 0,
                                output: "PrimalScheme3-LGE version: \(spec.version)"),
            helpProbe: .init(argv: [executable.path, "--help"], exitStatus: 0, output: "Usage"),
            startedAt: Date(), completedAt: Date(), wallTimeSeconds: 0)
        try receipt.write(to: ManagedPythonRuntimeReceipt.receiptURL(for: spec, environmentURL: environment))
    }

    @discardableResult
    private func makeFakeMicromamba(at url: URL, version: String) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        case "$1" in
            --version)
                echo "\(version)"
                exit 0
                ;;
            create|install)
                env_name=""
                while [ "$#" -gt 0 ]; do
                    case "$1" in
                        -n)
                            shift
                            env_name="$1"
                            ;;
                    esac
                    shift
                done
                if [ -z "$MAMBA_ROOT_PREFIX" ] || [ -z "$env_name" ]; then
                    echo "missing root prefix or env name" >&2
                    exit 1
                fi
                mkdir -p "$MAMBA_ROOT_PREFIX/envs/$env_name/bin"
                mkdir -p "$MAMBA_ROOT_PREFIX/envs/$env_name/conda-meta"
                exit 0
                ;;
            run)
                env_name=""
                while [ "$#" -gt 0 ]; do
                    case "$1" in
                        -n)
                            shift
                            env_name="$1"
                            shift
                            break
                            ;;
                    esac
                    shift
                done
                tool="$1"
                shift
                case "$tool" in
                    /*|*/*)
                        exec "$tool" "$@"
                        ;;
                    *)
                        exec "$MAMBA_ROOT_PREFIX/envs/$env_name/bin/$tool" "$@"
                        ;;
                esac
                ;;
            remove)
                exit 0
                ;;
            *)
                echo "unexpected args: $@" >&2
                exit 1
                ;;
        esac
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func writeSmokeReadyExecutable(
        for requirement: PackToolRequirement,
        executable: String,
        at url: URL,
        forceFailure: Bool = false
    ) throws {
        let script: String
        if forceFailure {
            script = "#!/bin/sh\nexit 1\n"
        } else if requirement.environment == "bbtools", executable == "reformat.sh" {
            script = """
            #!/bin/sh
            out=""
            for arg in "$@"; do
                case "$arg" in
                    out=*) out="${arg#out=}" ;;
                esac
            done
            if [ -n "$out" ]; then
                printf '@r1\\nACGT\\n+\\nIIII\\n' > "$out"
            fi
            exit 0
            """
        } else if let smokeTest = requirement.smokeTest,
                  (smokeTest.executable ?? requirement.executables.first) == executable,
                  let requiredOutputSubstring = smokeTest.requiredOutputSubstring,
                  let exitCode = smokeTest.acceptedExitCodes.first {
            script = """
            #!/bin/sh
            printf '%s\\n' '\(requiredOutputSubstring)' >&2
            exit \(exitCode)
            """
        } else {
            script = "#!/bin/sh\nexit 0\n"
        }

        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// A version strictly below `version`, used to simulate an out-of-date install of a
    /// manifest-pinned tool without hardcoding a second version literal. Decrements the
    /// right-most component that is a positive integer (so "2.30" -> "2.29", "2.0.0" -> "1.0.0").
    private func previousVersion(of version: String) -> String? {
        var components = version.split(separator: ".").map(String.init)
        for index in components.indices.reversed() {
            guard let value = Int(components[index]), value > 0 else { continue }
            components[index] = String(value - 1)
            return components.joined(separator: ".")
        }
        return nil
    }

    private func writeCondaMetaPackage(
        envURL: URL,
        name: String,
        version: String,
        subdir: String,
        build: String? = nil
    ) throws {
        let condaMetaURL = envURL.appendingPathComponent("conda-meta", isDirectory: true)
        try FileManager.default.createDirectory(at: condaMetaURL, withIntermediateDirectories: true)
        let buildField = build.map { "\n  \"build\": \"\($0)\"," } ?? ""
        let payload = """
        {
          "name": "\(name)",
          "version": "\(version)",\(buildField)
          "subdir": "\(subdir)"
        }
        """
        try payload.write(
            to: condaMetaURL.appendingPathComponent("\(name)-\(version)-\(build ?? "0").json"),
            atomically: true,
            encoding: .utf8
        )
    }

    private func writeTransientSmokeFailureExecutable(
        at url: URL,
        marker: URL,
        requiredOutputSubstring: String
    ) throws {
        let script = """
        #!/bin/sh
        if [ ! -f "\(marker.path)" ]; then
            touch "\(marker.path)"
            printf 'Interrupted system call ; error code 4\\n' >&2
            exit 1
        fi
        if [ "$1" = "--help" ]; then
            printf '%s\\n' '\(requiredOutputSubstring)'
        fi
        exit 0
        """

        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private func writeManagedBrackenOverlayRecord(
        for requirement: PackToolRequirement,
        manager: CondaManager
    ) async throws {
        let overlay = try XCTUnwrap(requirement.sourceOverlay)
        let environmentURL = await manager.environmentURL(named: requirement.environment)
        let compilerURL = environmentURL.appendingPathComponent("bin/c++")
        try FileManager.default.createDirectory(at: compilerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\nexit 0\n".write(to: compilerURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: compilerURL.path)
        let openMPURL = environmentURL.appendingPathComponent("lib/libomp.dylib")
        try FileManager.default.createDirectory(at: openMPURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("OpenMP runtime\n".utf8).write(to: openMPURL)
        let condaMetaURL = environmentURL.appendingPathComponent("conda-meta", isDirectory: true)
        try FileManager.default.createDirectory(at: condaMetaURL, withIntermediateDirectories: true)
        for package in managedBrackenRuntimePackages {
            let metadata = "{\"name\":\"\(package.name)\",\"version\":\"\(package.version)\",\"build\":\"\(package.build)\",\"subdir\":\"\(package.subdir)\"}"
            try metadata.write(
                to: condaMetaURL.appendingPathComponent("\(package.name)-\(package.version)-\(package.build).json"),
                atomically: true,
                encoding: .utf8
            )
        }
        let binaryURL = environmentURL.appendingPathComponent("bin/src/kmer2read_distr")
        try FileManager.default.createDirectory(at: binaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: binaryURL.path) {
            try "#!/bin/sh\nexit 0\n".write(to: binaryURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaryURL.path)
        }
        let installedFiles = try ["bin/bracken", "bin/bracken-build", "bin/src/kmer2read_distr"].map { relativePath in
            let url = environmentURL.appendingPathComponent(relativePath)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            return ManagedToolSourceInstallationRecord.InstalledFile(
                relativePath: relativePath,
                sha256: try XCTUnwrap(ManagedToolSourceInstallationRecord.sha256(of: url)),
                sizeBytes: (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            )
        }
        let record = ManagedToolSourceInstallationRecord(
            source: overlay,
            commands: [.init(argv: ["bracken", "--help"], reproducibleCommand: "bracken --help")],
            runtime: .init(
                environmentPath: environmentURL.path,
                compilerPath: compilerURL.path,
                openMPRuntimePath: openMPURL.path,
                condaPackages: managedBrackenRuntimePackages
            ),
            installedFiles: installedFiles,
            startedAt: .now,
            completedAt: .now,
            wallTimeSeconds: 0,
            exitStatus: 0,
            stderr: ""
        )
        try record.write(to: environmentURL.appendingPathComponent("share/lungfish/managed-tools/bracken.json"))
    }

    private var managedBrackenRuntimePackages: [ManagedToolSourceInstallationRecord.Runtime.CondaPackage] {
        [
            .init(name: "cxx-compiler", version: "1.9.0", build: "h1", subdir: "osx-arm64"),
            .init(name: "llvm-openmp", version: "21.1.8", build: "h2", subdir: "osx-arm64"),
            .init(name: "python", version: "3.11.13", build: "h3", subdir: "osx-arm64"),
        ]
    }

    private func makeSmokeCountingPack(
        manager: CondaManager,
        toolID: String,
        toolLogURL: URL
    ) async throws -> PluginPack {
        let executableURL = await manager.environmentURL(named: toolID)
            .appendingPathComponent("bin/\(toolID)")
        try FileManager.default.createDirectory(
            at: executableURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let script = """
        #!/bin/sh
        printf 'smoke\\n' >> "\(toolLogURL.path)"
        if [ "$1" = "--help" ]; then
            printf 'usage: \(toolID)\\n'
        fi
        exit 0
        """
        try script.write(to: executableURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)

        return PluginPack(
            id: "\(toolID)-pack",
            name: "\(toolID) Pack",
            description: "Test pack for fingerprinted status caching",
            sfSymbol: "hammer",
            packages: [toolID],
            category: "Testing",
            requirements: [
                PackToolRequirement(
                    id: toolID,
                    displayName: toolID,
                    environment: toolID,
                    executables: [toolID],
                    smokeTest: .command(
                        arguments: ["--help"],
                        timeoutSeconds: 5,
                        requiredOutputSubstring: "usage:"
                    )
                )
            ]
        )
    }

    private func smokeInvocationCount(at logURL: URL) throws -> Int {
        guard FileManager.default.fileExists(atPath: logURL.path) else { return 0 }
        let contents = try String(contentsOf: logURL, encoding: .utf8)
        return contents
            .split(whereSeparator: \.isNewline)
            .count
    }
}

private actor BrackenMutationGate {
    private var firstOverlayEntered = false
    private var secondOverlayEntered = false
    private var firstOverlayReleased = false
    private var firstOverlayPublicationComplete = false
    private var firstFinalReadinessEntered = false
    private var firstFinalReadinessReleased = false
    private var firstEntryWaiter: CheckedContinuation<Void, Never>?
    private var firstReleaseWaiter: CheckedContinuation<Void, Never>?
    private var firstFinalReadinessEntryWaiter: CheckedContinuation<Void, Never>?
    private var firstFinalReadinessReleaseWaiter: CheckedContinuation<Void, Never>?

    func firstOverlayEnteredAndWaitForRelease() async {
        firstOverlayEntered = true
        firstEntryWaiter?.resume()
        firstEntryWaiter = nil

        guard !firstOverlayReleased else { return }
        await withCheckedContinuation { continuation in
            if firstOverlayReleased {
                continuation.resume()
            } else {
                firstReleaseWaiter = continuation
            }
        }
    }

    func waitUntilFirstOverlayEntered() async {
        guard !firstOverlayEntered else { return }
        await withCheckedContinuation { continuation in
            firstEntryWaiter = continuation
        }
    }

    func recordSecondOverlayEntry() {
        secondOverlayEntered = true
    }

    func didSecondOverlayEnter() -> Bool {
        secondOverlayEntered
    }

    func releaseFirstOverlay() {
        firstOverlayReleased = true
        firstReleaseWaiter?.resume()
        firstReleaseWaiter = nil
    }

    func markFirstOverlayPublicationComplete() {
        firstOverlayPublicationComplete = true
    }

    func waitAtFirstFinalReadinessIfNeeded() async {
        guard firstOverlayPublicationComplete else { return }
        firstFinalReadinessEntered = true
        firstFinalReadinessEntryWaiter?.resume()
        firstFinalReadinessEntryWaiter = nil

        guard !firstFinalReadinessReleased else { return }
        await withCheckedContinuation { continuation in
            if firstFinalReadinessReleased {
                continuation.resume()
            } else {
                firstFinalReadinessReleaseWaiter = continuation
            }
        }
    }

    func waitUntilFirstFinalReadinessEntered() async {
        guard !firstFinalReadinessEntered else { return }
        await withCheckedContinuation { continuation in
            firstFinalReadinessEntryWaiter = continuation
        }
    }

    func releaseFirstFinalReadiness() {
        firstFinalReadinessReleased = true
        firstFinalReadinessReleaseWaiter?.resume()
        firstFinalReadinessReleaseWaiter = nil
    }
}
