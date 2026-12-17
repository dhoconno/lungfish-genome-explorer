// SPDX-License-Identifier: MIT
// Opt-in GBZ benchmark. Only open published bundles inside a project.
import CryptoKit
import Foundation

@main
enum GBZBenchmark {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func clock() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

    static func run() throws {
        guard CommandLine.arguments.count == 3 else { throw PanError("Pass a project and GBZ bundle.") }
        let project = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let bundle = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let t = clock()
        guard PangenomeBundle.contains(bundle, in: project),
              case .gbz(let archive) = try PangenomeBundle.read(bundle).content else {
            throw PanError("Choose a GBZ in a Lungfish project.")
        }
        try measure(archive, opened: clock() - t)
    }

    static func measure(_ archive: PanGBZ, opened: Double) throws {
        print("open_ms", opened, "tracks", archive.tracks.count, "fragments", archive.index.fragments.count)
        if archive.index.digest == "11d6047f79575ffb83757462484bad134ed20928bd2c8171ec52e35a54976e2b" {
            try hprc(archive)
        }
        var timings = [Double](), failures = 0, gaps = 0, reducedCount = 0
        for track in archive.tracks {
            guard let parts = archive.byTrack[track] else { throw PanError("Missing track.") }
            for (i, fragment) in parts.enumerated() {
                let lo = archive.graph.paths[fragment.path].start + 1, hi = fragment.end
                if i > 0 && parts[i - 1].end < lo - 1 {
                    do {
                        _ = try archive.query(track: track, start: lo - 1, end: lo)
                        throw Failure()
                    } catch is PanError { gaps += 1 }
                }
                let base = lo + (hi - lo) / 2
                let start = max(track.first, base - 499), end = min(base + 500, track.last)
                let t = clock()
                do {
                    try autoreleasepool {
                        let (w, reduced) = try archive.adaptiveQuery(track: track, start: start, end: end, focus: base)
                        if reduced { reducedCount += 1 }
                        let p = w.graph.paths[w.pathIndex]
                        guard w.first <= base, let last = p.end, last >= base,
                              p.sample == archive.graph.paths[fragment.path].sample,
                              p.contig == track.contig else { throw Failure() }
                        let elapsed = clock() - t
                        timings.append(elapsed)
                        print(track.reference, track.contig, base, elapsed, w.graph.paths.count, reduced ? "reduced" : "full")
                    }
                } catch {
                    print("FAIL", track.reference, track.contig, base, error)
                    failures += 1
                }
            }
        }
        timings.sort()
        guard let worst = timings.last else { throw Failure() }
        print("windows", timings.count, "failures", failures, "gaps", gaps, "reduced", reducedCount, "p50_ms", timings[timings.count / 2],
              "p95_ms", timings[Int(Double(timings.count - 1) * 0.95)], "max_ms", worst)
        guard failures == 0 else { throw Failure() }
    }

    struct Failure: Error {}

    /// Oriented nodes and 101-base sequence digests independently derived
    /// with vg. Each pair of counts includes repeated visits and references.
    static func hprc(_ archive: PanGBZ) throws {
        let checks: [(String, String, Int, String, String, [String: Int])] = [
            ("GRCh38", "chr1", 1000000, "945900+",
             "ecec043cff3df7796388bbc1f749a29f85e8ec72999158ed9cade9933b80ac96", ["945901+": 455, "945902+": 9]),
            ("GRCh38", "chr6", 29943003, "163152377+",
             "3f7e8798a82a3b1240f3a9dbb199b54c4d0eb19ee89a3c16769f90d5131370c7", ["163152378+": 356, "163152379+": 108]),
            ("GRCh38", "chrM", 8859, "203904461+",
             "bf2a935d5d313327c31060865f38a69b4ce5a2c63fdd787bd1de27e373b36ee2", ["203904462+": 2, "203904463+": 231]),
            ("CHM13", "chr6", 29806930, "163152377+",
             "f9da1bedffbc9d7ba2d2e213d190c4e55c5eab9ea1f7f8627032d5bb23050b39", ["163152378+": 356, "163152379+": 108]),
            ("CHM13", "chr1", 1000000, "1022703+",
             "32c3f93fd15a4bb55d744c4dabf29b799fb3fb51776fa12db925252aa4c2f428", ["1022704+": 462, "1022705+": 2]),
            ("GRCh38", "chr21", 44420000, "118839042+",
             "9e2704bbb4030f675ebf0af70de977a59d3a212e63c877a0404f0c0ec7104be2", ["118839043+": 464, "118839044+": 1]),
            ("GRCh38", "chrX", 71628654, "206936703+",
             "3a067ff3bdf9aeb36262fd372606c8140313768fcadaade18cbd60255aeacd0d", ["206936704+": 347, "206936705+": 1]),
            ("GRCh38", "chrY", 9893358, "210947629+",
             "6d2b5610e6a0e450b372f25f425c4f808d23c57db0c61cc1537853700eb76dbc", ["210947630+": 91, "210947631+": 1]),
        ]
        for (reference, contig, base, node, digest, counts) in checks {
            guard let track = archive.tracks.first(where: { $0.reference == reference && $0.contig == contig }) else {
                throw Failure()
            }
            for span in [1000, 101, 5000] {
                let start = base - (span - 1) / 2
                let t = clock()
                let w = try archive.query(track: track, start: start, end: start + span - 1, focus: base)
                let elapsed = clock() - t
                let graph = w.graph, path = graph.paths[w.pathIndex]
                let local = base - w.first
                guard local >= 50, let index = path.ends.firstIndex(where: { $0 > local }) else { throw Failure() }
                let step = path.steps[index]
                let bytes = try graph.sequence(for: path).utf8.dropFirst(local - 50).prefix(101)
                let hash = SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
                var actual = [String: Int]()
                for visit in graph.occurrences(of: step.id) {
                    let route = graph.paths[visit.pathIndex].steps, i = visit.stepIndex
                    if route[i] == step {
                        if i + 1 < route.count { actual[route[i + 1].label, default: 0] += 1 }
                    } else if i > 0 { actual[route[i - 1].opposite.label, default: 0] += 1 }
                }
                print("oracle", reference, contig, base, span, elapsed, step.label, actual)
                guard step.label == node, digest == hash, actual == counts else { throw Failure() }
            }
        }
    }
}
