// FASTQOperationDialogState+AmpliconDownsample.swift - The settings, request and panes of Downsample per Amplicon
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import SwiftUI
import LungfishIO
import LungfishKit
import LungfishOperations
import LungfishWorkflow

/// What the person set in the Downsample per Amplicon pane. Blank advanced fields write no flag.
struct AmpliconDownsampleDialogSettings: Equatable {
    var cap: Int? = AmpliconDownsamplingDefaults.cap
    var seed: Int? = Int(AmpliconDownsamplingDefaults.seed)
    var threads: Int? = AmpliconDownsamplingDefaults.threads
    var platform: AmpliconPlatformChoice?
    var dropLowQualityFirst = true
    var minimumMeanQuality: Double?
    var identity: Double?
    var clusterCoverage: Double?
    var readsToCluster: Int?
    var rescueRounds: Int?
    var unassigned: AmpliconUnassignedChoice = .cap
    var primerSchemeName: String?
    var referencePath: String?
    var advancedOptionsExpanded = false
    /// Set once the pane offered the project's scheme, so a person who clears it keeps de novo.
    var schemeSuggestionOffered = false
    /// The scheme folder the person chose with Choose Scheme, listed with the project's schemes (review SF3).
    var browsedScheme: AmpliconDownsampleBrowsedScheme?
    /// The readiness line after Choose Scheme was given a folder that is no scheme, until the next pick.
    var schemeFolderMessage: String?
}

/// A primer scheme folder chosen with Choose Scheme. Two are the same when they come from the same folder.
struct AmpliconDownsampleBrowsedScheme: Equatable {
    let folder: URL
    let bundle: PrimerSchemeBundle

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.folder == rhs.folder }
}

/// Oxford Nanopore reads are never grouped de novo (R-BIO-2 item 2). In the sandbox runs the de novo bins of ONT
/// reads mixed unrelated amplicons, so a capped bin of two amplicons gave each about half its depth.
enum AmpliconDownsampleONTRule {
    /// The tool's readiness line while ONT reads have no primer scheme.
    static let deNovoRefusal = "De novo amplicon bins are not validated for Oxford Nanopore reads. In tests they mixed unrelated amplicons. Choose a primer scheme and its reference sequence to downsample these reads."
    /// The import sheet's line under its box, which is off for ONT reads since the sheet has no primer scheme input.
    static let importRefusal = "De novo amplicon bins are not validated for Oxford Nanopore reads. In tests they mixed unrelated amplicons. After import, run Downsample per Amplicon from Search & Subsetting with a primer scheme."
    /// The words when Choose Scheme was given a folder that is no primer scheme (review SF3).
    static let notASchemeFolder = "That folder is not a primer scheme. Choose a .lungfishprimers folder."
}

/// The primer scheme a project names, when the app holds it (R-BIO-1 acceptance, section 4). A project names a
/// scheme by holding a primer scheme bundle of the same name as a built-in one, such as ARTIC SARS-CoV-2 V5.3.2.
/// With no such scheme the reads are grouped de novo.
enum AmpliconDownsampleSchemeSuggestion {
    static func scheme(projectSchemes: [PrimerSchemeBundle], builtIn: [PrimerSchemeBundle]) -> PrimerSchemeBundle? {
        let builtInNames = Set(builtIn.map(\.manifest.name))
        return projectSchemes.first { builtInNames.contains($0.manifest.name) }
    }

    /// The hint under the Primer Scheme picker when the pane chose the project's scheme.
    static func hint(for scheme: PrimerSchemeBundle) -> String {
        "This project uses \(scheme.manifest.displayName), so reads are grouped by its amplicons. Clear the primer scheme to group reads by similarity."
    }
}

