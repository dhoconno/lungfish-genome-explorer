// FASTQOperationDialogState+ChanceCaption.swift - The dialog's words and choices about chance matches
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishWorkflow

/// The person's Keep Unchecked Samples in the Demultiplex Barcodes tool, and preflight's answer for the settings it was
/// asked about (DEMUX-FLOOR-SATURATED-KIT, BIO-SATKIT-FLUIDIGM item 3).
struct FASTQDemultiplexChanceCheck: Equatable {
    /// The settings preflight's chance check reads, as the dialog's command gives them to `lungfish-cli fastq demultiplex`.
    struct Settings: Hashable, Sendable {
        var engine: DemultiplexEngine
        var kitID: String?
        var definitionPath: String?
        var location: String
        var errorRate: String
        var maxDistanceFrom5Prime: Int
        var maxDistanceFrom3Prime: Int
        /// The chosen inputs, whose read names the Exact Bare Barcode check reads.
        var inputPaths: [String] = []
        /// The plan's Min Overlap and Allow indels, which the command writes as `--overlap` and `--no-indels` and the run's
        /// config carries, so the check reads what the run reads (DEMUX-CAPTION-IGNORES-PLAN-SETTINGS). With no plan the
        /// dialog sets neither, and the check keeps the kit's overlap and allows indels, as the command does.
        var minimumOverlap: Int? = nil
        var allowIndels = true
    }

    var keepsUncheckedSamples = false
    var answered: Settings?
    var canRefuse = false
    /// With Exact Bare Barcode, whether the box shows only because the dialog read no read name of a chosen input, such as a
    /// virtual bundle whose reads are made at run time, so its caption does not say the names carry the kit's barcodes
    /// (DEMUX-EXACTBARE-CAPTION-UNREADABLE-INPUT).
    var namesUnread = false

    /// Whether preflight can refuse a run with these settings, with Cutadapt as one the chance check cannot judge, and with
    /// Exact Bare Barcode as one whose read names carry two or more of the kit's barcodes in some chosen input
    /// (DEMUX-EXACT-BARE-NO-FLOOR). It loads the kit and builds the config as the command does, then asks preflight's own
    /// predicate. A kit or definition that does not load, or whose lines preflight refuses for another reason, is not one
    /// the chance check refuses. The read names are known only once the first names of each input are read, so the box
    /// shows a moment after the engine is chosen, as it does for a kit.
    static func canRefuse(_ settings: Settings, inputs: [URL]) async -> Bool {
        guard let kit = kit(settings) else { return false }
        if settings.engine == .exactBareBarcode {
            for input in inputs {
                let config = DemultiplexConfig(
                    inputURL: input, barcodeKit: kit, outputDirectory: FileManager.default.temporaryDirectory,
                    engine: .exactBareBarcode
                )
                if await DemultiplexingPipeline().exactBareCanRefuseReadNames(config: config) { return true }
            }
            return false
        }
        guard settings.engine == .cutadapt else { return false }
        let location: BarcodeLocation
        switch settings.location {
        case "fiveprime": location = .fivePrime
        case "threeprime": location = .threePrime
        default: location = .bothEnds
        }
        let config = DemultiplexConfig(
            inputURL: inputs.first ?? FileManager.default.temporaryDirectory, barcodeKit: kit,
            outputDirectory: FileManager.default.temporaryDirectory,
            barcodeLocation: location, errorRate: Double(settings.errorRate), minimumOverlap: settings.minimumOverlap,
            maxDistanceFrom5Prime: settings.maxDistanceFrom5Prime, maxDistanceFrom3Prime: settings.maxDistanceFrom3Prime,
            useNoIndels: !settings.allowIndels
        )
        return (try? await DemultiplexingPipeline().chanceCheckCanRefuseKit(config: config)) ?? false
    }

    /// Whether, with Exact Bare Barcode, no chosen input's first read names carry two or more of the kit's barcodes, so the box
    /// shows only because the dialog read none (`exactBareCanRefuseReadNames` answers yes for an input it cannot read). A
    /// bundle is read through its FASTQ, as preflight reads it, and a virtual bundle holds none.
    static func exactBareNamesUnread(_ settings: Settings, inputs: [URL]) async -> Bool {
        guard settings.engine == .exactBareBarcode, let kit = kit(settings) else { return false }
        for input in inputs {
            let reads = FASTQBundle.isBundleURL(input) ? FASTQBundle.resolvePrimaryFASTQURL(for: input) ?? input : input
            if await DemultiplexSearchRouteOwner.presentBarcodes(of: kit, inReadNamesOf: reads) >= 2 { return false }
        }
        return true
    }

