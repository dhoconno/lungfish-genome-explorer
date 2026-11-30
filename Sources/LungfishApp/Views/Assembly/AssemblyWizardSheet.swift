// AssemblyWizardSheet.swift - Shared managed assembly configuration UI
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import LungfishIO
import LungfishKit
import LungfishWorkflow

struct AssemblyWizardRunPresentation {
    let hasInputFiles: Bool
    let hasOutputDirectory: Bool
    let projectName: String
    let requiresManualReadTypeConfirmation: Bool
    let hasConfirmedManualReadType: Bool
    let advancedOptionsParseError: String?
    let compatibilityPresentation: AssemblyCompatibilityPresentation
    let configurationBlockingMessage: String?

    var canRun: Bool {
        guard hasInputFiles else { return false }
        guard hasOutputDirectory else { return false }
        guard !projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard !requiresManualReadTypeConfirmation || hasConfirmedManualReadType else { return false }
        guard advancedOptionsParseError == nil else { return false }
        guard compatibilityPresentation.state == .ready else { return false }
        return configurationBlockingMessage == nil
    }

    var validationMessage: String? {
        if !hasInputFiles {
            return "Select at least one FASTQ input."
        }
        if !hasOutputDirectory {
            return "No output directory is available for this assembly."
        }
        if projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Project name is required."
        }
        if requiresManualReadTypeConfirmation && !hasConfirmedManualReadType {
            return "Choose a read type before running this assembly."
        }
        if let advancedOptionsParseError {
            return advancedOptionsParseError
        }
        if let configurationBlockingMessage {
            return configurationBlockingMessage
        }
        if compatibilityPresentation.state != .ready {
            return compatibilityPresentation.message
        }
        return nil
    }

    static let checkingPackText = "Checking the Genome Assembly pack\u{2026}"

    /// The embedded wizard's line in the dialog footer (UX-SHELL-WIZARDS Q1 Table 1): the reason Run is off with any tool or pack
    /// failure after it, the checking line while the pack status loads, a read-class warning while Run is on, or nil.
    func embeddedReadinessDetail(packStatus: PluginPackStatus?, toolStatus: PackToolStatus?) -> String? {
        guard let validationMessage else {
            return compatibilityPresentation.fillStyle == .attention ? compatibilityPresentation.message : nil
        }
        if packStatus == nil, compatibilityPresentation.state == .installationRequired,
           validationMessage == compatibilityPresentation.message {
            return Self.checkingPackText
        }
        // The service copies the first not-ready tool's smoke-test failure into the pack's failure, so show it once.
        let packFailure = packStatus?.failureMessage
        let failures = [
            toolStatus.flatMap { $0.isReady ? nil : "Managed tool status: \($0.statusText)" },
            toolStatus?.smokeTestFailure, packFailure == toolStatus?.smokeTestFailure ? nil : packFailure,
        ]
        return ([validationMessage] + failures.compactMap { $0 }).joined(separator: " ")
    }
}

struct AssemblyWizardSheet: View {
    static let advancedDisclosureTitle = "Curated extra arguments"
    static let extraArgumentsFieldTitle = "Extra arguments"

    let inputFiles: [URL]
    let outputDirectory: URL?
    let initialTool: AssemblyTool
    let embeddedInOperationsDialog: Bool
    let embeddedRunTrigger: Int

    @State private var selectedTool: AssemblyTool
    @State private var selectedReadType: AssemblyReadType
    @State private var threads: Double = 4
    @State private var memoryGB: Double = 8
    @State private var minContigLength: Int
    @State private var selectedProfileID: String
    @State private var projectName: String = ""
    @State private var advancedOptionsText: String = ""
    @State private var hasConfirmedManualReadType: Bool
    @State private var multiBundleRunMode: MultiBundleRunMode = .perBundle
    @State private var showAdvanced = false
    @State private var spadesCareful = false
    @State private var spadesSkipErrorCorrection = false
    @State private var flyeMetagenomeMode = false
    @State private var hifiasmPrimaryOnly = false
    @State private var packStatus: PluginPackStatus?
    /// Flye's read-quality preselection for the input, measured once off the
    /// main actor when the sheet opens on ONT reads. Drives the Profile
    /// picker's seed, the caption beneath it, and the provenance basis.
    @State private var flyeProfileSelection: FlyeProfileSelection?

    /// Called with the built request and the multi-bundle run mode the user
    /// selected (or `.perBundle` when the picker wasn't shown, e.g. a single
    /// bundle or a long-read tool). Callers that don't care about multiple
    /// bundles (e.g. the single-bundle Reassemble sheet) can ignore the mode.
    var onRun: ((AssemblyRunRequest, MultiBundleRunMode) -> Void)?
    var onCancel: (() -> Void)?
    var onRunnerAvailabilityChange: ((Bool) -> Void)?
    /// The footer line for the Operations dialog, sent on appear and on every change (UX-SHELL-WIZARDS Q1 Table 1).
    var onReadinessDetailChange: ((String?) -> Void)?
    /// The assembler this sheet's own picker just chose, so the Operations dialog's list can follow it.
    var onToolChange: ((AssemblyTool) -> Void)?