extension FASTQOperationDialogState {
    /// Built-in schemes first, then the project's, as the Primer Scheme picker lists them.
    var ampliconDownsampleSchemes: (builtIn: [PrimerSchemeBundle], project: [PrimerSchemeBundle]) {
        var project = projectURL.map(PrimerSchemesFolder.listBundles(in:)) ?? []
        if let browsed = ampliconDownsampleSettings.browsedScheme?.bundle {
            project.removeAll { $0.manifest.name == browsed.manifest.name }
            project.insert(browsed, at: 0)
        }
        return (BuiltInPrimerSchemeService.listBuiltInSchemes(), project)
    }

    /// The platform the run uses: the one read from the headers, or the Platform picker's when detection fails.
    var ampliconDownsampleEffectivePlatform: AmpliconPlatformChoice? {
        ampliconDownsampleDetectedPlatform ?? ampliconDownsampleSettings.platform
    }

    /// Whether the reads need a primer scheme, which holds for Oxford Nanopore reads (R-BIO-2 item 2).
    var ampliconDownsampleNeedsPrimerScheme: Bool { ampliconDownsampleEffectivePlatform == .ont }

    /// The built-in-named scheme the project itself holds, which is the hint's subject. A scheme the person chose
    /// with Choose Scheme is their pick and never the project's.
    var ampliconDownsampleProjectScheme: PrimerSchemeBundle? {
        let schemes = ampliconDownsampleSchemes
        let browsedName = ampliconDownsampleSettings.browsedScheme?.bundle.manifest.name
        return AmpliconDownsampleSchemeSuggestion.scheme(
            projectSchemes: schemes.project.filter { $0.manifest.name != browsedName }, builtIn: schemes.builtIn
        )
    }

    /// A pick in the Primer Scheme picker. It clears the line a folder that is no scheme left.
    func selectAmpliconDownsampleScheme(_ name: String?) {
        ampliconDownsampleSettings.primerSchemeName = name
        ampliconDownsampleSettings.schemeFolderMessage = nil
    }

    /// Loads the folder the person chose with Choose Scheme. A scheme joins the picker's project list and is
    /// selected. Any other folder says so on the readiness line (review SF3).
    func chooseAmpliconDownsampleSchemeFolder(_ folder: URL) {
        guard let bundle = try? PrimerSchemeBundle.load(from: folder) else {
            ampliconDownsampleSettings.schemeFolderMessage = AmpliconDownsampleONTRule.notASchemeFolder
            return
        }
        ampliconDownsampleSettings.browsedScheme = AmpliconDownsampleBrowsedScheme(folder: folder, bundle: bundle)
        selectAmpliconDownsampleScheme(bundle.manifest.name)
        ampliconDownsampleSettings.advancedOptionsExpanded = true
    }

    var ampliconDownsampleSelectedScheme: PrimerSchemeBundle? {
        guard let name = ampliconDownsampleSettings.primerSchemeName else { return nil }
        let schemes = ampliconDownsampleSchemes
        return (schemes.project + schemes.builtIn).first { $0.manifest.name == name }
    }

    /// Where ``ampliconDownsampleEffectivePlatform`` came from: the bundle's record when it names the same platform,
    /// the app's own reading of the headers, or the Platform picker. Nil while the app holds no platform.
    var ampliconDownsamplePlatformOrigin: AmpliconPlatformOrigin? {
        if let detected = ampliconDownsampleDetectedPlatform {
            return ampliconDownsampleRecordedPlatform == detected ? .bundleMetadata : .appDetection
        }
        return ampliconDownsampleSettings.platform == nil ? nil : .toolPicker
    }

    /// The platform every selected bundle records (FASTQOperationOutputImporter+SourcePlatform.swift), or nil when
    /// one records none or they differ.
    var ampliconDownsampleRecordedPlatform: AmpliconPlatformChoice? {
        let recorded = selectedInputURLs.map { url -> AmpliconPlatformChoice? in
            guard let fastq = FASTQBundle.resolvePrimaryFASTQURL(for: url),
                  let record = FASTQMetadataStore.platformRecord(for: fastq) else { return nil }
            if let readType = record.assemblyReadType {
                switch AssemblyReadType(persistedReadType: readType) {
                case .illuminaShortReads: return .illumina
                case .ontReads: return .ont
                case .pacBioHiFi, nil: return nil
                }
            }
            switch record.sequencingPlatform {
            case .illumina, .element, .mgi: return .illumina
            case .oxfordNanopore: return .ont
            default: return nil
            }
        }
        guard let first = recorded.first, let platform = first, recorded.allSatisfy({ $0 == platform }) else { return nil }
        return platform
    }

