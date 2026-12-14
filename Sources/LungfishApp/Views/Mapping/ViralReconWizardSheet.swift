import SwiftUI
import LungfishCore
import LungfishIO
import LungfishOperations
import LungfishWorkflow

struct ViralReconWizardSheet: View {
    let inputFiles: [URL]
    let projectURL: URL?
    let embeddedInOperationsDialog: Bool
    let embeddedRunTrigger: Int
    let onRun: (ViralReconRunRequest) -> Void
    let onRunnerAvailabilityChange: (Bool) -> Void
    /// Builds the run's request. The sheet calls it in a detached task, and a test passes its own.
    var prepareRun: @Sendable (ViralReconRunInputs) throws -> ViralReconRunRequest = ViralReconRunPreparation.buildRequest(from:)
    /// The line for the dialog's footer, sent on appear and on every change (UX-SHELL-WIZARDS Q1 Table 1). The default keeps the
    /// sheet usable on its own.
    var onReadinessDetailChange: (String?) -> Void = { _ in }

    @State private var resolvedInputs: [ViralReconResolvedInput] = []
    @State private var inputError: String?
    /// One caption per Illumina input saying how viralrecon will get its
    /// reads (interleaved pairs split into R1/R2, or single-end with why).
    /// Resolved off the main thread; the split itself happens in the run.
    @State private var readLayoutNotes: [ReadLayoutNote] = []
    @State private var selectedPlatformOverride: PlatformOverride = .illumina

    @State private var primerOptions: [PrimerOption] = []
    @State private var selectedPrimerID: String = ""

    @State private var minimumMappedReads: Int = 1000
    @State private var buildError: String?
    @State private var isPreparing = false
    @State private var preparingTask: Task<Void, Never>?

    @State private var advancedExpanded = false
    @State private var advancedText: String = ""
    @State private var advancedGFFURL: URL?
    @State private var knownParameters: Set<String> = []

    /// Controls the sheet can show.
    ///
    /// `reference` and `executor` exist only so tests can assert they are never
    /// returned. Viral Recon is SARS-CoV-2 only and Docker only, so neither is
    /// ever a choice.
    enum VisibleControl: Equatable {
        case inputs
        case platform
        case primerScheme
        case minimumMappedReads
        case readiness
        case reference
        case executor
    }

    /// The outcome of parsing the advanced parameters field.
    ///
    /// Shaped like `Result` but with a plain message: the failure is a sentence
    /// for the readiness line, and `Result` would need `String` to conform to
    /// `Error` for that, which is not a conformance worth adding app-wide.
    enum AdvancedParameterParse: Equatable {
        case success([String: String])
        case failure(String)
    }

    /// A read-layout caption for the Inputs section.
    struct ReadLayoutNote: Equatable, Identifiable {
        let id: String
        let text: String
        let isWarning: Bool
    }

    /// Captions for the Illumina inputs, from the same decisions the run makes.
    nonisolated static func readLayoutNotes(for decisions: [ViralReconReadPairingDecision]) -> [ReadLayoutNote] {
        decisions.map { decision in
            ReadLayoutNote(
                id: decision.sampleName + decision.sourceFASTQURLs.map(\.path).joined(),
                text: decision.warning ?? decision.summary,
                isWarning: decision.warning != nil
            )
        }
    }

    /// Embedded, the dialog's footer line beside Run holds the readiness (UX-SHELL-WIZARDS Q1 b).
    static func visibleControls(platformDetected: Bool, embedded: Bool = false) -> [VisibleControl] {
        var controls: [VisibleControl] = [.inputs]
        if !platformDetected { controls.append(.platform) }
        controls.append(contentsOf: [.primerScheme, .minimumMappedReads])
        if !embedded { controls.append(.readiness) }
        return controls
    }

    /// The embedded wizard's line in the dialog footer (UX-SHELL-WIZARDS Q1 Table 1): the build error, which leaves Run on, the
    /// preparing words, or the exact reason Run is off. Nil when Run is on with no error.
    static func embeddedReadinessDetail(
        isPreparing: Bool, buildError: String?, evaluation: ViralReconWizardReadiness.Evaluation
    ) -> String? {
        buildError ?? (isPreparing ? "Preparing inputs\u{2026}" : evaluation.canRun ? nil : evaluation.message)
    }

