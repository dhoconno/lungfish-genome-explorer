// FASTQImportAmpliconDownsample.swift - "Downsample per amplicon after import" on the file and SRA import routes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishKit
import LungfishWorkflow

extension FASTQImportConfiguration {
    /// This configuration with "Downsample per amplicon after import" set to `readsPerAmplicon`, or off for nil.
    public func settingAmpliconDownsample(_ readsPerAmplicon: Int?) -> FASTQImportConfiguration {
        var copy = self
        copy.ampliconDownsampleReadsPerAmplicon = readsPerAmplicon
        return copy
    }

    /// This configuration under the import protocol of `id` (``RecipeRegistryV2/ImportProtocol``).
    public func settingImportProtocol(_ id: String) -> FASTQImportConfiguration {
        var copy = self
        copy.importProtocolID = id
        return copy
    }

    /// True for the tiled protocol with Downsample per Amplicon on. Such an import asks, before it writes anything,
    /// for the free space of the import and the follow-up together
    /// (``RecipeRegistryV2/ImportProtocol/requireFreeSpaceForTiledImport(inputFiles:optimizesStorage:destination:freeSpace:)``).
    var asksTiledFreeSpaceUpFront: Bool {
        importProtocolID == RecipeRegistryV2.ImportProtocol.tiledAmpliconsID && ampliconDownsampleReadsPerAmplicon != nil
    }

    /// This configuration with the follow-up's primer scheme, BED and reference, or none for nil.
    public func settingAmpliconDownsamplePrimer(_ primer: AmpliconDownsamplePrimerInput?) -> FASTQImportConfiguration {
        var copy = self
        copy.ampliconDownsamplePrimer = primer
        return copy
    }

    /// The `--platform` the follow-up passes: the platform the person chose in the sheet, or nil (the command reads the
    /// read headers) while the sheet shows its detection or a platform the command does not take.
    var ampliconDownsamplePlatform: AmpliconPlatformChoice? {
        guard platformIsUserChoice else { return nil }
        switch confirmedPlatform {
        case .illumina: return .illumina
        case .oxfordNanopore: return .ont
        default: return nil
        }
    }

    /// Where ``ampliconDownsamplePlatform`` came from: the run's SRA or ENA record, or the sheet (R-PLAT-1 Q2).
    var ampliconDownsamplePlatformOrigin: AmpliconPlatformOrigin? {
        guard ampliconDownsamplePlatform != nil else { return nil }
        return platformIsFromArchive ? .sraMetadata : .importSheet
    }
}

/// "Downsample per amplicon after import" (plan GUI, Import). After an import ends well, one Downsample per Amplicon
/// runs on each new bundle, through the begin the Search & Subsetting tool uses
/// (`MainSplitViewController.runFASTQOperationLaunchRequest`), so the row, its command and the child are the tool's.
enum FASTQImportAmpliconDownsample {
    /// Runs one request in the main window the import's route context names, and returns the operation it began
    /// through `OperationCenter.begin`, or nil when nothing began.
    typealias Launch = @MainActor (FASTQOperationLaunchRequest, OperationRouteContext?) -> UUID?

    /// The Downsample per Amplicon a new bundle gets, or nil when the box is off, no primer scheme was chosen (the
    /// primer BED route is the only route, F9) or the import made no FASTQ bundle (a demultiplexing recipe's folder of
    /// bundles gets none). It reads the name the import reported and not the disk, so the main actor waits on no file
    /// system.
    static func launchRequest(for bundle: URL, configuration: FASTQImportConfiguration) -> FASTQOperationLaunchRequest? {
        guard let cap = configuration.ampliconDownsampleReadsPerAmplicon, cap > 0,
              let primer = configuration.ampliconDownsamplePrimer, primer.problem == nil,
              bundle.pathExtension.lowercased() == FASTQBundle.directoryExtension else {
            return nil
        }
        var request = FASTQAmpliconDownsampleRequest(cap: cap)
        primer.apply(to: &request)
        request.platform = configuration.ampliconDownsamplePlatform
        request.platformOrigin = configuration.ampliconDownsamplePlatformOrigin
        return .derivative(request: .ampliconDownsample(request), inputURLs: [bundle], outputMode: .perInput)
    }