    /// The platform read from the read headers, or nil when detection fails and the picker shows.
    var ampliconDownsampleDetectedPlatform: AmpliconPlatformChoice? {
        switch detectedAssemblyReadType {
        case .illuminaShortReads: return .illumina
        case .ontReads: return .ont
        case .pacBioHiFi, nil: return nil
        }
    }

    /// The request the pane's settings make, or nil while a setting is wrong.
    var ampliconDownsampleLaunchRequest: FASTQOperationLaunchRequest? {
        guard ampliconDownsampleValidationMessage == nil, let request = ampliconDownsampleRequest else { return nil }
        return .derivative(request: .ampliconDownsample(request), inputURLs: selectedInputURLs, outputMode: .perInput)
    }

    var ampliconDownsampleRequest: FASTQAmpliconDownsampleRequest? {
        let settings = ampliconDownsampleSettings
        guard let cap = settings.cap, cap > 0, let seed = settings.seed, seed >= 0,
              let threads = settings.threads, threads > 0 else { return nil }
        var request = FASTQAmpliconDownsampleRequest(cap: cap, seed: UInt64(seed), threads: threads)
        // The platform the app holds always reaches the command (R-PLAT-1 Q2). With none, the command reads the reads.
        request.platform = ampliconDownsampleEffectivePlatform
        request.platformOrigin = ampliconDownsamplePlatformOrigin
        request.dropLowQualityFirst = settings.dropLowQualityFirst
        request.minimumMeanQuality = settings.minimumMeanQuality
        request.identity = settings.identity
        request.clusterCoverage = settings.clusterCoverage
        request.readsToCluster = settings.readsToCluster
        request.rescueRounds = settings.rescueRounds
        request.unassigned = settings.unassigned
        if let scheme = ampliconDownsampleSelectedScheme, let reference = settings.referencePath {
            request.primerBEDPath = scheme.bedURL.path
            request.referencePath = reference
        }
        return request
    }

    /// The footer's readiness line, one fault at a time (P-UX F3).
    var ampliconDownsampleValidationMessage: String? {
        let settings = ampliconDownsampleSettings
        guard let cap = settings.cap, cap > 0 else { return "Enter a positive number of reads per amplicon." }
        guard let seed = settings.seed, seed >= 0 else { return "Enter a whole number for the seed." }
        guard let threads = settings.threads, threads > 0 else { return "Enter a positive thread count." }
        if !selectedInputURLs.allSatisfy(FASTQBundle.isBundleURL) {
            return "Choose FASTQ datasets from the sidebar. Downsample per Amplicon writes its result inside each dataset."
        }
        if let identity = settings.identity, !(identity > 0 && identity <= 1) {
            return "Enter an identity between 0 and 1."
        }
        if let coverage = settings.clusterCoverage, !(coverage > 0 && coverage <= 1) {
            return "Enter a cluster coverage between 0 and 1."
        }
        // A Phred mean quality runs from 0 to 93. The test refuses NaN and infinity too (review B1).
        if settings.dropLowQualityFirst, let quality = settings.minimumMeanQuality, !(quality >= 0 && quality <= 93) {
            return "Enter a minimum mean quality from 0 to 93."
        }
        if let reads = settings.readsToCluster, reads <= 0 { return "Enter a positive number of reads to cluster." }
        if let rounds = settings.rescueRounds, rounds < 0 { return "Enter zero or more rescue rounds." }
        if let message = settings.schemeFolderMessage { return message }
        let scheme = ampliconDownsampleSelectedScheme
        if scheme == nil, ampliconDownsampleNeedsPrimerScheme { return AmpliconDownsampleONTRule.deNovoRefusal }
        if scheme != nil, settings.referencePath == nil {
            return "Select a reference sequence for this primer scheme."
        }
        return nil
    }

