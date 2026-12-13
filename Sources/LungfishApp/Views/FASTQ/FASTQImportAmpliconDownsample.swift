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
}

/// "Downsample per amplicon after import" (plan GUI, Import). After an import ends well, one Downsample per Amplicon
/// runs on each new bundle, through the begin the Search & Subsetting tool uses
/// (`MainSplitViewController.runFASTQOperationLaunchRequest`), so the row, its command and the child are the tool's.
enum FASTQImportAmpliconDownsample {
    /// Runs one request in the main window the import's route context names.
    typealias Launch = @MainActor (FASTQOperationLaunchRequest, OperationRouteContext?) -> Void

    /// The Downsample per Amplicon a new bundle gets, or nil when the box is off or the import made no FASTQ bundle
    /// (a demultiplexing recipe's folder of bundles gets none). It reads the name the import reported and not the
    /// disk, so the main actor waits on no file system.
    static func launchRequest(for bundle: URL, configuration: FASTQImportConfiguration) -> FASTQOperationLaunchRequest? {
        guard let cap = configuration.ampliconDownsampleReadsPerAmplicon, cap > 0,
              bundle.pathExtension.lowercased() == FASTQBundle.directoryExtension else {
            return nil
        }
        var request = FASTQAmpliconDownsampleRequest(cap: cap)
        request.platform = configuration.ampliconDownsamplePlatform
        return .derivative(request: .ampliconDownsample(request), inputURLs: [bundle], outputMode: .perInput)
    }

    /// Starts the follow-up on the bundle an import made. Returns whether one started.
    @MainActor @discardableResult
    static func launchAfterImport(
        bundle: URL,
        configuration: FASTQImportConfiguration,
        routeContext: OperationRouteContext?,
        launch: Launch = runInRoutedWindow
    ) -> Bool {
        guard let request = launchRequest(for: bundle, configuration: configuration) else { return false }
        launch(request, routeContext)
        return true
    }

    /// The file route's completion with the follow-up after it: the caller shows the bundle first, then the follow-up
    /// starts. A failed or cancelled import starts nothing, and with the box off the completion is returned as is.
    static func chaining(
        _ completion: @escaping @MainActor (Result<URL, Error>) -> Void,
        configuration: FASTQImportConfiguration,
        routeContext: OperationRouteContext?,
        launch: @escaping Launch = runInRoutedWindow
    ) -> @MainActor (Result<URL, Error>) -> Void {
        guard configuration.ampliconDownsampleReadsPerAmplicon != nil else { return completion }
        return { result in
            completion(result)
            if case .success(let bundle) = result {
                launchAfterImport(bundle: bundle, configuration: configuration, routeContext: routeContext, launch: launch)
            }
        }
    }

    /// The main window of the import's project, as a downloaded bundle finds it (`handleMultipleDownloadsSync`).
    @MainActor
    static func runInRoutedWindow(_ request: FASTQOperationLaunchRequest, routeContext: OperationRouteContext?) {
        let appDelegate = AppDelegate.shared
        let controller = appDelegate?.targetMainWindowController(routeContext: routeContext)
            ?? appDelegate?.mainWindowController(forWindowStateScopeID: routeContext?.windowStateScopeID)
        controller?.mainSplitViewController?.runFASTQOperationLaunchRequest(request)
    }
}
