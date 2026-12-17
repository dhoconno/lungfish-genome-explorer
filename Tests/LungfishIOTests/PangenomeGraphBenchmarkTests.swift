// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest

final class PangenomeGraphBenchmarkTests: XCTestCase {
    /// Opt in with a directory containing chain.gfa and sparse.Rtab.
    /// Use the same code path as the app, including source checksums and session recovery.
    func testLargeSyntheticGraphAndMatrix() throws {
        let temporary = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(temporary) }
        let project = temporary.appendingPathComponent("Δ saved.lungfishpan")
        if let folder = ProcessInfo.processInfo.environment["LUNGFISH_PANGENOME_BENCHMARK"] {
            try Self.run(base: URL(fileURLWithPath: folder), project: project)
        } else {
            // Exercise the benchmark assertions at a small size on every build.
            let input = temporary.appendingPathComponent("chain.gfa")
            let chain = """
            H\tVN:Z:1.1
            S\t0\tAC
            S\t1\tAC
            L\t0\t+\t1\t+\t0M
            W\tassembly\t1\tcontig\t0\t4\t>0>1
            W\tassembly\t2\tcontig\t0\t4\t<1<0
            """
            try Data(chain.utf8).write(to: input)
            try Self.measureGraph(input, savingTo: project)
            try FileManager.default.removeItem(at: input)
            try Self.measureGraph(project, savingTo: nil)
        }
    }

    static func run(base: URL, project: URL) throws {
        let graphURL = base.appendingPathComponent("chain.gfa")
        let matrixURL = base.appendingPathComponent("sparse.Rtab")
        try measureGraph(graphURL, savingTo: project)
        try measureGraph(project, savingTo: nil)
        let start = DispatchTime.now().uptimeNanoseconds
        let document = try PanDocument.read(matrixURL)
        guard case .matrix(let matrix) = document.content else { throw PanError("Expected matrix.") }
        print("PAN matrix bytes \(document.source.count) import ms \(elapsed(start))")
        let columns = Array(matrix.samples.indices)
        let summaryStart = DispatchTime.now().uptimeNanoseconds
        let rows = matrix.families.indices.map { matrix.summary(row: $0, columns: columns) }
        print("PAN matrix \(rows.count) x \(columns.count) summary ms \(elapsed(summaryStart))")
        guard columns.count == 4096, rows.count == 1024,
              rows.allSatisfy({ $0.present == 4 && $0.callable == 4095 }) else {
            throw PanError("Unexpected matrix values.")
        }
        var usage = rusage()
        _ = getrusage(RUSAGE_SELF, &usage)
        print("PAN peak RSS bytes \(usage.ru_maxrss)")
    }

    private static func elapsed(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    private static func measureGraph(_ url: URL, savingTo project: URL?) throws {
        let start = DispatchTime.now().uptimeNanoseconds
        let document = try PanDocument.read(url)
        guard case .graph(let graph) = document.content else { throw PanError("Expected graph.") }
        let n = graph.segments.count
        guard n > 1, graph.links.count == n-1, graph.paths.map(\.length) == [Int64(n*2), Int64(n*2)] else {
            throw PanError("Unexpected chain.")
        }
        let initial = graph.support(graph.initialSelection)
        guard initial.count == 1 else { throw PanError("Unexpected support.") }
        print("PAN \(url.pathExtension) nodes \(n) steps \(n*2) input bytes \(document.source.count) first support ms \(elapsed(start))")
        var timings = [Double]()
        for i in 0..<4096 {
            let index = (i * 15485863) % n
            let id = String(index)
            let selection = PanSelection(pathIndex: 0, stepIndex: index, segmentID: id)
            let begin = DispatchTime.now().uptimeNanoseconds
            let matches = graph.support(selection)
            let links = graph.neighbors(of: id, limit: 10)
            timings.append(elapsed(begin))
            guard matches.count == 1, matches.first?.offset == Int64(index*2),
                  links.count == ((index == 0 || index == n-1) ? 1 : 2) else {
                throw PanError("Incorrect indexed result.")
            }
        }
        timings.sort()
        print("PAN 4096 support + neighbors ms p50 \(timings[2047]) p95 \(timings[3891])")
        if let project {
            let save = DispatchTime.now().uptimeNanoseconds
            let data = try document.portable(document.session)
            try document.save(data, to: project)
            print("PAN portable bytes \(data.count) save ms \(elapsed(save))")
        }
    }
}