    /// Offers the project's scheme once, the first time the pane shows (R-BIO-1 acceptance, section 4). Reads that
    /// need a scheme open Advanced Options, where the Primer Scheme picker is (R-BIO-2 item 2).
    func offerAmpliconDownsampleScheme() {
        guard !ampliconDownsampleSettings.schemeSuggestionOffered else { return }
        ampliconDownsampleSettings.schemeSuggestionOffered = true
        if ampliconDownsampleNeedsPrimerScheme { ampliconDownsampleSettings.advancedOptionsExpanded = true }
        guard ampliconDownsampleSettings.primerSchemeName == nil else { return }
        let schemes = ampliconDownsampleSchemes
        if let scheme = AmpliconDownsampleSchemeSuggestion.scheme(projectSchemes: schemes.project, builtIn: schemes.builtIn) {
            ampliconDownsampleSettings.primerSchemeName = scheme.manifest.name
            ampliconDownsampleSettings.advancedOptionsExpanded = true
        }
    }
}

/// Reads per Amplicon, its info button and the Platform caption (plan GUI, Primary settings).
struct AmpliconDownsamplePrimarySettings: View {
    @Bindable var state: FASTQOperationDialogState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Reads per Amplicon").frame(width: 140, alignment: .leading)
                TextField("", text: AmpliconDownsampleBindings.int($state.ampliconDownsampleSettings.cap))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 120)
                LungfishInfoButtonView(LungfishHelpContent.fastqAmpliconDownsampleAbout, about: "per-amplicon downsampling")
            }
            .lungfishHelp(LungfishHelpContent.fastqAmpliconReadsPerAmplicon)
            if let detected = state.ampliconDownsampleDetectedPlatform {
                Text("Platform: \(detected.title) (from read headers)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Platform", selection: $state.ampliconDownsampleSettings.platform) {
                    Text("Choose a platform").tag(AmpliconPlatformChoice?.none)
                    ForEach(AmpliconPlatformChoice.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .frame(maxWidth: 320)
            }
            Text("Runs once per bundle. The result is added inside each dataset.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        // A platform picked as Oxford Nanopore opens Advanced Options, where the Primer Scheme picker is.
        .onChange(of: state.ampliconDownsampleNeedsPrimerScheme) { _, needsScheme in
            if needsScheme { state.ampliconDownsampleSettings.advancedOptionsExpanded = true }
        }
    }
}

/// The closed Advanced Options of Downsample per Amplicon, which keeps its open state as MAFFT does.
struct AmpliconDownsampleAdvancedSettings: View {
    @Bindable var state: FASTQOperationDialogState

    var body: some View {
        DisclosureGroup("Advanced Options", isExpanded: $state.ampliconDownsampleSettings.advancedOptionsExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                field("Seed", AmpliconDownsampleBindings.int($state.ampliconDownsampleSettings.seed), LungfishHelpContent.fastqSeed)
                schemeControls
                field("Cluster Identity", AmpliconDownsampleBindings.double($state.ampliconDownsampleSettings.identity),
                      LungfishHelpContent.fastqAmpliconClusterIdentity)
                field("Cluster Coverage", AmpliconDownsampleBindings.double($state.ampliconDownsampleSettings.clusterCoverage),
                      LungfishHelpContent.fastqAmpliconClusterCoverage)
                HStack(spacing: 12) {
                    field("Reads to Cluster", AmpliconDownsampleBindings.int($state.ampliconDownsampleSettings.readsToCluster),
                          LungfishHelpContent.fastqAmpliconReadsToCluster)
                    field("Rescue Rounds", AmpliconDownsampleBindings.int($state.ampliconDownsampleSettings.rescueRounds),
                          LungfishHelpContent.fastqAmpliconRescueRounds)
                }
                HStack(spacing: 12) {
                    Toggle("Drop Low-Quality Reads First", isOn: $state.ampliconDownsampleSettings.dropLowQualityFirst)
                        .lungfishHelp(LungfishHelpContent.fastqAmpliconDropLowQuality)
                    TextField(qualityPlaceholder, text: AmpliconDownsampleBindings.double($state.ampliconDownsampleSettings.minimumMeanQuality))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 80)
                        .disabled(!state.ampliconDownsampleSettings.dropLowQualityFirst)
                        .accessibilityLabel("Minimum Mean Quality")
                }
                Picker("Unassigned Reads", selection: $state.ampliconDownsampleSettings.unassigned) {
                    ForEach(AmpliconUnassignedChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .frame(maxWidth: 360)
                field("Threads", AmpliconDownsampleBindings.int($state.ampliconDownsampleSettings.threads), LungfishHelpContent.fastqThreads)
            }
            .padding(.top, 4)
        }
        .onAppear { state.offerAmpliconDownsampleScheme() }
    }

    /// The Minimum Mean Quality placeholder shows the detected or picked platform's default (R2-UX C4).
    private var qualityPlaceholder: String {
        let platform = state.ampliconDownsampleDetectedPlatform ?? state.ampliconDownsampleSettings.platform
        return platform.map { FASTQAmpliconDownsampleRequest.number($0.defaultMinimumMeanQuality) } ?? ""
    }

    @ViewBuilder private var schemeControls: some View {
        let schemes = state.ampliconDownsampleSchemes
        PrimerSchemePickerView(
            builtIn: schemes.builtIn,
            projectLocal: schemes.project,
            selectedSchemeID: Binding(
                get: { state.ampliconDownsampleSettings.primerSchemeName },
                set: { state.selectAmpliconDownsampleScheme($0) }
            ),
            onBrowse: { chooseSchemeFolder() }
        )
        .lungfishHelp(LungfishHelpContent.fastqAmpliconPrimerScheme)
        if state.ampliconDownsampleNeedsPrimerScheme, state.ampliconDownsampleSelectedScheme == nil {
            Text(AmpliconDownsampleONTRule.deNovoRefusal)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let scheme = state.ampliconDownsampleSelectedScheme {
            if state.ampliconDownsampleProjectScheme?.manifest.name == scheme.manifest.name {
                Text(AmpliconDownsampleSchemeSuggestion.hint(for: scheme))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Choose Reference Sequence…") { chooseReference() }
                Text(state.ampliconDownsampleSettings.referencePath.map { ($0 as NSString).lastPathComponent } ?? "No reference sequence")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>, _ help: LungfishHelpContent.HelpItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).frame(width: 140, alignment: .leading)
            TextField("", text: text).textFieldStyle(.roundedBorder).frame(maxWidth: 120)
        }
        .lungfishHelp(help)
    }

    /// Both panels open without blocking (`begin`), as AppKitConcurrencyModalSafetyTests requires.
    private func chooseReference() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the reference sequence of this primer scheme."
        let state = state
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            state.ampliconDownsampleSettings.referencePath = url.path
        }
    }

    /// Choose Scheme opens a folder panel for a `.lungfishprimers` folder, as the BAM primer trim does.
    private func chooseSchemeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a primer scheme folder (.lungfishprimers)."
        let state = state
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            state.chooseAmpliconDownsampleSchemeFolder(url)
        }
    }
}

/// Text bindings for optional numbers, where a blank field is nil.
enum AmpliconDownsampleBindings {
    static func int(_ value: Binding<Int?>) -> Binding<String> {
        Binding(get: { value.wrappedValue.map(String.init) ?? "" },
                set: { value.wrappedValue = Int($0.trimmingCharacters(in: .whitespaces)) })
    }

    static func double(_ value: Binding<Double?>) -> Binding<String> {
        Binding(get: { value.wrappedValue.map(FASTQAmpliconDownsampleRequest.number) ?? "" },
                set: { value.wrappedValue = Double($0.trimmingCharacters(in: .whitespaces)) })
    }
}
