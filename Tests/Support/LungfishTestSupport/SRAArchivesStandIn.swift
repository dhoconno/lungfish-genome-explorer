// SRAArchivesStandIn.swift - A loopback server that answers as SRAScriptedArchives scripts ENA and NCBI
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import os

/// One loopback server for the archives an SRA run download asks (Phase 2.10 lane A45 M3c, decisions
/// G1 and G5). The window's task runs in the test process and `lungfish-cli fetch sra download` runs in a
/// child, and both reach this server through the stand-in origin variables of `ENAServiceEndpoints` and
/// `NCBIServiceEndpoints`, so the two sides of a parity case get the very same answers.
///
/// It answers what an ``SRAScriptedArchives`` is scripted to answer, so a test scripts ENA's portal and
/// mirror and NCBI's run info once, as the unit tests of the download do. ENA's portal is
/// `/ena/portal/api/filereport`, its mirror is `/vol1/...` and NCBI's run info is `/entrez/eutils/efetch.fcgi`.
/// The scripted archives keep every request they answered, in their `requestLog`.
public enum SRAArchivesStandIn {
    /// Starts the server. The caller stops it.
    public static func start(
        serving archives: SRAScriptedArchives, completeMetadataFor run: String? = nil
    ) throws -> LoopbackHTTPStandIn {
        try LoopbackHTTPStandIn.start { request in
            let url = URL(string: "http://127.0.0.1" + request.target) ?? URL(string: "http://127.0.0.1/")!
            if let run, let response = metadata(url, run: run) { return response }
            let answer = OSAllocatedUnfairLock(initialState: LoopbackHTTPResponse.notFound)
            let done = DispatchSemaphore(value: 0)
            // The server's thread waits for the scripted archives, which answer on the concurrency pool.
            Task.detached {
                let response = await Self.answer(archives, path: request.path, url: url)
                answer.withLock { $0 = response }
                done.signal()
            }
            done.wait()
            return answer.withLock { $0 }
        }
    }

    /// A complete, linked set for the mirror success case. Unknown IDs and
    /// endpoints deliberately get no data, so a broken link fails the replay.
    private static func metadata(_ url: URL, run: String) -> LoopbackHTTPResponse? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        func query(_ name: String) -> String? { items?.first { $0.name == name }?.value }
        let xml: String
        if url.path.hasSuffix("/efetch.fcgi"), query("retmode") == "xml" {
            switch (query("db"), query("id")) {
            case ("sra", run):
                xml = """
                <EXPERIMENT_PACKAGE_SET><EXPERIMENT_PACKAGE>
                  <RUN_SET><RUN accession="\(run)"/></RUN_SET><EXPERIMENT accession="ERX1"/>
                  <SAMPLE accession="ERS1"><IDENTIFIERS>
                    <EXTERNAL_ID namespace="BioSample">SAMEA1</EXTERNAL_ID>
                  </IDENTIFIERS></SAMPLE>
                  <STUDY accession="ERP1"><IDENTIFIERS>
                    <EXTERNAL_ID namespace="BioProject">PRJEB1</EXTERNAL_ID>
                  </IDENTIFIERS></STUDY>
                </EXPERIMENT_PACKAGE></EXPERIMENT_PACKAGE_SET>
                """
            case ("bioproject", "PRJEB1"):
                xml = """
                <DocumentSummary><Project><ProjectID><ArchiveID accession="PRJEB1"/></ProjectID></Project></DocumentSummary>
                """
            case ("biosample", "SAMEA1"):
                xml = #"<BioSample accession="SAMEA1"/>"#
            default: return .notFound
            }
        } else if url.path.hasPrefix("/ena/browser/api/xml/") {
            let tags = [run: "RUN", "ERX1": "EXPERIMENT", "ERS1": "SAMPLE",
                        "ERP1": "STUDY", "PRJEB1": "PROJECT", "SAMEA1": "SAMPLE"]
            let id = url.lastPathComponent
            guard let tag = tags[id] else { return .notFound }
            xml = "<\(tag) accession=\"\(id)\"/>"
        } else {
            return nil
        }
        return LoopbackHTTPResponse(status: 200, contentType: "application/xml", body: Data(xml.utf8))
    }

    private static func answer(_ archives: SRAScriptedArchives, path: String, url: URL) async -> LoopbackHTTPResponse {
        if path.hasPrefix("/vol1/") {
            guard let data = try? await archives.mirrorFile(url) else { return .notFound }
            return LoopbackHTTPResponse(status: 200, contentType: "application/gzip", body: data)
        }
        do {
            let (data, response) = try await archives.data(for: URLRequest(url: url))
            let contentType = path.contains("efetch") ? "text/csv" : "application/json"
            return LoopbackHTTPResponse(
                status: (response as? HTTPURLResponse)?.statusCode ?? 200, contentType: contentType, body: data)
        } catch {
            return LoopbackHTTPResponse(status: 500, contentType: "text/plain", body: Data("scripted failure".utf8))
        }
    }
}