    init(
        inputFiles: [URL],
        outputDirectory: URL?,
        initialTool: AssemblyTool = .spades,
        embeddedInOperationsDialog: Bool = false,
        embeddedRunTrigger: Int = 0,
        onRun: ((AssemblyRunRequest, MultiBundleRunMode) -> Void)? = nil,
        onCancel: (() -> Void)? = nil,
        onRunnerAvailabilityChange: ((Bool) -> Void)? = nil,
        onReadinessDetailChange: ((String?) -> Void)? = nil,
        onToolChange: ((AssemblyTool) -> Void)? = nil
    ) {
        self.onReadinessDetailChange = onReadinessDetailChange
        self.onToolChange = onToolChange
        self.inputFiles = inputFiles
        self.outputDirectory = outputDirectory
        self.initialTool = initialTool
        self.embeddedInOperationsDialog = embeddedInOperationsDialog
        self.embeddedRunTrigger = embeddedRunTrigger
        self.onRun = onRun
        self.onCancel = onCancel
        self.onRunnerAvailabilityChange = onRunnerAvailabilityChange

        let detectedReadType = Self.detectedReadType(from: inputFiles)
        _selectedTool = State(initialValue: initialTool)
        _selectedReadType = State(initialValue: detectedReadType ?? inputFiles.first.flatMap(AssemblyReadType.lengthDefault(forInputURL:)) ?? Self.defaultReadType(for: initialTool))
        _minContigLength = State(initialValue: Self.defaultMinContigLength(for: initialTool))
        _selectedProfileID = State(initialValue: Self.defaultProfileID(for: initialTool) ?? "")
        _showAdvanced = State(initialValue: AppUITestConfiguration.current.isEnabled)
        // The visible read-type picker already presents a concrete selection.
        // Treat that displayed choice as the current manual choice when
        // auto-detection is inconclusive so the outer run gating stays aligned
        // with what the user sees.
        _hasConfirmedManualReadType = State(initialValue: Self.initialManualReadTypeConfirmationState())
    }