    private var selectedPrimerOption: PrimerOption? {
        primerOptions.first { $0.id == selectedPrimerID }
    }

    private var outputRoot: URL? {
        if let projectURL {
            return projectURL.appendingPathComponent("Analyses", isDirectory: true)
        }
        return inputFiles.first?.deletingLastPathComponent()
    }

    /// The platform detected from the inputs alone, ignoring any override.
    ///
    /// The platform control only appears when this is nil, so an override the
    /// user cannot see must not make it look like detection succeeded.
    private var detectedPlatform: ViralReconPlatform? {
        guard let detected = try? ViralReconWizardInputPolicy.resolveInputs(
            inputFiles,
            platformOverride: nil
        ) else { return nil }
        return try? ViralReconWizardInputPolicy.effectivePlatform(from: detected)
    }

    private var effectivePlatform: ViralReconPlatform? {
        try? ViralReconWizardInputPolicy.effectivePlatform(from: resolvedInputs)
    }

    private var platformDetected: Bool {
        detectedPlatform != nil
    }

    private var advancedParseResult: AdvancedParameterParse {
        Self.parseAdvancedParameters(advancedText, knownParameters: knownParameters)
    }

    private var advancedError: String? {
        guard case .failure(let message) = advancedParseResult else { return nil }
        return message
    }

    private var readinessEvaluation: ViralReconWizardReadiness.Evaluation {
        ViralReconWizardReadiness.evaluate(
            ViralReconWizardReadiness.State(
                hasInputFiles: !inputFiles.isEmpty,
                effectivePlatform: effectivePlatform,
                inputError: inputError,
                primerManifest: selectedPrimerOption?.bundle.manifest,
                outputRootAvailable: outputRoot != nil,
                minimumMappedReads: minimumMappedReads,
                advancedError: advancedError
            )
        )
    }

    private var canRun: Bool {
        readinessEvaluation.canRun && !isPreparing
    }

    private var embeddedReadinessDetail: String? {
        Self.embeddedReadinessDetail(isPreparing: isPreparing, buildError: buildError, evaluation: readinessEvaluation)
    }