    /// The built-in kit or the definition the settings name, loaded as the command loads it, or nil when it does not load.
    static func kit(_ settings: Settings) -> BarcodeKitDefinition? {
        let kit: BarcodeKitDefinition
        if let id = settings.kitID, let builtIn = BarcodeKitRegistry.kit(byID: id) {
            kit = builtIn
        } else if let path = settings.definitionPath {
            let url = URL(fileURLWithPath: path)
            guard let data = try? Data(contentsOf: url),
                  let loaded = try? BarcodeKitRegistry.loadCustomKit(data: data, name: url.deletingPathExtension().lastPathComponent)
            else { return nil }
            kit = loaded
        } else {
            return nil
        }
        return kit
    }
}

extension FASTQOperationDialogState {
    /// The caption under the engine's explanation while Exact Bare Barcode is picked (DEMUX-EXACT-BARE-NO-FLOOR, ruling
    /// UX-EXACT-BARE-WORDS). It sits in this file because `FASTQOperationDialogState.swift` may not grow (file-size ratchet).
    static let demultiplexExactBareChanceCaption =
        "Exact Bare Barcode does not check for chance matches. If the chosen barcodes are absent from the read sequences, such as when indexes appear only in read names, chance matches can produce sample files. Use it only on reads that carry the barcodes in their sequence."

    var demultiplexEngineChanceCaption: String? {
        demultiplexEngine == .exactBareBarcode ? Self.demultiplexExactBareChanceCaption : nil
    }

    /// True when the cutadapt engine will search the selected built-in kit as
    /// the platform's full adapter+barcode construct, so the Location picker
    /// and the 5'/3' Distance fields have no effect and are hidden.
    var demultiplexKitUsesPlatformConstruct: Bool {
        guard demultiplexEngine == .cutadapt,
              demultiplexBarcodeSource == .builtinKit,
              let kit = BarcodeKitRegistry.kit(byID: demultiplexKitID) else { return false }
        return kit.searchesFullPlatformConstruct
    }

    /// The caption under the Distance fields for a built-in dual kit at Both Ends, which Run refuses past 6,000 Cutadapt lines
    /// (DEMUX-CAP-DIALOG-SILENT). It sits in this file because `FASTQOperationToolPanes.swift` may not grow far (file-size ratchet).
    static let demultiplexBothEndsLineCapCaption =
        "At Both Ends, a dual-index kit is refused when its search takes more than 6,000 Cutadapt lines. Each Distance above 0 adds lines."

    /// True when the pane shows ``demultiplexBothEndsLineCapCaption``, since the Location and Distance fields show and the
    /// built-in kit is a dual kit searched at Both Ends.
    var demultiplexShowsBothEndsLineCapCaption: Bool {
        guard demultiplexLocation == "bothends", demultiplexBarcodeSource == .builtinKit,
              let kit = BarcodeKitRegistry.kit(byID: demultiplexKitID) else { return false }
        return kit.pairingMode == .fixedDual || kit.pairingMode == .combinatorialDual
    }

    /// The caption under Keep Unchecked Samples (words for the UX review).
    static let demultiplexKeepUncheckedSamplesCaption =
        "Many reads without barcodes would match this kit's barcodes by chance. The check for chance matches cannot judge the samples, so the run is refused. If the indexes are in the read names, choose the engine Read Names. Otherwise choose Keep Unchecked Samples to make the sample files anyway, then check each sample against your sample sheet."

    /// The caption under Keep Unchecked Samples for the built-in Fluidigm Access Array kit, which cutadapt searches anywhere
    /// in the read. It names the routes made for that kit, as the refusal does (BIO-SATKIT-FLUIDIGM item 4), since a person
    /// who ticks the box never reads the refusal.
    static let demultiplexKeepUncheckedSamplesFluidigmCaption =
        "Cutadapt searches for each kit barcode anywhere in the read. About half of all reads or more match by chance. The check for chance matches cannot judge the samples, so the run is refused. Use ONT Fluidigm Sample Split for Fluidigm barcodes in ONT reads. If the indexes are in the read names, choose the engine Read Names. Choose Keep Unchecked Samples only to make the sample files anyway, then check each sample against your sample sheet."

    /// The caption under Keep Unchecked Samples with Exact Bare Barcode, when the read names carry the kit's barcodes
    /// (DEMUX-EXACT-BARE-NO-FLOOR, words for the UX review).
    static let demultiplexExactBareKeepUncheckedSamplesCaption =
        "The read names carry this kit's barcodes, so Exact Bare Barcode would find them in read sequences only by chance and the run is refused. To split reads by name, choose the engine Read Names. Choose Keep Unchecked Samples only if the read sequences carry these barcodes too, then check each sample against your sample sheet."

