// SPDX-License-Identifier: MIT
import LungfishCore
import LungfishIO
import LungfishPangenomeUI
import LungfishWorkflow
import SwiftUI

/// The mapping dialog owns selection, the readiness footer and Run, just as for linear mappers.
struct PangenomeMappingPane: View {
    @Bindable var state: FASTQOperationDialogState
    @State private var references = [URL]()
    @State private var reference: URL?
    @State private var files = [URL]()
    @State private var preset = ""
    @State private var interleaved = false
    @State private var paired = false
    @State private var threads = min(16, max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
    @State private var checking = true
    @State private var failure: String?
    @State private var revision = 0
    @State private var preparedInputs: [URL]?
    private struct Preparation: Equatable {
        let reads: [URL]
        let revision: Int
    }

    private var problem: String? {
        guard state.projectURL != nil, state.canWritePangenomeResult else { return "Open a writable project." }
        if checking { return "Checking project reads, references and vg Giraffe…" }
        if let failure { return failure }
        if reference == nil { return "Choose an indexed GBZ reference." }
        if preset.isEmpty { return "Choose the read type for this sample." }
        if files.count == 2 && !paired { return "Confirm these files are a matched pair, or select a single sample." }
        return nil
    }

    private func referenceName(_ url: URL) -> String {
        guard let root = state.projectURL else { return url.lastPathComponent }
        return url.deletingPathExtension().pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Reference").font(.subheadline).foregroundStyle(.secondary)
                    if checking {
                        ProgressView("Checking project…").controlSize(.small)
                    } else if !references.isEmpty {
                        Picker("Reference", selection: $reference) {
                            if references.count > 1 { Text("Choose a pangenome…").tag(URL?.none) }
                            ForEach(references, id: \.self) { url in
                                Text(verbatim: referenceName(url)).tag(Optional(url))
                            }
                        }
                        .labelsHidden().pickerStyle(.menu)
                        .accessibilityIdentifier("pangenome-mapping-reference")
                        Text("vg Giraffe searches the entire graph.").font(.callout).foregroundStyle(.secondary)
                    }
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Reads").font(.subheadline).foregroundStyle(.secondary)
                    ForEach(Array(files.enumerated()), id: \.offset) { index, url in
                        Text(verbatim: (files.count == 2 ? "R\(index + 1)   " : "") + url.lastPathComponent)
                            .lineLimit(1).truncationMode(.middle).help(url.path)
                    }
                    if interleaved {
                        Text("Paired ends in one interleaved file").font(.callout)
                    } else if files.count == 2 {
                        HStack {
                            Toggle("Paired ends", isOn: $paired)
                            Button("Swap R1 and R2") { files.swapAt(0, 1) }
                        }
                    }
                    Picker("Read type", selection: $preset) {
                        if preset.isEmpty { Text("Choose read type…").tag("") }
                        ForEach(PanMapRequest.presets, id: \.self) { value in
                            Text(PanMapRequest.presetLabel(value)).tag(value)
                        }
                    }.disabled(files.count == 2 || interleaved)
                }
                Divider()
                DisclosureGroup("Advanced") {
                    Text("Alignments supports indexes up to 1 GiB, 10 million mapped ends, 20 million steps and 1 million distinct nodes. Larger runs keep the summary and files.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Stepper("Threads \(threads)", value: $threads,
                            in: 1...max(1, min(256, ProcessInfo.processInfo.activeProcessorCount)))
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: Preparation(reads: state.selectedInputURLs, revision: revision)) { await prepare() }
        .onReceive(NotificationCenter.default.publisher(for: .managedResourcesDidChange)) { _ in
            revision += 1
        }
        .onChange(of: problem, initial: true) { _, reason in
            state.updateEmbeddedReadiness(reason == nil, for: .giraffe)
            state.updateEmbeddedReadinessDetail(reason, for: .giraffe)
        }
        .onChange(of: state.embeddedRunTrigger) {
            guard state.selectedToolID == .giraffe, problem == nil, let reference,
                  let project = state.projectURL else { return }
            state.pendingPangenomeRequest = PangenomeReadMapping(
                project: project, graph: reference, reads: files, sample: nil,
                paired: paired, preset: preset, threads: threads)
        }
    }

    private func prepare() async {
        guard let project = state.projectURL, state.canWritePangenomeResult else {
            checking = false
            return
        }
        checking = true
        failure = nil
        let chosen = state.selectedInputURLs
        do {
            let (reads, graphs, detected, pairs) = try await Self.resolve(chosen, project: project)
            try Task.checkCancellation()
            let sameSelection = preparedInputs == chosen && files == reads && interleaved == pairs
            preparedInputs = chosen
            files = reads
            interleaved = pairs
            if !sameSelection {
                paired = pairs || (reads.count == 2 && chosen.count == 1)
                preset = detected
            }
            references = graphs
            if !sameSelection || reference.map(graphs.contains) != true {
                reference = graphs.count == 1 ? graphs.first : nil
            }
            _ = try await CondaManager.shared.verifiedVGURL()
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.localizedDescription
        }
        if !Task.isCancelled { checking = false }
    }

    @concurrent static func resolve(_ chosen: [URL], project: URL) async throws -> ([URL], [URL], String, Bool) {
        var reads = try PanMapRequest.readFiles(from: chosen, project: project)
        let request = PanMapRequest(reads: reads, preset: "short", threads: 1, paired: reads.count == 2)
        if let problem = request.problem(in: project) { throw PanError(problem) }
        let graphs = try PangenomeBundle.indexedGBZs(in: project)
        guard !graphs.isEmpty else { throw PanError("Choose File > Import Pangenome… to add a GBZ reference to this project.") }
        if let pair = MappingInputResolver.looseMatePair(in: reads) { reads = [pair.r1, pair.r2] }
        let types = Set(chosen.compactMap { MappingReadClass.detect(fromInputURL: $0) })
        guard !types.contains(.pacBioCLR) else { throw PanError("vg Giraffe has no PacBio CLR preset.") }
        guard types.count <= 1 else { throw PanError("Select reads from a single sequencing platform.") }
        var interleaved = false
        if reads.count == 1, let file = reads.first {
            // Sample only for the dialog. The workflow checks every pair before starting Giraffe.
            let layout = FASTQReadLayoutClassifier.classify(inputURL: file, limit: 4096)
            guard layout.matePairs == 0 || layout.unpairedRecords == 0 else {
                throw PanError("Separate unpaired reads from interleaved pairs before mapping.")
            }
            interleaved = layout.matePairs > 0 && layout.unpairedRecords == 0
        }
        if reads.count == 2 || interleaved {
            guard types.isEmpty || types.contains(.illuminaShortReads) else {
                throw PanError("Choose one long-read file at a time.")
            }
            return (reads, graphs, "short", interleaved)
        }
        let preset = switch types.first {
        case .illuminaShortReads: "short"
        case .pacBioHiFi: "hifi"
        case .ontReads: "ont"
        default: ""
        }
        return (reads, graphs, preset, false)
    }
}