    private var availableMemoryGB: Int {
        Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024))
    }

    private var availableCores: Int {
        ProcessInfo.processInfo.processorCount
    }

    private var inputDisplayName: String {
        guard let first = inputFiles.first else { return "No FASTQ selected" }
        if inputFiles.count == 1 {
            return first.lungfishDisplayName
        }
        return "\(inputFiles.count) FASTQ files"
    }

    private var pairedEndInfo: (forward: [URL], reverse: [URL], unpaired: [URL]) {
        detectPairedEndFiles(inputFiles)
    }

    /// Each element of `inputFiles` IS already one bundle: the sidebar
    /// selection -> `resolveFASTQOperationInputURL` pipeline collapses a
    /// selection down to one `.lungfishfastq`/`.lungfishref` bundle URL (or
    /// one loose sequence file) per selected item before the wizard ever
    /// sees it (`AppDelegate+ToolsMenu.resolveFASTQOperationInputURL`,
    /// mirrored in `MappingWizardSheet`'s C2-review-fix doc comment). A
    /// bundle's *contents* (how many physical FASTQ files it resolves to,
    /// whether they're a genuine R1/R2 pair) are not knowable here -- do NOT
    /// re-derive bundle boundaries or paired-ness by pattern-matching
    /// `_R1`/`_R2` etc. against these URLs' filenames: two distinct bundles
    /// can legitimately be named e.g. `Run1_R1.lungfishfastq` /
    /// `Run1_R2.lungfishfastq`, and matching on that would silently merge
    /// two different samples into one fabricated "pair". Per-bundle
    /// resolution and true pairedEnd detection happen later, one bundle at a
    /// time, in `lungfish-cli assemble`, which reads the bundle each run names.
    private var bundleCount: Int { inputFiles.count }

    /// This round locks the picker to `.perBundle` only: implementing true
    /// `.combined` pooling (materializing each bundle then merging via
    /// `FASTQBundleMergeService` before one assembler invocation) is a
    /// meaningfully larger change than this fix warrants, so it is deferred
    /// rather than shipped as the same silent-pooling hazard this task exists
    /// to close. See the fix-round-1 report for the explicit call-out.
    private static let multiBundleRunPolicy = MultiBundleRunPolicy(
        allowedModes: [.perBundle],
        defaultMode: .perBundle,
        lockReason: "Combining multiple bundles into one assembly run is not yet supported; each bundle assembles separately."
    )

    /// Short-read assembly tools (SPAdes/MEGAHIT/SKESA) support running N>1
    /// selected bundles independently. Gated on the selected tool, NOT on
    /// detected read type: an unclassifiable/mixed selection must still show
    /// the picker for these three tools (the read-type gate previously used
    /// here hid the picker exactly when the user most needed to see how
    /// their multi-bundle selection would be split). Long-read tools (Flye/
    /// Hifiasm) are exceptions per the multi-bundle adoption set: they
    /// already reject N>1 selections outright via `readTopologyMessage`, so
    /// no picker is shown for them and current single-input behavior is
    /// preserved.
    private var showsMultiBundleRunModePicker: Bool {
        Self.shortReadTools.contains(selectedTool) && bundleCount > 1
    }

    private static let shortReadTools: Set<AssemblyTool> = [.spades, .megahit, .skesa]

    private var detectedReadTypes: [AssemblyReadType] {
        inputFiles.compactMap(AssemblyReadType.detect(fromInputURL:))
    }

    private var compatibilityEvaluation: AssemblyCompatibilityEvaluation {
        AssemblyCompatibility.evaluate(detectedReadTypes: detectedReadTypes)
    }

    private var hasKnownAndUnknownMix: Bool {
        !detectedReadTypes.isEmpty && detectedReadTypes.count < inputFiles.count
    }

    private var readTypeIsLockedToDetection: Bool {
        compatibilityEvaluation.resolvedReadType != nil && !hasKnownAndUnknownMix && !compatibilityEvaluation.isBlocked
    }

    private var effectiveReadType: AssemblyReadType {
        AssemblyCompatibility.effectiveReadType(tool: selectedTool, readType: compatibilityEvaluation.resolvedReadType ?? selectedReadType)
    }

    private var requiresManualReadTypeConfirmation: Bool {
        compatibilityEvaluation.resolvedReadType == nil
            && compatibilityBlockingMessage == nil
    }

    private var selectedToolStatus: PackToolStatus? {
        packStatus?.toolStatuses.first { $0.requirement.id == selectedTool.rawValue }
    }

    private var packReady: Bool {
        selectedToolStatus?.environmentExists == true
    }

    private var toolReady: Bool {
        selectedToolStatus?.isReady == true
    }

    private var supportsMemoryLimit: Bool {
        AssemblyOptionCatalog.capabilityScopedControls.contains {
            $0.id == "memory-limit" && $0.applies(to: selectedTool)
        }
    }

    private var supportsMinContigLength: Bool {
        AssemblyOptionCatalog.capabilityScopedControls.contains {
            $0.id == "minimum-contig-length" && $0.applies(to: selectedTool)
        }
    }

    private var profileOptions: [AssemblyProfileOption] {
        Self.profileOptions(for: selectedTool)
    }

    /// Every assembler. A read class one does not suit is a warning, never a gate.
    private var availableTools: [AssemblyTool] { AssemblyTool.allCases }

    private var compatibilityBlockingMessage: String? {
        if let message = compatibilityEvaluation.blockingMessage {
            return message
        }
        return nil
    }

    private var readTopologyMessage: String? {
        switch effectiveReadType {
        case .illuminaShortReads:
            return nil
        case .ontReads, .pacBioHiFi:
            return inputFiles.count == 1
                ? nil
                : "\(effectiveReadType.displayName) assembly expects a single FASTQ input in v1."
        }
    }

    private var compatibilityPresentation: AssemblyCompatibilityPresentation {
        AssemblyCompatibilityPresentation(
            tool: selectedTool,
            readType: effectiveReadType,
            packReady: packReady,
            toolReady: toolReady,
            blockingMessage: compatibilityBlockingMessage ?? readTopologyMessage,
            warningMessage: AssemblyCompatibility.windowWarning(tool: selectedTool, detected: inputFiles.map(AssemblyReadType.detect(fromInputURL:)), chosenReadType: effectiveReadType)
        )
    }

    private var configurationBlockingMessage: String? {
        compatibilityBlockingMessage ?? readTopologyMessage
    }

    private var canRun: Bool {
        runPresentation.canRun
    }

    private var validationMessage: String? {
        runPresentation.validationMessage
    }

    private var embeddedReadinessDetail: String? {
        runPresentation.embeddedReadinessDetail(packStatus: packStatus, toolStatus: selectedToolStatus)
    }

    private var runPresentation: AssemblyWizardRunPresentation {
        AssemblyWizardRunPresentation(
            hasInputFiles: !inputFiles.isEmpty,
            hasOutputDirectory: outputDirectory != nil,
            projectName: projectName,
            requiresManualReadTypeConfirmation: requiresManualReadTypeConfirmation,
            hasConfirmedManualReadType: hasConfirmedManualReadType,
            advancedOptionsParseError: advancedOptionsParseError,
            compatibilityPresentation: compatibilityPresentation,
            configurationBlockingMessage: configurationBlockingMessage
        )
    }

    private var sectionPadding: CGFloat {
        embeddedInOperationsDialog ? 24 : 20
    }

    var body: some View {
        Group {
            if embeddedInOperationsDialog {
                embeddedBody
            } else {
                standaloneBody
            }
        }
        .frame(
            width: embeddedInOperationsDialog ? nil : 620,
            height: embeddedInOperationsDialog ? nil : 640
        )
        .task {
            threads = min(Double(availableCores), 8)
            memoryGB = min(Double(availableMemoryGB) * 0.75, 32)
            if let first = inputFiles.first {
                let stem = first.deletingPathExtension().lastPathComponent
                let cleaned = stem
                    .replacingOccurrences(of: "_R1", with: "")
                    .replacingOccurrences(of: "_R2", with: "")
                    .replacingOccurrences(of: "_1", with: "")
                    .replacingOccurrences(of: "_2", with: "")
                    .replacingOccurrences(of: ".lungfishfastq", with: "")
                projectName = cleaned + "_assembly"
            } else {
                projectName = "assembly"
            }

            if let first = inputFiles.first,
               Self.shouldSeedFlyeProfile(
                   inputCount: inputFiles.count,
                   initialTool: initialTool,
                   detectedReadType: Self.detectedReadType(from: inputFiles)
               ) {
                let selection = await FlyeProfileSelector.select(forInputURL: first, readType: effectiveReadType)
                flyeProfileSelection = selection
                if selectedTool == .flye {
                    selectedProfileID = selection.profileID
                }
            }

            if let stubbed = AssemblyWizardSheet.uiTestStubbedAssemblyPackStatus() {
                packStatus = stubbed
            } else {
                packStatus = await PluginPackStatusService.shared.status(forPackID: "assembly")
            }
        }
        .onAppear {
            syncSelectedToolToAvailableTools()
            onRunnerAvailabilityChange?(canRun)
            onReadinessDetailChange?(embeddedReadinessDetail)
        }
        .onChange(of: canRun) { _, newValue in
            onRunnerAvailabilityChange?(newValue)
        }
        .onChange(of: embeddedReadinessDetail) { _, detail in onReadinessDetailChange?(detail) }
        .onChange(of: availableTools) { _, _ in
            syncSelectedToolToAvailableTools()
        }
        .onChange(of: embeddedRunTrigger) { _, _ in
            guard embeddedInOperationsDialog else { return }
            performRun()
        }
        .onChange(of: selectedTool) { _, newValue in
            resetToolSpecificOptions()
            let nextProfileID = Self.seededProfileID(for: newValue, flyeSelection: flyeProfileSelection, readType: effectiveReadType) ?? ""
            if !profileOptions.map(\.id).contains(selectedProfileID) {
                selectedProfileID = nextProfileID
            } else if profileOptions.isEmpty {
                selectedProfileID = nextProfileID
            }
            if requiresManualReadTypeConfirmation
                && !AssemblyCompatibility.isSupported(tool: newValue, for: selectedReadType) {
                selectedReadType = Self.defaultReadType(for: newValue)
            }
            onToolChange?(newValue)
        }
        // The dialog moved its list to this sheet's pick and reset its readiness line, so say it again to the new closures.
        .onChange(of: initialTool) { _, _ in
            onRunnerAvailabilityChange?(canRun)
            onReadinessDetailChange?(embeddedReadinessDetail)
        }
        .onChange(of: selectedProfileID) { _, newValue in
            // SPAdes exits 67 on --careful with --isolate or --meta; the tick
            // box is disabled for those profiles and cleared on the way in.
            if selectedTool == .spades, !Self.carefulModeIsAvailable(spadesProfileID: newValue) {
                spadesCareful = false
            }
        }
        .onChange(of: selectedReadType) { _, _ in
            if !readTypeIsLockedToDetection {
                hasConfirmedManualReadType = true
            }
            if selectedTool == .flye { selectedProfileID = Self.seededProfileID(for: .flye, flyeSelection: flyeProfileSelection, readType: effectiveReadType) ?? selectedProfileID }
        }
    }

    private var standaloneBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
            Divider()
            ScrollView {
                configurationContent
            }
            .accessibilityIdentifier("assembly-configuration-scrollview")
            Divider()
            footerSection
        }
    }

    private var embeddedBody: some View {
        ScrollView {
            configurationContent
        }
        .accessibilityIdentifier("assembly-configuration-scrollview")
    }

    private var configurationContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            inputSection
            if showsMultiBundleRunModePicker {
                Divider()
                MultiBundleRunModePicker(
                    bundleCount: bundleCount,
                    policy: Self.multiBundleRunPolicy,
                    selection: $multiBundleRunMode
                )
            }
            Divider()
            primarySettingsSection
            Divider()
            advancedSettingsSection
            Divider()
            outputSection
            // Embedded, the dialog's footer line beside Run holds the readiness (UX-SHELL-WIZARDS Q1 b).
            if !embeddedInOperationsDialog {
                Divider()
                readinessSection
            }
        }
        .padding(.horizontal, sectionPadding)
        .padding(.vertical, 16)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 20))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Genome Assembly")
                    .font(.headline)
                Text("Managed assembly tools for FASTQ reads")
                    .font(.caption)
                    .foregroundStyle(Color.lungfishSecondaryText)
            }
            Spacer()
            Text(inputDisplayName)
                .font(.caption)
                .foregroundStyle(Color.lungfishSecondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, sectionPadding)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var footerSection: some View {
        HStack(spacing: 12) {
            if let validationMessage {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(Color.lungfishOrangeFallback)
                    .lineLimit(2)
            }

            Spacer()

            Button("Cancel") {
                onCancel?()
            }
            .keyboardShortcut(.cancelAction)

            Button("Run") {
                performRun()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(!canRun)
        }
        .padding(.horizontal, sectionPadding)
        .padding(.vertical, 12)
    }

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Inputs")
            labeledRow("Dataset") {
                Text(inputDisplayName)
                    .font(.body)
            }
            labeledRow("Read Layout") {
                Text(readLayoutSummary)
                    .foregroundStyle(Color.lungfishSecondaryText)
            }
            labeledRow("Detected") {
                Text(detectedReadTypeSummary)
                    .foregroundStyle(Color.lungfishSecondaryText)
            }
        }
    }

    private var primarySettingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Primary settings")

            labeledRow("Assembler") {
                Picker("Assembler", selection: $selectedTool) {
                    ForEach(availableTools, id: \.self) { tool in
                        Text(tool.displayName).tag(tool)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("assembly-assembler-picker")
            }
            optionSummary("assembler")

            labeledRow("Read Type") {
                if readTypeIsLockedToDetection {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(effectiveReadType.displayName)
                        Text(Self.lockedReadTypeCaption(detected: compatibilityEvaluation.resolvedReadType ?? effectiveReadType, tool: selectedTool))
                            .font(.caption)
                            .foregroundStyle(Color.lungfishSecondaryText)
                    }
                } else {
                    Picker("Read Type", selection: $selectedReadType) {
                        ForEach(AssemblyReadType.allCases, id: \.self) { readType in
                            Text(readType.displayName).tag(readType)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            optionSummary("read-type")

            if !profileOptions.isEmpty {
                labeledRow("Profile") {
                    Picker("Profile", selection: $selectedProfileID) {
                        ForEach(profileOptions) { option in
                            Text(option.title).tag(option.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("assembly-profile-picker")
                }
                Text(profileOptions.first(where: { $0.id == selectedProfileID })?.detail ?? "")
                    .font(.caption)
                    .foregroundStyle(Color.lungfishSecondaryText)
                if selectedTool == .flye, let flyeProfileSelection {
                    Text(flyeProfileSelection.caption)
                        .font(.caption)
                        .foregroundStyle(Color.lungfishSecondaryText)
                        .accessibilityIdentifier("assembly-profile-selection-caption")
                }
                optionSummary("profile")
            }

            labeledRow("Threads") {
                InlineNumericSliderField(
                    accessibilityTitle: "Threads", value: $threads, in: 1...Double(max(1, availableCores)))
            }
            AssemblyThreadCapNote(tool: selectedTool)
            optionSummary("threads")

            if supportsMemoryLimit {
                labeledRow("Memory Limit") {
                    InlineNumericSliderField(
                        accessibilityTitle: "Memory Limit",
                        value: $memoryGB,
                        in: 1...Double(max(1, availableMemoryGB)),
                        suffix: "GB",
                        sliderIdentifier: "assembly-memory-slider"
                    )
                }
                optionSummary("memory-limit")
            }

            if supportsMinContigLength {
                labeledRow("Min Contig") {
                    Stepper(value: $minContigLength, in: 0...1_000_000, step: 100) {
                        Text("\(minContigLength) bp")
                            .font(.system(.body, design: .monospaced))
                    }
                    .accessibilityIdentifier("assembly-min-contig-stepper")
                }
                .accessibilityIdentifier("assembly-min-contig-row")
                optionSummary("minimum-contig-length")
            }
        }
    }

    private var advancedSettingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Advanced settings")

            DisclosureGroup(Self.advancedDisclosureTitle, isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 12) {
                    switch selectedTool {
                    case .spades:
                        Toggle("Careful mode", isOn: $spadesCareful)
                            .accessibilityIdentifier("assembly-spades-careful-toggle")
                            .disabled(!Self.carefulModeIsAvailable(spadesProfileID: selectedProfileID))
                        if let caption = Self.carefulModeCaption(spadesProfileID: selectedProfileID) {
                            Text(caption)
                                .font(.caption)
                                .foregroundStyle(Color.lungfishSecondaryText)
                                .accessibilityIdentifier("assembly-spades-careful-caption")
                        }
                        Toggle("Skip error correction", isOn: $spadesSkipErrorCorrection)
                    case .flye:
                        Toggle("Metagenome mode", isOn: $flyeMetagenomeMode)
                            .accessibilityIdentifier("assembly-flye-metagenome-toggle")
                    case .hifiasm:
                        Toggle("Primary contigs only", isOn: $hifiasmPrimaryOnly)
                            .accessibilityIdentifier("assembly-hifiasm-primary-only-toggle")
                    case .megahit, .skesa:
                        EmptyView()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.extraArgumentsFieldTitle)
                            .font(.subheadline.weight(.medium))
                        TextField("--meta --tmp-dir '/Volumes/Fast Scratch'", text: $advancedOptionsText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                        Text("Additional command line options passed to \(selectedTool.displayName).")
                            .font(.caption)
                            .foregroundStyle(Color.lungfishSecondaryText)
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Output")

            labeledRow("Project Name") {
                TextField("assembly", text: $projectName)
                    .textFieldStyle(.roundedBorder)
            }
            optionSummary("project-name")

            labeledRow("Output Folder") {
                Text(outputDirectory?.path ?? "No output directory")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(outputDirectory == nil ? Color.lungfishOrangeFallback : Color.lungfishSecondaryText)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            optionSummary("output-location")
        }
    }

    private var readinessSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Readiness")

            // The card is sized by its text. A shape with the text as an
            // overlay has no height of its own, so it collapsed to a thin bar
            // with the readiness message drawn over its top edge.
            VStack(alignment: .leading, spacing: 8) {
                Text(compatibilityPresentation.message)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .accessibilityIdentifier("assembly-readiness-message")

                if let toolStatus = selectedToolStatus {
                    Text("Managed tool status: \(toolStatus.statusText)")
                        .font(.caption)
                        .foregroundStyle(Color.lungfishSecondaryText)
                    if let failure = toolStatus.smokeTestFailure {
                        Text(failure)
                            .font(.caption)
                            .foregroundStyle(Color.lungfishOrangeFallback)
                    }
                } else {
                    Text("Managed tool status: checking Genome Assembly pack.")
                        .font(.caption)
                        .foregroundStyle(Color.lungfishSecondaryText)
                }

                if let failure = packStatus?.failureMessage {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(Color.lungfishOrangeFallback)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(compatibilityPresentation.fillStyle.fillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.lungfishStroke, lineWidth: 1)
            )

            if let validationMessage, compatibilityPresentation.state == .ready {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(Color.lungfishOrangeFallback)
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.lungfishSecondaryText)
    }

    private func labeledRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.medium))
            content()
        }
    }

    private func optionSummary(_ optionID: String) -> some View {
        let summary = optionSummaryText(for: optionID)
        return Group {
            if let summary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(Color.lungfishSecondaryText)
            }
        }
    }

    private func optionSummaryText(for optionID: String) -> String? {
        AssemblyOptionCatalog.sections(for: selectedTool)
            .shared
            .first(where: { $0.id == optionID })?.summary
        ?? AssemblyOptionCatalog.sections(for: selectedTool)
            .capabilityScoped
            .first(where: { $0.id == optionID })?.summary
    }

    private var detectedReadTypeSummary: String {
        if let blockingMessage = compatibilityBlockingMessage {
            return blockingMessage
        }
        if let detected = compatibilityEvaluation.resolvedReadType {
            return detected.displayName
        }
        return Self.detectedReadTypeSummary(
            compatibilityBlockingMessage: compatibilityBlockingMessage,
            resolvedReadType: compatibilityEvaluation.resolvedReadType
        )
    }

    private var readLayoutSummary: String {
        Self.readLayoutSummary(
            readType: effectiveReadType,
            pairedEndInfo: pairedEndInfo,
            recordedPairingModes: inputFiles.map(FASTQPairingModeResolver.bundlePairingMode(for:))
        )
    }

    /// The read-layout caption. A paired import is stored as ONE interleaved
    /// file inside its bundle, so a single bundle whose metadata records
    /// `interleaved` is captioned as pairs; `lungfish-cli assemble` verifies
    /// the records before choosing `--12` / `--use_paired_ends`.
    static func readLayoutSummary(
        readType: AssemblyReadType,
        pairedEndInfo: (forward: [URL], reverse: [URL], unpaired: [URL]),
        recordedPairingModes: [IngestionMetadata.PairingMode?]
    ) -> String {
        if readType != .illuminaShortReads {
            return "Single-input long-read assembly"
        }
        if pairedEndInfo.forward.count == 1,
           pairedEndInfo.reverse.count == 1,
           pairedEndInfo.unpaired.isEmpty {
            return "Paired-end Illumina reads"
        }
        if recordedPairingModes.count == 1, recordedPairingModes.first == .interleaved {
            return "Interleaved paired-end Illumina reads (pairs verified against the records at run time)"
        }
        return "Single-end or pre-grouped Illumina reads"
    }

    private func performRun() {
        guard canRun, let request = buildRequest() else { return }
        let effectiveMode = showsMultiBundleRunModePicker ? multiBundleRunMode : .perBundle
        onRun?(request, effectiveMode)
    }

    private func buildRequest() -> AssemblyRunRequest? {
        guard let outputDirectory else { return nil }

        let projectName = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairedEnd =
            effectiveReadType == .illuminaShortReads
            && !pairedEndInfo.forward.isEmpty
            && pairedEndInfo.forward.count == pairedEndInfo.reverse.count
            && pairedEndInfo.unpaired.isEmpty

        return AssemblyRunRequest(
            tool: selectedTool,
            readType: effectiveReadType,
            inputURLs: inputFiles,
            projectName: projectName,
            outputDirectory: outputDirectory,
            pairedEnd: pairedEnd,
            threads: Int(threads),
            memoryGB: supportsMemoryLimit ? Int(memoryGB) : nil,
            minContigLength: supportsMinContigLength ? minContigLength : nil,
            selectedProfileID: selectedProfileID.isEmpty ? nil : selectedProfileID,
            extraArguments: curatedAdvancedArguments + parsedAdvancedOptions,
            profileSelectionBasis: Self.profileSelectionBasis(
                for: selectedTool,
                selectedProfileID: selectedProfileID,
                flyeSelection: flyeProfileSelection
            )
        )
    }

    private var curatedAdvancedArguments: [String] {
        Self.curatedAdvancedArguments(
            for: selectedTool,
            spadesCareful: spadesCareful,
            spadesSkipErrorCorrection: spadesSkipErrorCorrection,
            flyeMetagenomeMode: flyeMetagenomeMode,
            hifiasmPrimaryOnly: hifiasmPrimaryOnly,
            spadesProfileID: selectedProfileID.isEmpty ? nil : selectedProfileID
        )
    }

    /// Whether the Careful mode tick box is enabled for the SPAdes profile.
    static func carefulModeIsAvailable(spadesProfileID: String) -> Bool {
        SPAdesCarefulModeCompatibility.supportsCareful(
            profileID: spadesProfileID.isEmpty ? nil : spadesProfileID
        )
    }

    /// The caption under a disabled Careful mode tick box, or `nil`.
    static func carefulModeCaption(spadesProfileID: String) -> String? {
        SPAdesCarefulModeCompatibility.unavailableCaption(
            profileID: spadesProfileID.isEmpty ? nil : spadesProfileID
        )
    }

    private var parsedAdvancedOptions: [String] {
        (try? AdvancedCommandLineOptions.parse(advancedOptionsText)) ?? []
    }

    private var advancedOptionsParseError: String? {
        do {
            _ = try AdvancedCommandLineOptions.parse(advancedOptionsText)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func detectPairedEndFiles(_ urls: [URL]) -> (forward: [URL], reverse: [URL], unpaired: [URL]) {
        let patterns: [(String, String)] = [
            ("_R1", "_R2"),
            ("_1.", "_2."),
            ("_r1", "_r2"),
            ("_forward", "_reverse"),
        ]

        var forward: [URL] = []
        var reverse: [URL] = []
        var matched = Set<URL>()

        for url in urls {
            guard !matched.contains(url) else { continue }
            let name = url.lastPathComponent

            for (p1, p2) in patterns {
                if name.contains(p1) {
                    let pairName = name.replacingOccurrences(of: p1, with: p2)
                    if let pair = urls.first(where: { $0.lastPathComponent == pairName }) {
                        forward.append(url)
                        reverse.append(pair)
                        matched.insert(url)
                        matched.insert(pair)
                        break
                    }
                } else if name.contains(p2) {
                    let pairName = name.replacingOccurrences(of: p2, with: p1)
                    if let pair = urls.first(where: { $0.lastPathComponent == pairName }) {
                        forward.append(pair)
                        reverse.append(url)
                        matched.insert(url)
                        matched.insert(pair)
                        break
                    }
                }
            }
        }

        let unpaired = urls.filter { !matched.contains($0) }
        return (forward, reverse, unpaired)
    }

    private static func detectedReadType(from inputFiles: [URL]) -> AssemblyReadType? {
        AssemblyCompatibility.evaluate(
            detectedReadTypes: inputFiles.compactMap(AssemblyReadType.detect(fromInputURL:))
        ).resolvedReadType
    }

    static func initialManualReadTypeConfirmationState() -> Bool {
        true
    }

    /// The note under the Read Type row while the detection fixes it. The row shows the read type the picked tool runs,
    /// so a tool that does not take the detected reads says why (ruling UX-b ASSEMBLY-FLYE-PICK-READ-TYPE-CONFLICT).
    static func lockedReadTypeCaption(detected: AssemblyReadType, tool: AssemblyTool) -> String {
        let effective = AssemblyCompatibility.effectiveReadType(tool: tool, readType: detected)
        guard effective != detected else { return "Locked from FASTQ header detection." }
        return "\(tool.displayName) takes \(effective == .illuminaShortReads ? "short" : "long") reads, so it reads these as \(effective.displayName)."
    }

    static func detectedReadTypeSummary(
        compatibilityBlockingMessage: String?,
        resolvedReadType: AssemblyReadType?
    ) -> String {
        if let compatibilityBlockingMessage {
            return compatibilityBlockingMessage
        }
        if let resolvedReadType {
            return resolvedReadType.displayName
        }
        return "No single read class detected. Review the selected read type below."
    }

    static func profileOptions(for tool: AssemblyTool) -> [AssemblyProfileOption] {
        switch tool {
        case .spades:
            return [
                AssemblyProfileOption(id: "isolate", title: "Isolate", detail: "Conservative short-read isolate assembly."),
                AssemblyProfileOption(id: "meta", title: "Meta", detail: "Metagenome assembly for mixed short-read data."),
                AssemblyProfileOption(id: "plasmid", title: "Plasmid", detail: "Plasmid-focused short-read assembly."),
            ]
        case .megahit:
            return [
                AssemblyProfileOption(id: "", title: "Default", detail: "Balanced short-read assembly."),
                AssemblyProfileOption(id: "meta-sensitive", title: "Meta Sensitive", detail: "Higher-sensitivity metagenome preset."),
                AssemblyProfileOption(id: "meta-large", title: "Meta Large", detail: "Preset for larger metagenome assemblies."),
            ]
        case .skesa:
            return []
        case .flye:
            return [
                AssemblyProfileOption(id: "nano-hq", title: "Nano HQ", detail: "High-quality ONT reads."),
                AssemblyProfileOption(id: "nano-raw", title: "Nano Raw", detail: "Raw ONT reads."),
                AssemblyProfileOption(id: "nano-corr", title: "Nano Corrected", detail: "Corrected ONT reads."),
                AssemblyProfileOption(id: "pacbio-hifi", title: "PacBio HiFi", detail: "PacBio HiFi/CCS reads."),
                AssemblyProfileOption(id: "pacbio-raw", title: "PacBio CLR", detail: "PacBio subreads (CLR)."),
            ]
        case .hifiasm:
            return [
                .init(id: "diploid", title: "Diploid", detail: "Default diploid assembly."),
                .init(id: "haploid-viral", title: "Haploid/Viral", detail: "Single-haplotype assembly for haploid or viral genomes."),
            ]
        }
    }

    /// `spadesProfileID` drops `--careful` for a profile SPAdes rejects it
    /// with (isolate, meta), so a stale tick never reaches the command line.
    static func curatedAdvancedArguments(
        for tool: AssemblyTool,
        spadesCareful: Bool,
        spadesSkipErrorCorrection: Bool,
        flyeMetagenomeMode: Bool,
        hifiasmPrimaryOnly: Bool,
        spadesProfileID: String? = nil
    ) -> [String] {
        var arguments: [String] = []
        switch tool {
        case .spades:
            if spadesCareful, SPAdesCarefulModeCompatibility.supportsCareful(profileID: spadesProfileID) {
                arguments.append("--careful")
            }
            if spadesSkipErrorCorrection {
                arguments.append("--only-assembler")
            }
        case .flye:
            if flyeMetagenomeMode {
                arguments.append("--meta")
            }
        case .hifiasm:
            if hifiasmPrimaryOnly {
                arguments.append("--primary")
            }
        case .megahit, .skesa:
            break
        }
        return arguments
    }

    static func defaultProfileID(for tool: AssemblyTool) -> String? {
        switch tool {
        case .spades:
            return "isolate"
        case .megahit:
            return ""
        case .skesa:
            return nil
        case .flye:
            return FlyeProfileSelector.fallbackProfileID
        case .hifiasm:
            return "diploid"
        }
    }

    /// The profile the picker opens on. Flye takes the read-quality
    /// preselection when one was measured; every other tool keeps its
    /// catalog default.
    static func seededProfileID(for tool: AssemblyTool, flyeSelection: FlyeProfileSelection?, readType: AssemblyReadType? = nil) -> String? {
        if tool == .flye, let profileID = FlyeProfileSelector.profileID(forReadType: readType) { return profileID }
        if tool == .flye, let flyeSelection {
            return flyeSelection.profileID
        }
        return defaultProfileID(for: tool)
    }

    /// Read quality is measured only when Flye could plausibly run: one input
    /// that is ONT or that the sheet was opened for Flye on. Illumina or
    /// multi-bundle selections never touch the FASTQ.
    static func shouldSeedFlyeProfile(
        inputCount: Int,
        initialTool: AssemblyTool,
        detectedReadType: AssemblyReadType?
    ) -> Bool {
        inputCount == 1 && (initialTool == .flye || detectedReadType == .ontReads)
    }

    /// Provenance text for the profile the run will use, or nil when the
    /// profile did not come from the read-quality rule.
    static func profileSelectionBasis(
        for tool: AssemblyTool,
        selectedProfileID: String,
        flyeSelection: FlyeProfileSelection?
    ) -> String? {
        guard tool == .flye, let flyeSelection else { return nil }
        return flyeSelection.provenanceBasis(appliedProfileID: selectedProfileID.isEmpty ? nil : selectedProfileID)
    }

    private static func defaultReadType(for tool: AssemblyTool) -> AssemblyReadType {
        switch tool {
        case .spades, .megahit, .skesa:
            return .illuminaShortReads
        case .flye:
            return .ontReads
        case .hifiasm:
            return .pacBioHiFi
        }
    }

    static func defaultMinContigLength(for tool: AssemblyTool) -> Int {
        switch tool {
        case .spades, .megahit, .skesa:
            return 0
        case .flye, .hifiasm:
            return 0
        }
    }

    /// In UI test deterministic mode, return a fully ready stub pack status so
    /// the dialog never blocks on long-running conda smoke tests. Real tool
    /// dispatch is replaced by `AppUITestAssemblyBackend` so the stub is safe.
    static func uiTestStubbedAssemblyPackStatus() -> PluginPackStatus? {
        guard AppUITestConfiguration.current.isEnabled,
              AppUITestConfiguration.current.backendMode == .deterministic,
              let pack = PluginPack.builtInPack(id: "assembly")
        else { return nil }

        let toolStatuses = pack.toolRequirements.map { requirement in
            PackToolStatus(
                requirement: requirement,
                environmentExists: true,
                missingExecutables: [],
                smokeTestFailure: nil,
                storageUnavailablePath: nil
            )
        }
        return PluginPackStatus(
            pack: pack,
            state: .ready,
            toolStatuses: toolStatuses,
            failureMessage: nil
        )
    }

    private func resetToolSpecificOptions() {
        spadesCareful = false
        spadesSkipErrorCorrection = false
        flyeMetagenomeMode = false
        hifiasmPrimaryOnly = false
        advancedOptionsText = ""
    }

    private func syncSelectedToolToAvailableTools() {
        guard !availableTools.isEmpty else { return }
        guard !availableTools.contains(selectedTool) else { return }
        selectedTool = availableTools[0]
    }
}

struct AssemblyProfileOption: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
}