    /// The caption under Keep Unchecked Samples with Exact Bare Barcode, when the dialog read no read name of a chosen input
    /// (DEMUX-EXACTBARE-CAPTION-UNREADABLE-INPUT, words for the UX review).
    static let demultiplexExactBareUnreadKeepUncheckedSamplesCaption =
        "Lungfish could not read this input's read names before the run. If they carry this kit's barcodes, Exact Bare Barcode would find them in read sequences only by chance and the run is refused. To split reads by name, choose the engine Read Names. Choose Keep Unchecked Samples only if the read sequences carry these barcodes too, then check each sample against your sample sheet."

    /// The caption under Keep Unchecked Samples for the chosen engine.
    var demultiplexKeepUncheckedSamplesCaptionForEngine: String {
        if demultiplexEngine == .exactBareBarcode {
            return demultiplexChanceCheck.namesUnread
                ? Self.demultiplexExactBareUnreadKeepUncheckedSamplesCaption : Self.demultiplexExactBareKeepUncheckedSamplesCaption
        }
        let isFluidigm = demultiplexBarcodeSource == .builtinKit
            && demultiplexKitID == BarcodeKitRegistry.fluidigmAccessArray.id
        return isFluidigm
            ? Self.demultiplexKeepUncheckedSamplesFluidigmCaption : Self.demultiplexKeepUncheckedSamplesCaption
    }

    /// The settings the chance check of the chosen kit reads, with the error rate written as the command writes it. The
    /// rows ask again when they change (`FASTQDemultiplexChanceRows`).
    var demultiplexChanceCheckSettings: FASTQDemultiplexChanceCheck.Settings {
        FASTQDemultiplexChanceCheck.Settings(
            engine: demultiplexEngine,
            kitID: demultiplexBarcodeSource == .builtinKit ? demultiplexKitID : nil,
            definitionPath: demultiplexBarcodeSource == .customDefinition ? auxiliaryInputURL(for: .barcodeDefinition)?.path : nil,
            location: demultiplexLocation,
            errorRate: String(format: "%.2f", demultiplexErrorRate),
            maxDistanceFrom5Prime: demultiplexMaxDistanceFrom5Prime,
            maxDistanceFrom3Prime: demultiplexMaxDistanceFrom3Prime,
            inputPaths: selectedInputURLs.map(\.path),
            minimumOverlap: demultiplexMinimumOverlap,
            allowIndels: demultiplexAllowIndels
        )
    }

    /// Whether the dialog shows Keep Unchecked Samples: with Cutadapt, exactly when preflight's predicate says it can
    /// refuse the chosen kit (`DemultiplexingPipeline.chanceCheckCanRefuseKit`), with Exact Bare Barcode, exactly when it
    /// says the read names of a chosen input carry the kit's barcodes or cannot be read (`exactBareCanRefuseReadNames`), and
    /// only for the settings it was asked.
    var showsDemultiplexKeepUncheckedSamples: Bool {
        (demultiplexEngine == .cutadapt || demultiplexEngine == .exactBareBarcode) && demultiplexChanceCheck.canRefuse
            && demultiplexChanceCheck.answered == demultiplexChanceCheckSettings
    }

    /// The choice the request carries, true only while the box shows and is ticked, so the command names the flag only then.
    var demultiplexKeepUncheckedSamplesForRun: Bool? {
        showsDemultiplexKeepUncheckedSamples && demultiplexChanceCheck.keepsUncheckedSamples ? true : nil
    }

    /// Asks preflight's predicate, off the main actor, whether it can refuse the chosen kit, and keeps the answer for the
    /// settings it asked about. An answer that comes after the settings changed is dropped.
    func refreshDemultiplexChanceCheck() async {
        let settings = demultiplexChanceCheckSettings
        let inputs = selectedInputURLs
        let (canRefuse, namesUnread) = await Task.detached(priority: .userInitiated) { () -> (Bool, Bool) in
            let refuses = await FASTQDemultiplexChanceCheck.canRefuse(settings, inputs: inputs)
            let unread = refuses ? await FASTQDemultiplexChanceCheck.exactBareNamesUnread(settings, inputs: inputs) : false
            return (refuses, unread)
        }.value
        guard !Task.isCancelled, settings == demultiplexChanceCheckSettings else { return }
        demultiplexChanceCheck.answered = settings
        demultiplexChanceCheck.canRefuse = canRefuse
        demultiplexChanceCheck.namesUnread = namesUnread
    }
}
