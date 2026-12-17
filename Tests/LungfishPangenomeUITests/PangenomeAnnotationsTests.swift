// SPDX-License-Identifier: MIT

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

    private func fixture(_ root: URL, assembly: String = "Build.2", accession: String? = "ACC.2") throws -> URL {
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
        try (records + "\n").write(to: bed, atomically: true, encoding: .utf8)
        let database = bundle.appendingPathComponent("genes.db")
        let count = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)
        let chromosomes = ["chrA", "chrB"].map { name in
            ChromosomeInfo(name: name, length: 100, offset: 0, lineBases: 100, lineWidth: 101,
                           aliases: [String(name.suffix(1)), "duplicate"])
        }
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "Test genome", identifier: "org.lungfish.example",
            source: SourceInfo(organism: "Test", assembly: assembly, assemblyAccession: accession),
            genome: GenomeInfo(path: "seq.fa", indexPath: "seq.fa.fai", totalLength: 200, chromosomes: chromosomes),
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
}