    /// Queues the follow-up on the bundle an import made. Returns whether one was queued. The queue starts it once
    /// the follow-ups before it have ended (review SF2).
    @MainActor @discardableResult
    static func launchAfterImport(
        bundle: URL,
        configuration: FASTQImportConfiguration,
        routeContext: OperationRouteContext?,
        launch: @escaping Launch = runInRoutedWindow,
        queue: FASTQImportAmpliconDownsampleQueue = .shared
    ) -> Bool {
        guard let request = launchRequest(for: bundle, configuration: configuration) else { return false }
        queue.enqueue(request, routeContext: routeContext, launch: launch)
        return true
    }

    /// The file route's completion with the follow-up after it: the caller shows the bundle first, then the follow-up
    /// is queued. A failed or cancelled import starts nothing, and with the box off the completion is returned as is.
    static func chaining(
        _ completion: @escaping @MainActor (Result<URL, Error>) -> Void,
        configuration: FASTQImportConfiguration,
        routeContext: OperationRouteContext?,
        launch: @escaping Launch = runInRoutedWindow,
        queue: FASTQImportAmpliconDownsampleQueue? = nil
    ) -> @MainActor (Result<URL, Error>) -> Void {
        guard configuration.ampliconDownsampleReadsPerAmplicon != nil else { return completion }
        return { result in
            completion(result)
            if case .success(let bundle) = result {
                launchAfterImport(
                    bundle: bundle, configuration: configuration, routeContext: routeContext, launch: launch,
                    queue: queue ?? .shared
                )
            }
        }
    }

    /// The main window of the import's project, as a downloaded bundle finds it (`handleMultipleDownloadsSync`).
    /// A Downsample per Amplicon request is no assembly, so it needs no preflight and goes straight to the
    /// validated run, which returns the operation it began.
    @MainActor
    static func runInRoutedWindow(_ request: FASTQOperationLaunchRequest, routeContext: OperationRouteContext?) -> UUID? {
        let appDelegate = AppDelegate.shared
        let controller = appDelegate?.targetMainWindowController(routeContext: routeContext)
            ?? appDelegate?.mainWindowController(forWindowStateScopeID: routeContext?.windowStateScopeID)
        return controller?.mainSplitViewController?.runFASTQOperationLaunchRequestValidated(request)
    }
}

/// Import follow-ups run one at a time (review SF2). A plate of 96 samples imported with the box ticked must never start
/// 96 runs at once on a 16 GB laptop, since each takes several threads and minimap2's working set. Each follow-up
/// begins through `OperationCenter.begin` when it starts, and the next starts once that operation ends, well or not.
@MainActor
final class FASTQImportAmpliconDownsampleQueue {
    static let shared = FASTQImportAmpliconDownsampleQueue()

    /// Waits until the operation of an ID is no longer active.
    typealias WaitForEnd = @MainActor (UUID) async -> Void

    private struct Entry {
        let request: FASTQOperationLaunchRequest
        let routeContext: OperationRouteContext?
        let launch: FASTQImportAmpliconDownsample.Launch
    }

    private var waiting: [Entry] = []
    private let waitForEnd: WaitForEnd
    /// Whether a follow-up began and has not ended.
    private(set) var isRunning = false

    init(waitForEnd: @escaping WaitForEnd = { await MainSplitViewController.pollUntilOperationTerminal(id: $0) }) {
        self.waitForEnd = waitForEnd
    }

    /// The follow-ups queued and not yet started.
    var waitingCount: Int { waiting.count }

    func enqueue(
        _ request: FASTQOperationLaunchRequest,
        routeContext: OperationRouteContext?,
        launch: @escaping FASTQImportAmpliconDownsample.Launch
    ) {
        waiting.append(Entry(request: request, routeContext: routeContext, launch: launch))
        startNextIfIdle()
    }

    /// Starts the next follow-up. One that begins nothing (refused by a bundle lock, or its window closed) lets the
    /// one after it start at once.
    private func startNextIfIdle() {
        while !isRunning, !waiting.isEmpty {
            let entry = waiting.removeFirst()
            guard let operationID = entry.launch(entry.request, entry.routeContext) else { continue }
            isRunning = true
            Task { @MainActor in
                await self.waitForEnd(operationID)
                self.isRunning = false
                self.startNextIfIdle()
            }
        }
    }
}