    private var buildErrorRecoveryKey: BuildErrorRecoveryKey {
        BuildErrorRecoveryKey(
            selectedPrimerID: selectedPrimerID,
            minimumMappedReads: minimumMappedReads,
            advancedText: advancedText,
            advancedGFFURL: advancedGFFURL
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                ForEach(
                    Self.visibleControls(platformDetected: platformDetected, embedded: embeddedInOperationsDialog), id: \.self
                ) { control in
                    if control == .readiness {
                        advancedSection
                    }
                    controlSection(control)
                }
                if embeddedInOperationsDialog { advancedSection }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .accessibilityIdentifier(ViralReconAccessibilityID.root)
        .task {
            await loadInitialData()
            onRunnerAvailabilityChange(canRun)
        }
        .onAppear {
            onRunnerAvailabilityChange(canRun)
            onReadinessDetailChange(embeddedReadinessDetail)
        }
        .onChange(of: canRun) { _, ready in
            onRunnerAvailabilityChange(ready)
        }
        .onChange(of: embeddedReadinessDetail) { _, detail in onReadinessDetailChange(detail) }
        .onChange(of: buildErrorRecoveryKey) { _, _ in
            clearBuildError()
        }
        .onChange(of: selectedPlatformOverride) { _, _ in
            refreshResolvedInputs()
        }
        .onChange(of: embeddedRunTrigger) { _, _ in
            guard embeddedInOperationsDialog else { return }
            performRun()
        }
        .onDisappear {
            preparingTask?.cancel()
            onReadinessDetailChange(nil)
        }
    }

    @ViewBuilder
    private func controlSection(_ control: VisibleControl) -> some View {
        switch control {
        case .inputs:
            inputsSection
        case .platform:
            platformSection
        case .primerScheme:
            primerSection
        case .minimumMappedReads:
            minimumMappedReadsSection
        case .readiness:
            readinessSection
        case .reference, .executor:
            EmptyView()
        }
    }

    private var headerSection: some View {
        section("Viral Recon") {
            Text("SARS-CoV-2 consensus and variant analysis from FASTQ bundles. Requires Docker Desktop.")
                .font(.body)
                .foregroundStyle(.secondary)
        }
    }

    private var inputsSection: some View {
        section("Inputs") {
            VStack(alignment: .leading, spacing: 8) {
                Text(inputSummary)
                    .accessibilityIdentifier(ViralReconAccessibilityID.inputSummary)
                    .accessibilityLabel(inputSummary)
                ArchiveSampleReviewButton(inputs: inputFiles, project: projectURL)
                if let inputError {
                    Text(inputError)
                        .font(.callout)
                        .foregroundStyle(Color.lungfishOrangeFallback)
                } else if let effectivePlatform {
                    Text("Platform: \(effectivePlatform.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(readLayoutNotes) { note in
                        Text(note.text)
                            .font(.caption)
                            .foregroundStyle(note.isWarning ? Color.lungfishOrangeFallback : Color.secondary)
                            .accessibilityIdentifier(ViralReconAccessibilityID.readLayoutNote)
                    }
                }
            }
        }
    }

    /// Shown only when the reads do not name their platform.
    ///
    /// There is no Auto segment here: detection has already been tried and
    /// failed, so offering it again would only reproduce the same failure.
    private var platformSection: some View {
        section("Platform") {
            Picker("Platform", selection: $selectedPlatformOverride) {
                ForEach(PlatformOverride.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier(ViralReconAccessibilityID.platformPicker)
        }
    }

    private var primerSection: some View {
        section("Primer scheme") {
            VStack(alignment: .leading, spacing: 8) {
                if primerOptions.isEmpty {
                    Text("No SARS-CoV-2 primer schemes are available.")
                        .foregroundStyle(Color.lungfishOrangeFallback)
                } else {
                    Picker("Scheme", selection: $selectedPrimerID) {
                        Text(ViralReconWizardPrimerSelectionPolicy.placeholderTitle).tag("")
                        ForEach(primerOptions) { option in
                            Text(option.title).tag(option.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier(ViralReconAccessibilityID.primerPicker)
                    Text(ViralReconPrimerSchemePolicy.listedSchemesNote).font(.caption).foregroundStyle(.secondary)

                    if let selectedPrimerOption {
                        Text(selectedPrimerOption.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(ViralReconWizardPrimerSelectionPolicy.unselectedCaption)
                            .font(.caption)
                            .foregroundStyle(Color.lungfishOrangeFallback)
                    }
                }
            }
        }
    }

    private var minimumMappedReadsSection: some View {
        section("Minimum mapped reads") {
            VStack(alignment: .leading, spacing: 4) {
                Stepper(
                    "Minimum mapped reads: \(minimumMappedReads)",
                    value: $minimumMappedReads,
                    in: 1...1_000_000,
                    step: 100
                )
                .accessibilityIdentifier(ViralReconAccessibilityID.minimumMappedReadsStepper)
                Text("A sample with fewer mapped reads than this is dropped from the run.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Everything the sheet no longer shows is still reachable here.
    ///
    /// Collapsed by default: a novice never opens it, and an expert does not
    /// have to go looking for a control the simplification removed.
    private var advancedSection: some View {
        DisclosureGroup("Advanced", isExpanded: $advancedExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if let advancedGFFURL {
                        Text("Annotation: \(displayPath(for: advancedGFFURL))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("The downloaded reference already carries its GFF3 annotations.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Button("Choose GFF...") {
                            browseForGFF()
                        }
                        .accessibilityIdentifier(ViralReconAccessibilityID.gffButton)
                        if advancedGFFURL != nil {
                            Button("Clear") {
                                advancedGFFURL = nil
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Extra parameters")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(
                        "--variant_caller bcftools --skip_fastqc true",
                        text: $advancedText
                    )
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier(ViralReconAccessibilityID.advancedParametersField)
                    Text("Names are checked against the Viral Recon schema before the run starts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier(ViralReconAccessibilityID.advancedDisclosure)
    }

    private var readinessSection: some View {
        section("Readiness") {
            Text(buildError ?? readinessText)
                .font(.callout)
                .foregroundStyle(readinessEvaluation.canRun && buildError == nil ? Color.lungfishSecondaryText : Color.lungfishOrangeFallback)
                .accessibilityIdentifier(ViralReconAccessibilityID.readinessLabel)
        }
    }

    private var inputSummary: String {
        switch inputFiles.count {
        case 0:
            return "No FASTQ bundles selected."
        case 1:
            return displayPath(for: inputFiles[0])
        default:
            return "\(inputFiles.count) FASTQ bundles selected."
        }
    }

    private var readinessText: String {
        isPreparing ? "Preparing inputs\u{2026}" : readinessEvaluation.message
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadInitialData() async {
        await loadPrimerOptions()
        knownParameters = await Task.detached { Self.loadKnownParameters() }.value
        refreshResolvedInputs()
    }

    private func loadPrimerOptions() async {
        let projectURL = projectURL
        // Viral Recon maps to MN908947.3, so a scheme it cannot use is left out. The list and the readiness check ask one
        // function, off the main actor and with the built-in list read once (L6 SCHEME-CAPS).
        let builtIn = await PrimerSchemeCapabilities.builtInCapabilities(for: .viralRecon)
        let projectSchemes = await Task.detached { projectURL.map(PrimerSchemesFolder.listBundles(in:)) ?? [] }.value
        let project = await PrimerSchemeCapabilities.capabilities(of: projectSchemes, for: .viralRecon)
        let options = (builtIn.filter(\.capability.isUsable).map { PrimerOption(bundle: $0.scheme, source: .builtIn) }
            + project.filter(\.capability.isUsable).map { PrimerOption(bundle: $0.scheme, source: .project) })
            .sorted { $0.bundle.manifest.displayName.localizedStandardCompare($1.bundle.manifest.displayName) == .orderedAscending }
        primerOptions = options
        selectedPrimerID = ViralReconWizardPrimerSelectionPolicy.initialSelection(
            previous: selectedPrimerID,
            availableIDs: options.map(\.id)
        )
    }

    private func refreshResolvedInputs() {
        do {
            // Detection wins. The override only reaches the resolver when the
            // reads themselves name no platform, which is the only case where
            // the picker is on screen.
            let platformOverride = platformDetected ? nil : selectedPlatformOverride.platform
            let resolved = try ViralReconWizardInputPolicy.resolveInputs(
                inputFiles,
                platformOverride: platformOverride
            )
            resolvedInputs = resolved
            inputError = nil
            refreshReadLayoutNotes(for: resolved)
        } catch {
            resolvedInputs = []
            readLayoutNotes = []
            inputError = Self.describeInputError(error)
        }
        buildError = nil
    }

    /// Resolves each Illumina input's read layout off the main thread (the
    /// scan reads up to 100k records of a gzip file) and shows the result as
    /// a caption. Nanopore inputs carry no mates and get no caption.
    private func refreshReadLayoutNotes(for resolved: [ViralReconResolvedInput]) {
        readLayoutNotes = []
        guard resolved.contains(where: { $0.platform == .illumina }) else { return }
        Task {
            let notes = await Task.detached(priority: .utility) { () -> [ReadLayoutNote] in
                guard let samples = try? ViralReconInputResolver.makeSamples(from: resolved) else { return [] }
                return Self.readLayoutNotes(for: ViralReconReadPairing.decisions(for: samples))
            }.value
            guard resolvedInputs == resolved else { return }
            readLayoutNotes = notes
        }
    }

    /// Run copies what the builder needs while the sheet's state is still on the main actor, then builds the request
    /// in a detached task, so the staging folder, the samplesheet, the primer files and the pin read never block the
    /// window. The footer and the dialog's status line read "Preparing inputs..." and Run stays off until the
    /// request is ready or it failed.
    private func performRun() {
        guard !isPreparing else { return }
        buildError = nil
        isPreparing = true
        onRunnerAvailabilityChange(canRun)
        let inputs = runInputs
        let prepare = prepareRun
        preparingTask = Task {
            let outcome = await Task.detached { Result { try prepare(inputs) } }.value
            guard !Task.isCancelled else { return }
            isPreparing = false
            preparingTask = nil
            switch outcome {
            case .success(let request):
                onRun(request)
            case .failure(let error):
                buildError = "Could not prepare Viral Recon: \(error.localizedDescription)"
                onRunnerAvailabilityChange(canRun)
            }
        }
    }

    private var runInputs: ViralReconRunInputs {
        var advanced: [String: String] = [:]
        if case .success(let parsed) = advancedParseResult { advanced = parsed }
        return ViralReconRunInputs(
            platform: effectivePlatform,
            outputRoot: outputRoot,
            primerBundleURL: selectedPrimerOption?.bundle.url,
            resolvedInputs: resolvedInputs,
            advancedParameters: advanced,
            advancedError: advancedError,
            minimumMappedReads: minimumMappedReads,
            advancedGFFURL: advancedGFFURL,
            projectURL: projectURL
        )
    }

    private func browseForGFF() {
        let panel = MappingWorkflowFilePanelFactory.gffAnnotationPanel(
            title: "Select SARS-CoV-2 GFF Annotation"
        )

        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            advancedGFFURL = url
            buildError = nil
        }
    }

    private func clearBuildError() {
        guard buildError != nil else { return }
        buildError = nil
        onRunnerAvailabilityChange(canRun)
    }

    private func displayPath(for url: URL) -> String {
        let standardizedTarget = url.standardizedFileURL.path
        guard let projectURL else { return standardizedTarget }

        let projectPath = projectURL.standardizedFileURL.path
        let normalizedProjectPath = projectPath.hasSuffix("/") ? projectPath : projectPath + "/"
        guard standardizedTarget.hasPrefix(normalizedProjectPath) else {
            return standardizedTarget
        }
        return String(standardizedTarget.dropFirst(normalizedProjectPath.count))
    }

    /// Parses the advanced parameters field into pipeline parameters.
    ///
    /// Uses the same tokenizer six other wizards use, then checks each name
    /// against the pipeline schema so a typo is caught here rather than several
    /// minutes into a run.
    static func parseAdvancedParameters(
        _ text: String,
        knownParameters: Set<String>
    ) -> AdvancedParameterParse {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .success([:]) }

        let tokens: [String]
        do {
            tokens = try AdvancedCommandLineOptions.parse(trimmed)
        } catch {
            return .failure(error.localizedDescription)
        }

        var params: [String: String] = [:]
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            guard token.hasPrefix("--") else {
                return .failure("Expected a parameter starting with -- but found \(token).")
            }
            let name = String(token.dropFirst(2))
            guard index + 1 < tokens.count, !tokens[index + 1].hasPrefix("--") else {
                return .failure("Parameter --\(name) needs a value.")
            }
            params[name] = tokens[index + 1]
            index += 2
        }

        for outcome in ViralReconParameterSchema.validate(params, knownParameters: knownParameters) {
            switch outcome {
            case .accepted:
                continue
            case .unknownParameter(let name):
                return .failure("\(name) is not a Viral Recon parameter. Check the spelling.")
            case .structural(let name):
                return .failure("\(name) is set by the wizard and cannot be overridden here.")
            }
        }
        return .success(params)
    }

    /// Parameter names the installed pipeline release accepts.
    ///
    /// Read from the checkout Nextflow keeps under its own home. When the
    /// pipeline has not been pulled yet there is nothing to check against, and
    /// an empty set means every name is refused, so fall back to the keys the
    /// request model already knows are overridable.
    nonisolated static func loadKnownParameters() -> Set<String> {
        let schemaURL = LungfishAppIdentity.current
            .nextflowHomeURL(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
            .appendingPathComponent("assets/nf-core/viralrecon/nextflow_schema.json")
        if let names = try? ViralReconParameterSchema.loadKnownParameters(from: schemaURL),
           !names.isEmpty {
            return names
        }
        return ViralReconRunRequest.overridableAdvancedKeys
    }

    static func referenceName(from fastaURL: URL, fallback: String) -> String {
        guard let text = firstFASTAChunk(of: fastaURL),
              let header = text.split(separator: "\n").first(where: { $0.hasPrefix(">") }) else {
            return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return header
            .dropFirst()
            .split(whereSeparator: \.isWhitespace)
            .first
            .map(String.init)
            ?? fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns the leading text of a FASTA, decompressing gzip/bgzip input first.
    ///
    /// A compressed reference read with a raw `FileHandle` yields binary bytes,
    /// so the header sniff would silently fall back to the accession field.
    private static func firstFASTAChunk(of fastaURL: URL) -> String? {
        if ViralReconPrimerStager.isCompressedFASTA(fastaURL) {
            return try? ViralReconPrimerStager.readFASTAText(at: fastaURL)
        }
        guard let handle = try? FileHandle(forReadingFrom: fastaURL) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 4096)) ?? Data()
        return String(data: data, encoding: .utf8)
    }

    private static func describeInputError(_ error: Error) -> String {
        if let resolveError = error as? ViralReconInputResolver.ResolveError {
            switch resolveError {
            case .noInputs:
                return "Select at least one FASTQ bundle."
            case .noFASTQ(let url):
                return "\(url.lastPathComponent) does not contain FASTQ reads."
            case .unsupportedPlatform(let url):
                return "Could not detect an Illumina or Oxford Nanopore platform for \(url.lastPathComponent)."
            case .mixedPlatforms:
                return "Selected bundles mix Illumina and Oxford Nanopore reads. Split the run by platform."
            }
        }
        return error.localizedDescription
    }
}

enum ViralReconWizardInputPolicy {
    static func effectivePlatform(from resolvedInputs: [ViralReconResolvedInput]) throws -> ViralReconPlatform? {
        guard !resolvedInputs.isEmpty else { return nil }
        let platforms = Set(resolvedInputs.map(\.platform))
        guard platforms.count == 1 else {
            throw ViralReconInputResolver.ResolveError.mixedPlatforms
        }
        return platforms.first
    }

    static func resolveInputs(
        _ urls: [URL],
        platformOverride: ViralReconPlatform?
    ) throws -> [ViralReconResolvedInput] {
        guard platformOverride != nil else {
            return try ViralReconInputResolver.resolveInputs(from: urls)
        }

        let resolved = try urls.map { url in
            try resolveInput(url, platformOverride: platformOverride)
        }
        let platform = try effectivePlatform(from: resolved)
        // Each input was resolved alone, so the set is checked here as the detecting branch checks it. A repeated
        // sample name shows when the inputs are picked, not after Run (VIRALRECON-SAME-NAME-WIZARD-LATE).
        if let platform {
            try ViralReconSamplesheetBuilder.refuseInputsThatShareASampleName(
                resolved.map { (name: $0.sampleName, url: $0.bundleURL) },
                platform: platform
            )
        }
        // The samples are made as Run makes them, so two Nanopore inputs on one barcode show here too
        // (VIRALRECON-SHARED-BARCODE-WIZARD-LATE).
        if resolved.count > 1 {
            _ = try ViralReconInputResolver.makeSamples(from: resolved)
        }
        return resolved
    }

    private static func resolveInput(
        _ url: URL,
        platformOverride: ViralReconPlatform?
    ) throws -> ViralReconResolvedInput {
        do {
            let resolved = try ViralReconInputResolver.resolveInputs(from: [url])
            guard let first = resolved.first else {
                throw ViralReconInputResolver.ResolveError.noInputs
            }
            return first
        } catch let error as ViralReconInputResolver.ResolveError {
            guard case .unsupportedPlatform = error,
                  let platformOverride else {
                throw error
            }
            return try forceResolveInput(url, platform: platformOverride)
        }
    }

    private static func forceResolveInput(_ url: URL, platform: ViralReconPlatform) throws -> ViralReconResolvedInput {
        let fastqURLs: [URL]
        if FASTQBundle.isBundleURL(url) {
            guard let urls = FASTQBundle.resolveAllFASTQURLs(for: url), !urls.isEmpty else {
                throw ViralReconInputResolver.ResolveError.noFASTQ(url)
            }
            fastqURLs = urls
        } else if FASTQBundle.isFASTQFileURL(url) {
            fastqURLs = [url]
        } else {
            throw ViralReconInputResolver.ResolveError.noFASTQ(url)
        }

        return ViralReconResolvedInput(
            bundleURL: url,
            sampleName: sampleName(for: url),
            fastqURLs: fastqURLs,
            platform: platform,
            barcode: nil,
            sequencingSummaryURL: sequencingSummaryURL(in: url)
        )
    }

    private static func sampleName(for url: URL) -> String {
        let firstPass = url.deletingPathExtension().lastPathComponent
        let secondPass = firstPass.hasSuffix(".fastq") || firstPass.hasSuffix(".fq")
            ? URL(fileURLWithPath: firstPass).deletingPathExtension().lastPathComponent
            : firstPass
        return secondPass.isEmpty ? "sample" : secondPass
    }

    private static func sequencingSummaryURL(in url: URL) -> URL? {
        guard FASTQBundle.isBundleURL(url) else { return nil }
        for name in ["sequencing_summary.txt", "sequencing_summary.tsv"] {
            let candidate = url.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}

enum ViralReconWizardPrimerCompatibility {
    enum ValidationError: Error, LocalizedError, Equatable {
        case unknownAccession(requested: String, known: [String])

        var errorDescription: String? {
            switch self {
            case .unknownAccession(let requested, let known):
                return "\(requested) is not compatible with this SARS-CoV-2 primer scheme. Expected \(known.joined(separator: ", "))."
            }
        }
    }

    static func validateGenomeAccession(
        _ accession: String,
        manifest: PrimerSchemeManifest
    ) throws {
        let requested = accession.trimmingCharacters(in: .whitespacesAndNewlines)
        let known = knownAccessions(for: manifest)
        // Version-tolerant: a bundle may name its sequence `NC_045512` while the
        // manifest declares `NC_045512.2`. Matches PrimerSchemeResolver.
        guard known.contains(where: { PrimerSchemeResolver.accessionsMatch($0, requested) }) else {
            throw ValidationError.unknownAccession(requested: requested, known: known)
        }
    }

    private static func knownAccessions(for manifest: PrimerSchemeManifest) -> [String] {
        ([manifest.canonicalAccession] + manifest.equivalentAccessions)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

enum ViralReconWizardPrimerStaging {
    /// Stages a primer scheme against the fixed SARS-CoV-2 reference.
    ///
    /// No bundled scheme ships `primers.fasta`, so the primer sequences have to
    /// be cut out of the reference. When the project already holds an
    /// MN908947.3 bundle (in `Downloads` or `Reference Sequences`) that happens here. When it does not,
    /// only the BED is staged and the launch path fills in the FASTA once it has
    /// downloaded the reference, which is the one place that download belongs.
    static func stageForCanonicalReference(
        primerBundleURL: URL,
        projectURL: URL?,
        destinationDirectory: URL
    ) throws -> ViralReconPrimerSelection {
        if let referenceFASTAURL = canonicalReferenceFASTAURL(inProject: projectURL) {
            return try ViralReconPrimerStager.stage(
                primerBundleURL: primerBundleURL,
                referenceFASTAURL: referenceFASTAURL,
                referenceName: ViralReconReferenceCatalog.canonicalAccession,
                destinationDirectory: destinationDirectory
            )
        }
        return try ViralReconPrimerStager.stageBEDOnly(
            primerBundleURL: primerBundleURL,
            referenceName: ViralReconReferenceCatalog.canonicalAccession,
            destinationDirectory: destinationDirectory
        )
    }

    /// The FASTA inside the project's canonical reference bundle, if present.
    ///
    /// A downloaded bundle carries a reference manifest, but a bundle assembled
    /// by hand may hold only a FASTA at its root, so both are accepted.
    static func canonicalReferenceFASTAURL(inProject projectURL: URL?) -> URL? {
        guard let projectURL else { return nil }
        guard let bundleURL = ViralReconReferenceCatalog.existingBundleURL(inProject: projectURL) else {
            return nil
        }

        if let manifestFASTAURL = ReferenceSequenceFolder.fastaURL(in: bundleURL) {
            return manifestFASTAURL
        }
        if let resolvedURL = SequenceInputResolver.resolvePrimarySequenceURL(for: bundleURL),
           resolvedURL != bundleURL {
            return resolvedURL
        }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: bundleURL,
            includingPropertiesForKeys: nil
        )) ?? []
        return contents
            .filter { SequenceFormat.from(url: $0) == .fasta }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first
    }
}

/// The Scheme picker never guesses.
///
/// It used to preselect the first scheme alphabetically (ARTIC SARS-CoV-2 V3),
/// so a run whose amplicons came from a newer scheme was silently trimmed
/// with the wrong primer coordinates. FASTQ bundles carry no primer-scheme
/// metadata LGE could trust for a default, so the picker starts empty and
/// Run stays disabled (``ViralReconWizardReadiness``) until the user picks
/// one. A previous pick survives a reload only while it is still on offer.
enum ViralReconWizardPrimerSelectionPolicy {
    static let placeholderTitle = "Choose a scheme\u{2026}"
    static let unselectedCaption = "Choose the scheme the amplicons were made with. Trimming with the wrong scheme removes the wrong bases."

    static func initialSelection(previous: String, availableIDs: [String]) -> String {
        availableIDs.contains(previous) ? previous : ""
    }
}

enum ViralReconWizardReadiness {
    struct State {
        let hasInputFiles: Bool
        let effectivePlatform: ViralReconPlatform?
        let inputError: String?
        let primerManifest: PrimerSchemeManifest?
        let outputRootAvailable: Bool
        let minimumMappedReads: Int
        let advancedError: String?

        init(
            hasInputFiles: Bool,
            effectivePlatform: ViralReconPlatform?,
            inputError: String?,
            primerManifest: PrimerSchemeManifest?,
            outputRootAvailable: Bool,
            minimumMappedReads: Int,
            advancedError: String? = nil
        ) {
            self.hasInputFiles = hasInputFiles
            self.effectivePlatform = effectivePlatform
            self.inputError = inputError
            self.primerManifest = primerManifest
            self.outputRootAvailable = outputRootAvailable
            self.minimumMappedReads = minimumMappedReads
            self.advancedError = advancedError
        }
    }

    struct Evaluation: Equatable {
        let canRun: Bool
        let message: String
    }

    static func evaluate(_ state: State) -> Evaluation {
        if !state.hasInputFiles {
            return .blocked("Select at least one FASTQ bundle.")
        }
        if let inputError = state.inputError {
            return .blocked(inputError)
        }
        if state.effectivePlatform == nil {
            return .blocked("Select one platform for the selected FASTQ bundles.")
        }
        guard let primerManifest = state.primerManifest else {
            return .blocked("Select a SARS-CoV-2 primer scheme.")
        }
        // The reference is fixed, so the only way it can be wrong now is a
        // primer scheme that was never written against it.
        do {
            try ViralReconWizardPrimerCompatibility.validateGenomeAccession(
                ViralReconReferenceCatalog.canonicalAccession,
                manifest: primerManifest
            )
        } catch {
            return .blocked(error.localizedDescription)
        }
        if !state.outputRootAvailable {
            return .blocked("Choose a project or FASTQ location for outputs.")
        }
        if state.minimumMappedReads <= 0 {
            return .blocked("Minimum mapped reads must be greater than zero.")
        }
        if let advancedError = state.advancedError {
            return .blocked(advancedError)
        }
        return Evaluation(canRun: true, message: "Ready to run Viral Recon.")
    }
}

private extension ViralReconWizardReadiness.Evaluation {
    static func blocked(_ message: String) -> Self {
        Self(canRun: false, message: message)
    }
}

/// The platform choices offered when detection fails.
///
/// There is no Auto case: this control only appears after automatic detection
/// has already failed, so re-offering it would only repeat the failure.
private enum PlatformOverride: String, CaseIterable {
    case illumina
    case nanopore

    var platform: ViralReconPlatform? {
        switch self {
        case .illumina:
            return .illumina
        case .nanopore:
            return .nanopore
        }
    }

    var title: String {
        switch self {
        case .illumina:
            return "Illumina"
        case .nanopore:
            return "Nanopore"
        }
    }
}

private struct BuildErrorRecoveryKey: Equatable {
    let selectedPrimerID: String
    let minimumMappedReads: Int
    let advancedText: String
    let advancedGFFURL: URL?
}

private struct PrimerOption: Identifiable {
    enum Source {
        case builtIn
        case project
    }

    let bundle: PrimerSchemeBundle
    let source: Source

    var id: String {
        bundle.url.absoluteString
    }

    var title: String {
        "\(bundle.manifest.displayName) (\(source == .builtIn ? "Built-in" : "Project"))"
    }

    var detail: String {
        let accession = bundle.manifest.canonicalAccession
        let reference = accession.isEmpty ? "SARS-CoV-2" : accession
        return "\(reference) · \(bundle.manifest.primerCount) primers · \(bundle.manifest.ampliconCount) amplicons"
    }
}

private extension ViralReconPlatform {
    var displayName: String {
        switch self {
        case .illumina:
            return "Illumina"
        case .nanopore:
            return "Oxford Nanopore"
        }
    }
}
