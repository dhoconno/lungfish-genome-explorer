import SwiftUI
import LungfishKit
import LungfishWorkflow

struct CoverageRegionControls: View {
    let model: ReadStyleSectionViewModel

    static func mappingOptions(_ options: [AlignmentFilterTrackOption]) -> [AlignmentFilterTrackOption] {
        let counts = Dictionary(grouping: options, by: \.name)
        return options.map { option in
            guard counts[option.name, default: []].count > 1 else { return option }
            return AlignmentFilterTrackOption(id: option.id, name: "\(option.name) (\(option.id))")
        }
    }

    var body: some View {
        if let bundle = model.confidenceBundleURL, let present = model.createCoverage,
           model.classifierEvidenceCapabilities == nil, !model.visibleAlignmentTrackOptions.isEmpty {
            SavedCoverageButton(
                bundle: bundle, navigate: model.openCoverage,
                visibleTracks: Set(model.visibleAlignmentTrackOptions.map(\.id)),
                reuse: { present(bundle, $0) }
            )
            Button("Create Coverage Region Tracks…") { present(bundle, nil) }
        }
    }
}

private struct CoverageRegionForm: View {
    let model: ReadStyleSectionViewModel
    let bundle: URL
    let route: OperationRouteContext?
    let finish: ([String]?) -> Void
    let reusing: Bool
    @State private var preview: CoverageRegionPreview?
    @State private var failure: String?
    @State private var running: CLISubprocessTransport?
    @State private var track = ""
    @State private var name = "Coverage"
    @State private var low = ""
    @State private var high = ""
    @State private var zero = false
    @State private var lowLength = "1"
    @State private var highLength = "1"
    @State private var zeroLength = "1"
    @State private var reference = ""
    @State private var start = ""
    @State private var end = ""

    init(model: ReadStyleSectionViewModel, bundle: URL, route: OperationRouteContext?,
         track: String, selection: AlignmentCoordinateSelection?, previous: SavedCoverageReport?,
         finish: @escaping ([String]?) -> Void) {
        self.model = model
        self.bundle = bundle
        self.route = route
        self.finish = finish
        _track = State(initialValue: track)
        reusing = previous?.settings != nil
        if let previous, let settings = previous.settings {
            let criteria = settings.criteria
            _name = State(initialValue: previous.name + " copy")
            _reference = State(initialValue: settings.reference ?? "")
            _start = State(initialValue: settings.start.map { String($0) } ?? "")
            _end = State(initialValue: settings.end.map { String($0) } ?? "")
            _low = State(initialValue: criteria.low.map { String($0) } ?? "")
            _high = State(initialValue: criteria.high.map { String($0) } ?? "")
            _lowLength = State(initialValue: String(criteria.lowLength))
            _highLength = State(initialValue: String(criteria.highLength))
            _zeroLength = State(initialValue: String(criteria.zeroLength))
            _zero = State(initialValue: criteria.separateZero)
        } else if let selection {
            _reference = State(initialValue: selection.contig)
            _start = State(initialValue: String(selection.start + 1))
            _end = State(initialValue: String(selection.end))
        }
    }

