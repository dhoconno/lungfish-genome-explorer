// SPDX-License-Identifier: MIT
import LungfishIO
@testable import LungfishPangenomeUI
import Testing

struct PanPileupLayoutTests {
    private typealias Read = PanPileupIndex.Read
    private func read(_ copies: [Int]?, quality: Int = 60) -> Read {
        Read(name: "mate", mapq: quality, reverse: false, length: 5, nodes: [], compatible: copies, cs: nil)
    }

    @Test func depthAndHaplotypeEvidenceUseDifferentDenominators() async throws {
        let index = PanPileupIndex(copies: [.init(sample: "Test", phase: 0), .init(sample: "Test", phase: 1),
                                            .init(sample: "Zero", phase: Int(UInt32.max))],
                                    reads: [read([0,1]), read([0]), read([1])])
        let guide = PanPileupWindow(range: 50...55, sequence: nil, rows: [
            .init(id: 0, segments: [.init(bases: 50...51, reverse: false), .init(bases: 53...54, reverse: false)],
                  edits: [], ambiguous: false),
            .init(id: 1, segments: [.init(bases: 51...53, reverse: true)], edits: [], ambiguous: false),
            .init(id: 2, segments: [.init(bases: 52...55, reverse: true)], edits: [], ambiguous: true)
        ])
        let all = try await PanPileupLayout.make(guide, index: index, filter: .init())
        #expect(all.depth == [1,2,1,2,1,0])
        #expect(all.shared == 1 && all.ambiguous == 1)
        #expect(all.byCopy == [[0,1],[0],[]])
        #expect(all.bands[0].map(\.bases) == [50...50, 51...51, 52...52, 53...53, 54...54])
        #expect(all.bands[0].map(\.layers) == [1, 2, 1, 2, 1])
        #expect(all.bands[1].map(\.bases) == [50...51, 53...54])
        #expect(all.bands[2].isEmpty)
        #expect(all.lanes.count == 3)
        #expect(index.copies.map(\.displayName) == ["Test · copy 0", "Test · copy 1", "Zero · copy not numbered"])
        let selected = try await PanPileupLayout.make(guide, index: index, filter: .init(copy: 1))
        #expect(selected.rows.map(\.id) == [0,2])
        #expect(selected.depth == [1,1,0,1,1,0])
    }

    @Test func filtersSeparateUnknownFromNoFullMatchAndUnknownMappingQuality() {
        #expect(!PanPileupFilter(minimum: 1).accepts(read([0], quality: 255)))
        #expect(PanPileupFilter().accepts(read([0], quality: 255)))
        #expect(PanPileupFilter(minimum: 30).accepts(read([0,1], quality: 30)))
        #expect(PanPileupFilter(match: .unknown).accepts(read(nil)))
        #expect(!PanPileupFilter(match: .unknown).accepts(read([])))
        #expect(!PanPileupFilter(match: .other).accepts(read(nil)))
        #expect(PanPileupFilter(match: .other).accepts(read([])))
        #expect(PanPileupFilter(match: .single).accepts(read([1])))
        #expect(!PanPileupFilter(match: .single).accepts(read([1,2])))
    }
}
