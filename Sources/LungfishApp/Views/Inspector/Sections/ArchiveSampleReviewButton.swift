import SwiftUI
import LungfishIO
import LungfishKit
import LungfishWorkflow

/// The review panel receives only file locations. It has no binding to the
/// wizard's analysis settings or readiness checks.
struct ArchiveSampleReviewButton: View {
    let inputs: [URL]
    let project: URL?
    var includeImports = false

    @State private var open = false
    @State private var samples = [URL]()
    @State private var selection: URL?
    @State private var problem: String?
    @State private var search = ""
    @State private var comparing = false

    var body: some View {
        Button(includeImports ? "Review Project Imports…" : "Review Submitted Descriptions…") { open = true }
            .accessibilityIdentifier("review-archive-descriptions")
            .sheet(isPresented: $open) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Submitted descriptions").font(.headline)
                        Spacer()
                        if includeImports, let project {
                            Button("Compare Archived Samples…") { comparing = true }
                                .sheet(isPresented: $comparing) {
                                    ArchiveComparison(imports: project.appendingPathComponent("Imports", isDirectory: true))
                                }
                        }
                        Button("Done") { open = false }.keyboardShortcut(.cancelAction)
                    }
                    Text("These statements are unverified. Reviews are saved separately and leave all analysis choices unchanged.")
                    if let problem { Text(problem).foregroundStyle(.red) }
                    HStack(alignment: .top) {
                        VStack {
                            TextField("Find sample", text: $search)
                            List(selection: $selection) {
                                ForEach(samples, id: \.self) { url in
                                    if search.isEmpty || url.lastPathComponent.localizedCaseInsensitiveContains(search) {
                                        Text(url.deletingPathExtension().lastPathComponent)
                                            .help(url.path).tag(url)
                                    }
                                }
                            }
                        }.frame(width: 210)
                        if let selection {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(selection.lastPathComponent).font(.headline)
                                    if FASTQBundle.isBundleURL(selection) {
                                        SRAArchiveSection(
                                            bundle: selection, legacyRun: nil,
                                            route: OperationRouteContext(projectURL: project, windowStateScopeID: nil),
                                            reviewOnly: true
                                        ).id(selection)
                                    } else {
                                        Text("No FASTQ bundle. The submitted description is unknown.")
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }.padding(18).frame(width: 750, height: 490)
                .task {
                    problem = nil
                    do {
                        samples = try await Self.bundles(inputs: inputs, project: project, includeImports: includeImports)
                        selection = samples.first
                    } catch { problem = error.localizedDescription }
                }
            }
    }

    @concurrent static func bundles(inputs: [URL], project: URL?, includeImports: Bool) async throws -> [URL] {
        var result = [URL]()
        var seen = Set<String>()
        func add(_ url: URL) {
            let root = url.resolvingSymlinksInPath().standardizedFileURL
            if seen.insert(root.path).inserted { result.append(root) }
        }
        for input in inputs {
            let parent = input.deletingLastPathComponent()
            add(FASTQBundle.isBundleURL(parent) ? parent : input)
        }
        if includeImports, let project {
            let imports = project.resolvingSymlinksInPath().appendingPathComponent("Imports", isDirectory: true)
            guard FileManager.default.fileExists(atPath: imports.path) else { return result }
            guard try imports.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
            let urls = try FileManager.default.contentsOfDirectory(
                at: imports, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
            )
            for url in urls.sorted(by: { $0.path < $1.path }) {
                try Task.checkCancellation()
                let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard info.isSymbolicLink != true, info.isDirectory == true, FASTQBundle.isBundleURL(url) else { continue }
                add(url)
            }
        }
        return result
    }
}

private struct ArchiveComparison: View {
    let imports: URL
    @Environment(\.dismiss) private var dismiss
    @State private var source: Source?
    @State private var problem: String?
    @State private var exported: URL?
    @State private var preview = false

    private struct Source: Sendable {
        let samples: ArchiveSampleTable
        let memory: ReportTableMemory
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Archived samples").font(.headline)
                Spacer()
                if let exported {
                    Button("Preview Saved Report") { preview = true }
                        .sheet(isPresented: $preview) { ReportPreview(url: exported) }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Latest snapshots in Imports. Exports include visible reviewer names, notes and corrections. Bundles without a snapshot are omitted.")
                .foregroundStyle(.secondary)
            if let source {
                NativeReportTable(url: imports, table: source.samples.table, digest: source.samples.digest,
                                  memory: source.memory, exported: $exported, archiveSamples: true)
            } else if let problem {
                Text(problem).textSelection(.enabled)
            } else {
                ProgressView("Reading archived descriptions…")
            }
        }
        .padding(18)
        .frame(minWidth: 680, idealWidth: 920, minHeight: 420, idealHeight: 520)
        .task(id: imports) {
            do { source = try await Self.load(imports) }
            catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }

    @concurrent private static func load(_ imports: URL) async throws -> Source {
        try Source(samples: ArchiveSampleTable.load(imports: imports), memory: ReportTableMemory(url: imports))
    }
}