    private var coverageHelp: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Positions are 1-based and inclusive. Leave both positions blank for an entire reference. Lengths are in bases.")
            Text(CoverageRegionWorkflow.rules).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var valid: Bool {
        guard model.visibleAlignmentTrackOptions.contains(where: { $0.id == track }),
              !name.trimmingCharacters(in: .whitespaces).isEmpty,
              reference.isEmpty || !reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              low.isEmpty || Int(low) != nil, high.isEmpty || Int(high) != nil,
              let l = Int(lowLength), let h = Int(highLength), let z = Int(zeroLength),
              (try? CoverageCriteria(low: Int(low), high: Int(high), separateZero: zero,
                                     lowLength: l, highLength: h, zeroLength: z)) != nil else { return false }
        if start.isEmpty && end.isEmpty { return true }
        guard let first = Int(start), let last = Int(end) else { return false }
        return !reference.isEmpty && first > 0 && last >= first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(reusing ? "Recalculate Coverage as New Tracks" : "Create Coverage Region Tracks").font(.headline)
            if reusing {
                Text("These settings come from a saved report. Preview and save use the current alignment. Previous tracks stay unchanged.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Form {
                Picker("Mapping", selection: $track) {
                    ForEach(CoverageRegionControls.mappingOptions(model.visibleAlignmentTrackOptions)) { Text($0.name).tag($0.id) }
                }
                TextField("Track name", text: $name)
                TextField("Reference", text: $reference, prompt: Text("All references"))
                HStack {
                    TextField("First base", text: $start)
                    TextField("Last base", text: $end)
                }
                HStack {
                    TextField("Depth below", text: $low, prompt: Text("Off"))
                    TextField("Minimum low length", text: $lowLength)
                }
                HStack {
                    TextField("Depth above", text: $high, prompt: Text("Off"))
                    TextField("Minimum high length", text: $highLength)
                }
                Toggle("Separate zero-depth regions", isOn: $zero)
                if zero { TextField("Minimum zero length", text: $zeroLength) }
            }
            .disabled(running != nil)
            ViewThatFits(in: .vertical) {
                coverageHelp
                ScrollView { coverageHelp }.frame(minHeight: 60)
            }
            if let preview {
                ScrollView {
                    Text(verbatim: preview.text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }.frame(height: 94)
            }
            if let failure { Text(failure).foregroundStyle(Color.lungfishDangerFallback) }
            HStack {
                if let running {
                    ProgressView().controlSize(.small)
                    Button("Stop Preview") { running.cancel() }
                } else {
                    Button("Preview") { showPreview() }.disabled(!valid)
                }
                Spacer()
                Button("Cancel") { running?.cancel(); finish(nil) }.keyboardShortcut(.cancelAction)
                Button("Save Tracks") {
                    var args = parameters + ["--register", "--format", "json"]
                    if let preview { args += ["--source-digest", preview.digest] }
                    finish(args)
                }.disabled(!valid || running != nil || preview?.hasHits == false).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 540)
        .onChange(of: parameters) { _, _ in preview = nil; failure = nil }
        .onDisappear { running?.cancel() }
    }

    private var parameters: [String] {
        var args = ["--alignment-track", track, "--name", name,
                    "--low-length", lowLength, "--high-length", highLength, "--zero-length", zeroLength]
        if !low.isEmpty { args += ["--low", low] }
        if !high.isEmpty { args += ["--high", high] }
        if zero { args.append("--separate-zero") }
        if !reference.isEmpty { args += ["--reference", reference] }
        if !start.isEmpty { args += ["--start", start, "--end", end] }
        return args
    }

    private func showPreview() {
        let captured = parameters
        preview = nil
        failure = nil
        let transport = CLISubprocessTransport()
        running = transport
        Task {
            defer { running = nil }
            do {
                let result = try await CoverageRegionPreview.run(
                    bundle: bundle, parameters: captured, route: route, transport: transport
                )
                if parameters == captured { preview = result }
            } catch is CancellationError {} catch { failure = error.localizedDescription }
        }
    }
}

extension SequenceViewerView {
    func appendCoverageAction(to menu: NSMenu, entries: [AlignmentFileMenuEntry]) {
        let supported = entries.filter { ["bam", "cram"].contains($0.url.pathExtension.lowercased()) }
        guard !supported.isEmpty else { return }
        if let split = (window?.windowController as? MainWindowController)?.mainSplitViewController {
            guard split.viewerController.drawnReferenceBundle?.viewer === viewController,
                  split.inspectorController.viewModel.readStyleSectionViewModel.classifierEvidenceCapabilities == nil else { return }
        }
        let item = NSMenuItem(title: "Create Coverage Region Tracks…", action: #selector(createCoverageRegions(_:)), keyEquivalent: "")
        item.target = self
        if supported.count == 1 { item.representedObject = supported[0].trackId }
        menu.addItem(item)
    }

    @objc private func createCoverageRegions(_ sender: NSMenuItem) {
        guard let split = (window?.windowController as? MainWindowController)?.mainSplitViewController,
              let drawn = split.viewerController.drawnReferenceBundle, drawn.viewer === viewController,
              drawn.url.standardizedFileURL == currentReferenceBundle?.url.standardizedFileURL else { return }
        split.inspectorController.presentCoverage(in: drawn.url, track: sender.representedObject as? String)
    }
}

extension InspectorViewController {
    func presentCoverage(in bundle: URL, track: String?, previous: SavedCoverageReport? = nil) {
        let model = viewModel.readStyleSectionViewModel
        guard let split = parent as? MainSplitViewController,
              let drawn = split.viewerController.drawnReferenceBundle,
              drawn.url.standardizedFileURL == bundle.standardizedFileURL,
              model.confidenceBundleURL?.standardizedFileURL == bundle.standardizedFileURL,
              model.classifierEvidenceCapabilities == nil,
              let chosen = track ?? model.selectedVisibleAlignmentTrackID ?? model.visibleAlignmentTrackOptions.first?.id,
              model.visibleAlignmentTrackOptions.contains(where: { $0.id == chosen }) else { return }
        let host = NSHostingController(rootView: AnyView(EmptyView()))
        host.rootView = AnyView(CoverageRegionForm(
            model: model, bundle: bundle, route: operationRouteContext(for: bundle),
            track: chosen, selection: drawn.viewer.explicitAlignmentSelection, previous: previous
        ) { [weak self, weak host, weak split] arguments in
            if let host { split?.dismiss(host) }
            guard let arguments, let split, let self,
                  split.viewerController.drawnReferenceBundle?.url.standardizedFileURL == bundle.standardizedFileURL else { return }
            self.saveCoverage(in: bundle, arguments: ["--bundle", bundle.path] + arguments)
        })
        split.presentAsSheet(host)
    }

    static func saveCoverage(commandFor arguments: [String]) -> String {
        OperationCenter.buildCLICommand(subcommand: "bam coverage-regions", args: arguments)
    }

    func saveCoverage(in bundle: URL, arguments: [String]) {
        guard viewModel.readStyleSectionViewModel.confidenceBundleURL?.standardizedFileURL == bundle.standardizedFileURL else { return }
        switch OperationCenter.shared.begin(
            title: "Create Coverage Region Tracks", detail: "Measuring uncapped depth", operationType: .mapping,
            targetBundleURL: bundle,
            cliCommand: Self.saveCoverage(commandFor: arguments),
            routeContext: operationRouteContext(for: bundle)
        ) {
        case .refused: return
        case .started(let id):
            Self.runAlignmentLeafThroughCLI(arguments: ["bam", "coverage-regions"] + arguments, operationID: id) {
                [weak self] result in
                switch result {
                case .failure(let error):
                    OperationCenterCLIBridge.failOperation(id, detail: error.localizedDescription, fallbackMessage: "Coverage failed")
                case .success(let completion):
                    OperationCenterCLIBridge.completeOperation(
                        id, detail: "Saved coverage tracks",
                        outputURLs: completion.outputs.map { URL(fileURLWithPath: $0) }, committed: true
                    )
                    guard let self, self.viewModel.readStyleSectionViewModel.confidenceBundleURL == bundle,
                          self.viewModel.readStyleSectionViewModel.hasAlignmentTracks,
                          let split = self.parent as? MainSplitViewController else { return }
                    do {
                        if split.viewerController.activeMappingViewportController != nil {
                            try split.viewerController.reloadMappingViewerBundleIfDisplayed()
                        } else if self.viewModel.documentSectionViewModel.bundleURL?.standardizedFileURL == bundle {
                            try split.viewerController.displayBundle(at: bundle)
                        }
                    } catch {
                        self.presentSimpleAlert(title: "Tracks saved. Reopen the mapping.", message: error.localizedDescription)
                    }
                }
            }
        }
    }
}
