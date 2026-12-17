// SPDX-License-Identifier: MIT
// Built by check-cohort.py with the optimized production storage and reader sources.
import CryptoKit
import Foundation

@main
enum CohortBenchmark {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        guard CommandLine.arguments.count == 3 else { throw PanError("Pass a project and a cohort bundle.") }
        let project = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let bundle = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        guard PangenomeBundle.contains(bundle, in: project) else { throw PanError("Select a project cohort.") }
        func clock() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }
        let start = clock()
        guard case .cohort(let cohort) = try PangenomeBundle.read(bundle).content else {
            throw PanError("The bundle must contain a VCF.")
        }
        let loaded = clock() - start
        var measurements = [Double]()
        struct Trial: Encodable {
            let interval: String
            let count: Int
            let digest: String
        }
        var trials = [Trial]()
        for i in 0..<100 {
            let c = cohort.contigs[i % cohort.contigs.count]
            let pos = i == 0 ? c.first : c.first + (i * 15_485_863) % (c.last - c.first + 1)
            let t = clock()
            let rows = try cohort.query(contig: c.name, start: pos, end: pos + 999, limit: 501)
            measurements.append(clock() - t)
            guard rows.count < 501 else { throw PanError("Too many results for this 1 kb trial.") }
            var hash = SHA256()
            for site in rows {
                let fields = [c.name, String(site.pos), site.name, site.ref, site.alt, site.filter, site.info]
                let calls = site.calls.map { $0.gt + ":" + ($0.phaseSet ?? ".") }
                hash.update(data: Data(((fields + calls).joined(separator: "\t") + "\n").utf8))
            }
            let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
            trials.append(Trial(interval: "\(c.name):\(pos)-\(pos + 999)", count: rows.count, digest: digest))
        }
        measurements.sort()
        struct Results: Encodable {
            let rows: Int
            let samples: Int
            let contigs: Int
            let openMS: Double
            let medianMS: Double
            let p95MS: Double
            let maxMS: Double
            let trials: [Trial]
        }
        let result = Results(rows: cohort.count, samples: cohort.samples.count, contigs: cohort.contigs.count,
                             openMS: loaded, medianMS: measurements[49], p95MS: measurements[94],
                             maxMS: measurements[99], trials: trials)
        FileHandle.standardOutput.write(try JSONEncoder().encode(result))
    }
}
