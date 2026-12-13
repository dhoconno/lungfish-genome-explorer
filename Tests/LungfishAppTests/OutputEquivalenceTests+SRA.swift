// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest

extension OutputEquivalence.MaskPolicy {
    /// Initial imports name their manifest with the snapshot UUID. Apply the
    /// contract's run ID and wall clock rules to this one record shape only.
    static var sraRow: Self {
        var policy = Self.standard
        policy.payloads.append(.init(name: "sraSnapshotIdentity") { text, context in
            guard context.recordFolder.hasSuffix(".lungfishfastq/Archive/snapshots"),
                  context.recordName.hasSuffix(".json") else { return text }
            let data = Data(text.utf8)
            guard let snapshot = try? JSONDecoder().decode(SRAArchive.self, from: data),
                  snapshot.version == 1, context.recordName == snapshot.id.uuidString + ".json",
                  let number = context.uuidNumbers[snapshot.id.uuidString.lowercased()],
                  snapshot.records.allSatisfy({ $0.retrieved <= snapshot.retrieved }),
                  var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  var records = object["records"] as? [[String: Any]] else { return text }
            // Preserve unknown fields. The row test separately checks the real
            // timestamps, shared file references and hashes on each route.
            object["id"] = "<UUID-\(number)>"
            object["retrieved"] = "<EPOCH>"
            for i in records.indices { records[i]["retrieved"] = "<EPOCH>" }
            object["records"] = records
            guard let result = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return text }
            return String(decoding: result, as: UTF8.self)
        })
        return policy
    }
}

extension OutputEquivalenceTests {
    func testSRARowComparesEverythingExceptTheLinkedSnapshotIDAndRetrievalClocks() throws {
        let top = try TestTempDirectory.make(prefix: "snapshot-identity")
        addTeardownBlock { TestTempDirectory.cleanup(top) }
        let a = top.appendingPathComponent("a")
        let b = top.appendingPathComponent("b")
        let first = UUID(), second = UUID()
        func write(_ root: URL, _ id: UUID, _ time: Double, edit: (inout [String: Any]) -> Void = { _ in }) throws {
            let folder = root.appendingPathComponent("example.lungfishfastq/Archive/snapshots")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var record: [String: Any] = [
                "retrieved": time, "provider": "ena", "kind": "run", "status": "present",
                "locator": "/0", "digest": String(repeating: "a", count: 64), "size": 12,
                "source": "https://example.invalid/report", "nested": ["retrieved": 1]
            ]
            edit(&record)
            let data = try JSONSerialization.data(withJSONObject: [
                "version": 1, "id": id.uuidString, "run": "ERR1", "retrieved": time + 1, "records": [record]
            ] as [String: Any])
            try data.write(to: folder.appendingPathComponent(id.uuidString + ".json"))
        }
        func differences() throws -> [String] {
            try OutputEquivalence.differences(a, b, kind: .bundle, masks: .sraRow)
        }
        try write(a, first, 100)
        try write(b, second, 200)
        XCTAssertEqual(try differences(), [])
        XCTAssertFalse(try OutputEquivalence.differences(a, b, kind: .bundle).isEmpty)
        let changed: [String: Any] = [
            "digest": String(repeating: "b", count: 64), "size": 13, "status": "absent",
            "locator": "/1", "provider": "ncbi", "source": "https://example.invalid/other",
            "nested": ["retrieved": 2], "retrieved": 202
        ]
        for (key, value) in changed {
            try write(b, second, 200) { $0[key] = value }
            XCTAssertFalse(try differences().isEmpty, key)
        }
        try write(b, second, 200) { $0.removeValue(forKey: "retrieved") }
        XCTAssertFalse(try differences().isEmpty)
        try write(b, second, 200)
        let folder = b.appendingPathComponent("example.lungfishfastq/Archive/snapshots")
        try FileManager.default.moveItem(at: folder.appendingPathComponent(second.uuidString + ".json"),
                                         to: folder.appendingPathComponent(UUID().uuidString + ".json"))
        XCTAssertFalse(try differences().isEmpty)
    }
}
