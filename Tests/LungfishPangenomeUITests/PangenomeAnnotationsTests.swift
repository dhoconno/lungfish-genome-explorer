// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import LungfishCore
@testable import LungfishIO
@testable import LungfishPangenomeUI
import LungfishTestSupport
import Testing

struct PangenomeAnnotationsTests {
    private typealias Provider = PangenomeAnnotations

    private func track(_ contig: String = "chrA", reference: String = "Build.2",
                       first: Int = 1, last: Int = 100) -> PanGBZ.Track {
        PanGBZ.Track(reference: reference, contig: contig, first: first, last: last)
    }

    private func fixture(_ root: URL, assembly: String = "Build.2", accession: String? = "ACC.2",
                         length: Int64 = 100, additionalRows: String = "") throws -> URL {
        let project = root.appendingPathComponent("Experiment.lungfish", isDirectory: true)
        let bundle = project.appendingPathComponent("References/Genome.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let bed = root.appendingPathComponent("input.bed")
        let records = """
        chrA\t0\t10\tALPHA\t0\t+\t0\t10\t0\t1\t10\t0\tgene\tID=a1
        chrA\t0\t10\tALPHA\t0\t+\t0\t10\t0\t1\t10\t0\tgene\tID=a1
        chrA\t4\t8\tALPHA\t0\t+\t4\t8\t0\t1\t4\t0\tgene\tID=a2
        chrA\t0\t10\tExon 1\t0\t+\t0\t10\t0\t1\t10\t0\texon\tParent=a1;ID=e1;gene=ALPHA;gene_id=a1
        chrA\t2\t7\tProtein\t0\t+\t2\t7\t0\t2\t2,2\t0,3\tCDS\tprotein_id=p1;gene=ALPHA
        chrA\t2\t8\tTranscript\t0\t+\t2\t8\t0\t1\t6\t0\tmRNA\ttranscript_id=t1;gene=ALPHA
        chrA\t2\t3\tSwitch\t0\t.\t2\t3\t0\t1\t1\t0\tregulatory_region\tID=s1
        chrA\t10\t30\tAlias\t0\t-\t10\t30\t0\t1\t20\t0\tgene\tgene=ALPHA_L;ID=locusL
        chrB\t99\t100\tALPHA\t0\t+
        chra\t10\t20\tALPHA\t0\t+
        duplicate\t20\t30\tALPHA\t0\t+
        """
        try (records + "\n" + additionalRows).write(to: bed, atomically: true, encoding: .utf8)
        let database = bundle.appendingPathComponent("genes.db")
        let count = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)
        let chromosomes = ["chrA", "chrB"].map { name in
            ChromosomeInfo(name: name, length: length, offset: 0, lineBases: 100, lineWidth: 101,
                           aliases: [String(name.suffix(1)), "duplicate"])
        }
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "Test genome", identifier: "org.lungfish.example",
            source: SourceInfo(organism: "Test", assembly: assembly, assemblyAccession: accession),
            genome: GenomeInfo(path: "seq.fa", indexPath: "seq.fa.fai", totalLength: 2 * length, chromosomes: chromosomes),
            annotations: [AnnotationTrackInfo(
                id: "genes", name: "Test genes", path: "genes.db", databasePath: "genes.db",
                annotationType: .custom, featureCount: count, source: "Test"
            )]
        )
        try manifest.save(to: bundle)
        return project
    }

    @Test func geneSearchKeepsDistinctLociAndReturnsExactMatchesFirst() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let list = try await Provider.sources(project: project)
        let source = try #require(list.first)
        #expect(list.count == 1)
        #expect(Provider.matches(source: source, reference: "ACC.2"))
        #expect(!Provider.matches(source: source, reference: "ACC"))
        #expect(!Provider.matches(source: source, reference: "Build"))
        let file = source.url.appendingPathComponent("genes.db")
        let original = try Data(contentsOf: file)
        let hits = try await Provider.search(source: source, tracks: [track(), track("chrB")],
                                             query: "alpha", range: nil, confirmed: false)
        #expect(hits.map(\.name) == ["ALPHA", "ALPHA", "ALPHA", "ALPHA_L"])
        #expect(hits.map(\.range) == [1...10, 5...8, 100...100, 11...30])
        #expect(hits.map(\.id) == ["a1", "a2", "ALPHA", "locusL"])
        #expect(hits.last?.strand == "-")
        #expect(hits.allSatisfy { $0.trackID == "genes" && $0.renderKey != nil })
        let literal = try await Provider.search(source: source, tracks: [track()], query: "_",
                                                range: nil, confirmed: false)
        #expect(literal.map(\.id) == ["locusL"])
        #expect(try Data(contentsOf: file) == original)
    }

    @Test func visibleBasesKeepFullGeneBoundariesAndRespectAliases() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let list = try await Provider.sources(project: project)
        let source = try #require(list.first)
        for (base, expected) in [(10, 1...10), (11, 11...30)] {
            let genes = try await Provider.search(source: source, tracks: [track("A")], query: "",
                                                  range: base...base, confirmed: false)
            #expect(genes.map(\.range) == [expected])
            #expect(genes.first?.track.contig == "A")
        }
        for invalid in [track("duplicate"), track("chra"), track(last: 101), track(reference: "Build.1")] {
            await #expect(throws: PanError.self) {
                try await Provider.search(source: source, tracks: [invalid], query: "ALPHA",
                                          range: nil, confirmed: true)
            }
        }
        let partial = try await Provider.search(source: source, tracks: [track(first: 5)], query: "alpha",
                                                range: nil, confirmed: false)
        #expect(partial.map(\.range) == [5...8, 11...30])
    }

    @Test func unknownAssemblyRequiresExplicitConfirmationAndSourceRevalidation() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root, assembly: "Unknown", accession: nil)
        let list = try await Provider.sources(project: project)
        let source = try #require(list.first)
        #expect(Provider.requiresConfirmation(source: source))
        #expect(!Provider.matches(source: source, reference: "Unknown"))
        await #expect(throws: PanError.self) {
            try await Provider.search(source: source, tracks: [track()], query: "ALPHA", range: nil, confirmed: false)
        }
        let confirmed = try await Provider.search(source: source, tracks: [track()], query: "ALPHA",
                                                   range: nil, confirmed: true)
        #expect(confirmed.count == 3)
        let manifest = source.url.appendingPathComponent(BundleManifest.filename)
        let text = try String(contentsOf: manifest, encoding: .utf8)
        try text.replacingOccurrences(of: "Unknown", with: "Build.1").write(to: manifest, atomically: true, encoding: .utf8)
        await #expect(throws: PanError.self) {
            try await Provider.search(source: source, tracks: [track()], query: "ALPHA", range: nil, confirmed: true)
        }
    }

    @Test func projectDiscoveryIgnoresNestedProjectsAndEscapedFiles() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let list = try await Provider.sources(project: project)
        let source = try #require(list.first)
        let manager = FileManager.default
        let nested = project.appendingPathComponent("Inner.lungfish")
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        try manager.copyItem(at: source.url, to: nested.appendingPathComponent("Nested.lungfishref"))
        let outside = root.appendingPathComponent("Outside.lungfishref")
        try manager.copyItem(at: source.url, to: outside)
        try manager.createSymbolicLink(at: project.appendingPathComponent("Link.lungfishref"), withDestinationURL: outside)
        let remaining = try await Provider.sources(project: project)
        #expect(remaining == [source])
        let journal = source.url.appendingPathComponent("genes.db-wal")
        try manager.createSymbolicLink(at: journal, withDestinationURL: outside.appendingPathComponent("genes.db"))
        let linkedJournal = try await Provider.sources(project: project)
        #expect(linkedJournal.isEmpty)
        try manager.removeItem(at: journal)
        let db = source.url.appendingPathComponent("genes.db")
        try manager.removeItem(at: db)
        try manager.createSymbolicLink(at: db, withDestinationURL: outside.appendingPathComponent("genes.db"))
        let escaped = try await Provider.sources(project: project)
        #expect(escaped.isEmpty)
        await #expect(throws: PanError.self) {
            try await Provider.search(source: source, tracks: [track()], query: "ALPHA", range: nil, confirmed: false)
        }
    }

    @Test func nativeDrawerReceivesReadOnlyDatabaseAndExactTrackScope() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let list = try await Provider.sources(project: project)
        let source = try #require(list.first)
        let index = try await Provider.index(source: source, tracks: [track("A")], confirmed: false)
        #expect(index.tracks == ["A": track("A"), "chrA": track("A")])
        #expect(index.databases.count == 1)
        let handle = try #require(index.databases.first)
        #expect(handle.trackId == "genes")
        #expect(handle.name == "Test genes")
        let rows = try handle.db.queryForTableExport(allowedChromosomes: Set(index.tracks.keys), limit: 100)
        #expect(Set(rows.map(\.type)) == ["gene", "exon", "mRNA", "CDS", "regulatory_region"])
        #expect(rows.allSatisfy { $0.chromosome == "chrA" })
        #expect(Set(rows.compactMap(\.rowID)).count == rows.count)
        #expect(throws: AnnotationDatabaseError.self) {
            try handle.db.insertAnnotation(name: "No writes", type: "gene", chromosome: "chrA",
                                           start: 0, end: 1, strand: ".", attributes: nil, geneName: nil)
        }
        await #expect(throws: PanError.self) {
            try await Provider.index(source: source, tracks: [track(reference: "Build.1")], confirmed: true)
        }
    }

    @Test func allFeaturesKeepChildNamesTypesIDsAndSpans() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let list = try await Provider.sources(project: project)
        let source = try #require(list.first)
        let all = try await Provider.search(source: source, tracks: [track()], query: "",
                                            range: 3...3, confirmed: false, types: [])
        #expect(Set(all.map(\.type)) == ["gene", "exon", "mRNA", "CDS", "regulatory_region"])
        #expect(all.map(\.range) == [1...10, 1...10, 1...10, 3...3, 3...7, 3...8])
        #expect(all.allSatisfy { $0.trackID == "genes" })
        let index = try await Provider.index(source: source, tracks: [track()], confirmed: false)
        let database = try #require(index.databases.first)
        let rows = try database.db.queryForTableExport(allowedChromosomes: Set(index.tracks.keys), limit: 100)
        let overlapping = rows.filter { $0.start <= 2 && $0.end > 2 }
        let keys = overlapping.compactMap(\.rowID).map { "\(database.trackId):\($0)" }
        #expect(Set(all.compactMap(\.renderKey)) == Set(keys))
        let filtered = try await Provider.search(source: source, tracks: [track()], query: "ALPHA",
                                                 range: nil, confirmed: false, types: ["exon", "CDS", "mRNA"])
        #expect(filtered.map(\.name) == ["Exon 1", "Protein", "Transcript"])
        #expect(filtered.map(\.id) == ["e1", "p1", "t1"])
        #expect(filtered.map(\.type) == ["exon", "CDS", "mRNA"])
        let cds = try #require(filtered.first { $0.type == "CDS" })
        #expect(cds.qualifiers["protein_id"] == "p1")
        #expect(cds.blocks == [3...4, 6...7])
        #expect(cds.range.contains(5) && !cds.blocks.contains { $0.contains(5) })
        let single = try #require(all.first { $0.type == "regulatory_region" })
        #expect(single.blocks == [3...3])
        #expect(single.id == "s1" && single.range == 3...3 && single.strand == ".")
    }

    @Test @MainActor func crowdedGraphLaneLimitsWideQueriesAndReportsOverflowAtDetailScale() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let exons = (1...5_001).map { i in
            "chrA\t0\t10\tE\(i)\t0\t+\t0\t10\t0\t1\t10\t0\texon\tID=exon\(i)\n"
        }.joined()
        let project = try fixture(root, length: 25_000, additionalRows: exons)
        let genes = GBZGenes(project: project)
        let guide = track(last: 25_000)
        await genes.discover(guide.reference)
        genes.searching = true
        let wide = try #require(genes.laneRequest(for: guide, range: 1...5_001, isAlignment: false))
        let loci = try await wide.read()
        #expect(loci.map(\.id) == ["a1", "a2", "locusL"])
        let detail = try #require(genes.laneRequest(for: guide, range: 1...5_000, isAlignment: false))
        do {
            _ = try await detail.read()
            Issue.record("A crowded feature query must report its limit instead of returning an empty or partial lane")
        } catch let error as PanError {
            #expect(error.localizedDescription.contains("Too many matching features"))
        }
        let alignment = try #require(genes.laneRequest(for: guide, range: 1...5_001, isAlignment: true))
        #expect(alignment.types?.isEmpty == true)
    }

    @Test @MainActor func guideSwitchInvalidatesOldAnnotationsAndKeepsEveryFeatureType() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let genes = GBZGenes(project: project)
        await genes.discover("Build.2")
        let request = try #require(genes.intervalRequest(for: track(), range: 3...3, allFeatures: true))
        let features = try await request.read()
        let db = try AnnotationDatabase(url: request.source.url.appendingPathComponent("genes.db"), readWrite: false)
        let folded = try db.queryForTableExport(chromosome: "chrA", regionStart: 10, regionEnd: 11, limit: 100)
        let exact = try db.queryForTableExport(chromosome: "chrA", exactChromosome: true,
                                               regionStart: 10, regionEnd: 11, limit: 100)
        #expect(folded.contains { $0.chromosome == "chra" })
        #expect(exact.allSatisfy { $0.chromosome == "chrA" })
        #expect(exact.map(\.name) == ["Alias"])
        #expect(Set(features.map(\.type)) == ["gene", "exon", "CDS", "mRNA", "regulatory_region"])
        #expect(genes.intervalRequest(for: track(reference: "Other"), range: 3...3, allFeatures: true) == nil)
        let other = try #require(genes.intervalRequest(for: track("chrB"), range: 3...3, allFeatures: true))
        #expect(other != request)
        let empty = try await other.read()
        #expect(empty.isEmpty)
        genes.visibleKeys = ["genes:1"]
        genes.hiddenTracks = ["genes"]
        await genes.refresh("Build.2")
        #expect(genes.visibleKeys == nil && genes.hiddenTracks.isEmpty)
        #expect(genes.intervalRequest(for: track(), range: 3...3, allFeatures: true) != request)
        genes.selected = features.first
        await genes.discover("Other")
        #expect(genes.selected == nil && genes.source == nil)
    }

    private func embed(in project: URL, bundle: GBZAnnotationBundle, assembly: String = "Build.2") throws -> URL {
        let fm = FileManager.default
        let folder = bundle.url.appendingPathComponent("Annotations", isDirectory: true)
        let source = project.appendingPathComponent("References/Genome.lungfishref")
        let target = folder.appendingPathComponent("Guide.lungfishref", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: bundle.url.appendingPathComponent("manifest.json"))
        try fm.copyItem(at: source, to: target)
        let data = try Data(contentsOf: target.appendingPathComponent(BundleManifest.filename))
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let catalog: [String: Any] = [
            "schemaVersion": 1, "graphSHA256": bundle.digest,
            "assemblies": [["assembly": assembly, "manifest": "Guide.lungfishref/manifest.json", "manifestSHA256": hash]]
        ]
        try JSONSerialization.data(withJSONObject: catalog).write(to: folder.appendingPathComponent("index.json"))
        return target
    }

    @Test @MainActor func onlyTheActiveGraphCanSupplyEmbeddedAnnotations() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let graph = GBZAnnotationBundle(url: project.appendingPathComponent("Imports/Active.lungfishpan"),
                                        digest: String(repeating: "1", count: 64))
        let sibling = GBZAnnotationBundle(url: project.appendingPathComponent("Imports/Other.lungfishpan"),
                                          digest: graph.digest)
        _ = try embed(in: project, bundle: sibling)
        let genes = GBZGenes(project: project, bundle: graph)
        await genes.discover("Build.2")
        #expect(genes.sources.count == 1)
        #expect(genes.source?.isEmbedded == false)

        let embedded = try embed(in: project, bundle: graph)
        await genes.discover("Build.2")
        #expect(genes.sources.count == 2)
        #expect(genes.source?.url.path == embedded.path)
        #expect(genes.source?.isEmbedded == true)
        let external = try #require(genes.sources.first { !$0.isEmbedded })
        genes.bind(external, to: "Build.2")
        await genes.discover("Build.2")
        #expect(genes.source == external)
        try FileManager.default.removeItem(at: project.appendingPathComponent("References"))
        await genes.discover("Other")
        #expect(genes.source == nil)
        await genes.discover("Build.2")
        #expect(genes.sources.count == 1)
        let request = try #require(genes.intervalRequest(for: track(), range: 3...3, allFeatures: true))
        let features = try await request.read()
        #expect(Set(features.map(\.type)) == ["gene", "exon", "CDS", "mRNA", "regulatory_region"])
    }

    @Test func partialGuideUsesOnlyOverlappingCoordinatesAndRetainsOriginalBlocks() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let graph = GBZAnnotationBundle(url: project.appendingPathComponent("Imports/Active.lungfishpan"),
                                        digest: String(repeating: "2", count: 64))
        _ = try embed(in: project, bundle: graph)
        let sources = try await Provider.sources(project: project, bundle: graph, reference: "Build.2")
        let embedded = sources.first(where: \.isEmbedded)
        let source = try #require(embedded)
        let guide = track(first: 4, last: 6)
        let index = try await Provider.index(source: source, tracks: [guide], confirmed: false)
        #expect(index.guideRange(chromosome: "chrA", start: 0, end: 3) == nil)
        #expect(index.guideRange(chromosome: "chrA", start: 6, end: 10) == nil)
        #expect(index.guideRange(chromosome: "chrA", start: 3, end: 101) == nil)
        #expect(index.guideRange(chromosome: "chrA", start: 0, end: 4) == 4...4)
        #expect(index.guideRange(chromosome: "A", start: 5, end: 10) == 6...6)
        let hits = try await Provider.search(source: source, tracks: [guide], query: "",
                                             range: 4...6, confirmed: false, types: [])
        let cds = try #require(hits.first { $0.type == "CDS" })
        #expect(cds.fullRange == 3...7)
        #expect(cds.range == 4...6)
        #expect(cds.blocks == [3...4, 6...7])
        #expect(!hits.contains { $0.name == "Switch" })
    }

    @Test @MainActor func mismatchedGraphAndChangedEmbeddedManifestAreRefused() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let graph = GBZAnnotationBundle(url: project.appendingPathComponent("Imports/Active.lungfishpan"),
                                        digest: String(repeating: "3", count: 64))
        let embedded = try embed(in: project, bundle: graph)
        let other = GBZAnnotationBundle(url: graph.url, digest: String(repeating: "4", count: 64))
        await #expect(throws: PanError.self) {
            try await Provider.sources(project: project, bundle: other, reference: "Build.2")
        }
        let genes = GBZGenes(project: project, bundle: graph)
        await genes.discover("Build.2")
        let request = try #require(genes.intervalRequest(for: track(), range: 3...3, allFeatures: true))
        let manifest = embedded.appendingPathComponent(BundleManifest.filename)
        var content = try Data(contentsOf: manifest)
        content.append(32)
        try content.write(to: manifest)
        await #expect(throws: PanError.self) { try await request.read() }
        await genes.discover("Build.2")
        #expect(genes.source == nil)
        #expect(genes.sourceError != nil)
    }

    @Test @MainActor func comparisonLooksUpOtherEmbeddedGuidesWithoutAddingThemToTheGuideMenu() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let graph = GBZAnnotationBundle(url: project.appendingPathComponent("Imports/Active.lungfishpan"),
                                        digest: String(repeating: "5", count: 64))
        let first = try embed(in: project, bundle: graph)
        let folder = first.deletingLastPathComponent()
        let second = folder.appendingPathComponent("Second.lungfishref", isDirectory: true)
        try FileManager.default.copyItem(at: first, to: second)
        let manifest = second.appendingPathComponent(BundleManifest.filename)
        let original = try String(contentsOf: manifest, encoding: .utf8)
        let changed = Data(original.replacingOccurrences(of: "Build.2", with: "Build.3").utf8)
        try changed.write(to: manifest)
        let digest = SHA256.hash(data: changed).map { String(format: "%02x", $0) }.joined()
        let index = folder.appendingPathComponent("index.json")
        let data = try Data(contentsOf: index)
        var catalog = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entries = try #require(catalog["assemblies"] as? [[String: String]])
        entries.append(["assembly": "Build.3", "manifest": "Second.lungfishref/manifest.json", "manifestSHA256": digest])
        catalog["assemblies"] = entries
        try JSONSerialization.data(withJSONObject: catalog).write(to: index)

        let genes = GBZGenes(project: project, bundle: graph)
        await genes.discover("Build.2")
        #expect(genes.sources.filter(\.isEmbedded).map(\.assembly) == ["Build.2"])
        let guide = track()
        let request = try #require(genes.intervalRequest(for: guide, range: 1...1, allFeatures: false))
        let hits = try await request.read()
        let feature = try #require(hits.first { $0.name == "ALPHA" })
        let tracks = [guide, track(reference: "Build.3", first: 4, last: 6), track(reference: "Missing")]
        let sources = GBZCohortLabels.Sources(genes)
        let labels = try await GBZCohortLabels.load(sources: sources, tracks: tracks, feature: feature)
        #expect(labels.byReference["Build.2"]?.map(\.range) == [1...10, 5...8])
        #expect(labels.byReference["Build.3"]?.map(\.range) == [4...6, 5...6])
        #expect(labels.byReference["Missing"] == nil)
        #expect(genes.sources.allSatisfy { $0.assembly != "Build.3" })

        // Corruption in one copy is missing evidence, never a negative match.
        try Data(original.utf8).write(to: manifest)
        genes.refreshID = UUID()
        let refreshed = GBZCohortLabels.Sources(genes)
        #expect(refreshed != sources)
        let updated = try await GBZCohortLabels.load(sources: refreshed, tracks: tracks, feature: feature)
        #expect(updated.byReference["Build.2"]?.count == 2)
        #expect(updated.byReference["Build.3"] == nil)
    }

    private func seal(_ bundle: GBZAnnotationBundle, tracks: [[String: String]]?) throws {
        let catalogURL = bundle.url.appendingPathComponent("Annotations/index.json")
        let bytes = try Data(contentsOf: catalogURL)
        var catalog = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var entries = try #require(catalog["assemblies"] as? [[String: Any]])
        entries[0]["tracks"] = tracks
        catalog["assemblies"] = entries
        let data = try JSONSerialization.data(withJSONObject: catalog)
        try data.write(to: catalogURL)
        let binding = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try JSONSerialization.data(withJSONObject: ["annotationIndexSHA256": binding])
            .write(to: bundle.url.appendingPathComponent("manifest.json"))
    }

    @Test func sealedDatabaseEditsAreRejectedDuringUseAndAfterReopening() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let graph = GBZAnnotationBundle(url: project.appendingPathComponent("Imports/Sealed.lungfishpan"),
                                        digest: String(repeating: "6", count: 64))
        let embedded = try embed(in: project, bundle: graph)
        let database = embedded.appendingPathComponent("genes.db")
        let digest = SHA256.hash(data: try Data(contentsOf: database)).map { String(format: "%02x", $0) }.joined()
        try seal(graph, tracks: [["id": "genes", "path": "genes.db", "sha256": digest]])
        let list = try await Provider.sources(project: project, bundle: graph, reference: "Build.2")
        let candidate = list.first(where: \.isEmbedded)
        let source = try #require(candidate)
        let guide = track()
        let before = try await Provider.search(source: source, tracks: [guide], query: "ALPHA", range: nil, confirmed: false)
        #expect(!before.isEmpty)
        do {
            let db = try AnnotationDatabase(url: database, readWrite: true)
            try db.insertAnnotation(name: "EXTRA", type: "gene", chromosome: "chrA", start: 5, end: 7,
                                    strand: "+", attributes: nil, geneName: nil)
            let rows = try db.queryForTableExport(nameFilter: "EXTRA", limit: 5)
            #expect(rows.count == 1)
        }
        await #expect(throws: PanError.self) {
            try await Provider.index(source: source, tracks: [guide], confirmed: false)
        }
        for bundle in [graph, GBZAnnotationBundle(url: graph.url, digest: graph.digest)] {
            await #expect(throws: PanError.self) {
                try await Provider.sources(project: project, bundle: bundle, reference: "Build.2")
            }
        }
    }

    @Test func sealedCatalogRequiresCompleteTrackBindingsAndNoSQLSidecars() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = try fixture(root)
        let graph = GBZAnnotationBundle(url: project.appendingPathComponent("Imports/Bindings.lungfishpan"),
                                        digest: String(repeating: "7", count: 64))
        let embedded = try embed(in: project, bundle: graph)
        let database = embedded.appendingPathComponent("genes.db")
        let digest = SHA256.hash(data: try Data(contentsOf: database)).map { String(format: "%02x", $0) }.joined()
        let valid = ["id": "genes", "path": "genes.db", "sha256": digest]
        let malformed: [[[String: String]]?] = [
            nil, [], [valid, valid], [["id": "genes", "path": "genes.db"]],
            [["id": "other", "path": "genes.db", "sha256": digest]],
            [["id": "genes", "path": "other.db", "sha256": digest]]
        ]
        for entries in malformed {
            try seal(graph, tracks: entries)
            await #expect(throws: PanError.self) {
                try await Provider.sources(project: project, bundle: graph, reference: "Build.2")
            }
        }
        try seal(graph, tracks: [valid])
        let sealed = try await Provider.sources(project: project, bundle: graph, reference: "Build.2")
        let containsEmbedded = sealed.contains(where: \.isEmbedded)
        #expect(containsEmbedded)
        try Data().write(to: embedded.appendingPathComponent("genes.db-wal"))
        await #expect(throws: PanError.self) {
            try await Provider.sources(project: project, bundle: graph, reference: "Build.2")
        }
    }
}
