import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Resolves only the six direct owners of a run. Never follows links in
/// returned text or constructs a request from a provider-supplied URL.
package actor SRAArchiveLoader {
    fileprivate typealias Kind = SRAArchive.Kind
    fileprivate typealias Status = SRAArchive.Status
    private let client: any HTTPClient
    private let interval: Duration
    private let ncbi: URL
    private let ena: URL?
    private let portal: URL?
    @TaskLocal package static var current: SRAArchiveLoader?
    private var summaries: [String: [SRAArchive.Provider: Answer]] = [:]

    /// Only the bundle download binds this task-local observer. The original
    /// request URL can contain credentials, so only response bytes cross here.
    package func observe(_ data: Data, run: String, provider: SRAArchive.Provider) {
        summaries[run, default: [:]][provider] = data.isEmpty ? Answer(status: .empty) : Answer(status: .present, data: data)
    }

    private struct Pending {
        let id: UUID
        let request: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Answer, any Error>]
    }

    private var active: [URL: Pending] = [:]
    var waiterCount: Int { active.values.reduce(0) { $0 + $1.waiters.count } }
    private var nextStart = ContinuousClock.now

    package init(client: any HTTPClient, interval: Duration = .milliseconds(360),
                 environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.client = client
        self.interval = interval
        let n = NCBIServiceEndpoints(environment: environment)
        let e = ENAServiceEndpoints(environment: environment)
        // A replay with only one stand-in must never reach the other live service.
        ncbi = e.isStandIn && !n.isStandIn ? e.browserBase : n.eutilsBase
        ena = n.isStandIn && !e.isStandIn ? nil : e.browserBase
        portal = n.isStandIn && !e.isStandIn ? nil : e.portalBase
    }

    fileprivate struct Answer: Sendable {
        let status: Status
        var data: Data? = nil
        let date = Date()
    }

    private func fetch(_ url: URL) async throws -> Answer {
        for attempt in 0...1 {
            while active[url] == nil && (active.count >= 2 || ContinuousClock.now < nextStart) {
                try await Task.sleep(for: .milliseconds(40))
            }
            try Task.checkCancellation()
            let token = UUID()
            let answer: Answer = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    if active[url] != nil {
                        active[url]?.waiters[token] = continuation
                        return
                    }
                    nextStart = ContinuousClock.now.advanced(by: interval)
                    let id = UUID()
                    let request = Task {
                        let result = await Self.read(url, client: client)
                        // A cancelled request may finish after a new one for the same URL.
                        guard active[url]?.id == id, let pending = active.removeValue(forKey: url) else { return }
                        for waiter in pending.waiters.values { waiter.resume(returning: result) }
                    }
                    active[url] = Pending(id: id, request: request, waiters: [token: continuation])
                }
            } onCancel: {
                Task { await self.cancel(url: url, token: token) }
            }
            try Task.checkCancellation()
            if answer.status != .failed || attempt == 1 { return answer }
            try await Task.sleep(for: .seconds(1))
        }
        return Answer(status: .failed)
    }

    private func cancel(url: URL, token: UUID) {
        guard let waiter = active[url]?.waiters.removeValue(forKey: token) else { return }
        if active[url]?.waiters.isEmpty == true { active.removeValue(forKey: url)?.request.cancel() }
        waiter.resume(throwing: CancellationError())
    }

    private static func read(_ url: URL, client: any HTTPClient) async -> Answer {
        do {
            let (data, response) = try await client.data(for: URLRequest(url: url, timeoutInterval: 12))
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: return data.isEmpty ? Answer(status: .empty) : Answer(status: .present, data: data)
            case 401, 403: return Answer(status: .restricted)
            case 404, 410: return Answer(status: .absent)
            case 400: return Answer(status: .unavailable)
            default: return Answer(status: .failed)
            }
        } catch {
            return Answer(status: .failed)
        }
    }

    private func efetch(_ db: String, _ id: String) -> URL {
        ncbi.appendingPathComponent("efetch.fcgi").appending(queryItems: [
            URLQueryItem(name: "db", value: db), URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "retmode", value: "xml")
        ])
    }

    package func capture(run: String, summary: SRARunInfo? = nil,
                         enaRecord: ENAReadRecord? = nil) async throws -> SRAArchiveCapture {
        try Task.checkCancellation()
        var builder = Builder()
        builder.ids[.run] = run
        guard builder.validID(.run) != nil else {
            // A provider may already have supplied reads for a legacy alias.
            // Keep them without using arbitrary input to construct requests.
            for kind in Kind.allCases {
                builder.missing(.ncbi, kind)
                builder.missing(.ena, kind)
            }
            return SRAArchiveCapture(
                manifest: SRAArchive(version: 1, id: UUID(), run: run, retrieved: Date(), records: builder.records),
                payloads: [:]
            )
        }
        if summary?.accession == run {
            builder.ids[.experiment] = summary?.experiment
            builder.ids[.sample] = summary?.sample
            builder.ids[.study] = summary?.study
            builder.ids[.bioProject] = summary?.bioproject
            builder.ids[.bioSample] = summary?.biosample
        }
        if enaRecord?.runAccession == run {
            builder.suggest(.experiment, enaRecord?.experimentAccession)
            builder.suggest(.sample, enaRecord?.sampleAccession)
            builder.suggest(.study, enaRecord?.studyAccession)
        }

        let observed = summaries.removeValue(forKey: run) ?? [:]
        let csv = ncbi.appendingPathComponent("efetch.fcgi").appending(queryItems: [
            .init(name: "db", value: "sra"), .init(name: "id", value: run),
            .init(name: "rettype", value: "runinfo"), .init(name: "retmode", value: "csv")
        ])
        let report = portal?.appendingPathComponent("filereport").appending(queryItems: [
            .init(name: "accession", value: run), .init(name: "result", value: "read_run"),
            .init(name: "fields", value: ENAService.readRunFields), .init(name: "format", value: "json"),
            .init(name: "limit", value: "1"), .init(name: "offset", value: "0")
        ])
        let url = efetch("sra", run)
        let combined = try await fetch(url)
        builder.addPackage(combined, url: url, run: run)
        let csvAnswer: Answer
        if let cached = observed[.ncbi] { csvAnswer = cached } else { csvAnswer = try await fetch(csv) }
        builder.addSummary(csvAnswer, url: csv, provider: .ncbi, run: run)
        let jsonAnswer: Answer
        if let cached = observed[.ena] { jsonAnswer = cached }
        else if let report { jsonAnswer = try await fetch(report) }
        else { jsonAnswer = Answer(status: .unavailable) }
        builder.addSummary(jsonAnswer, url: report, provider: .ena, run: run)
        for kind in Kind.allCases {
            guard let id = builder.validID(kind), let ena else {
                builder.missing(.ena, kind)
                continue
            }
            let source = ena.appendingPathComponent("xml").appendingPathComponent(id)
            let response = try await fetch(source)
            builder.addSingle(response, url: source, provider: .ena, kind: kind, id: id)
        }
        for kind in [Kind.bioProject, .bioSample] {
            guard let id = builder.validID(kind) else {
                builder.missing(.ncbi, kind)
                continue
            }
            let source = efetch(kind.rawValue.lowercased(), id)
            let response = try await fetch(source)
            builder.addSingle(response, url: source, provider: .ncbi, kind: kind, id: id)
        }
        try Task.checkCancellation()
        return SRAArchiveCapture(
            manifest: SRAArchive(version: 1, id: UUID(), run: run, retrieved: Date(), records: builder.records),
            payloads: builder.payloads
        )
    }
}

private extension SRAArchiveLoader {
    struct Builder {
        var ids = [Kind: String]()
        var records = [SRAArchive.Record]()
        var payloads = [String: Data]()

        mutating func suggest(_ kind: Kind, _ id: String?) {
            if validID(kind) == nil { ids[kind] = id }
        }

        func validID(_ kind: Kind) -> String? {
            guard let id = ids[kind], id.count <= 48 else { return nil }
            switch kind {
            case .run: return id.wholeMatch(of: /[SED]RR[0-9]+/) == nil ? nil : id
            case .experiment: return id.wholeMatch(of: /[SED]RX[0-9]+/) == nil ? nil : id
            case .study: return id.wholeMatch(of: /[SED]RP[0-9]+/) == nil ? nil : id
            case .sample: return id.wholeMatch(of: /[SED]RS[0-9]+/) == nil ? nil : id
            case .bioProject: return id.wholeMatch(of: /PRJ[A-Z]{2}[0-9]+/) == nil ? nil : id
            case .bioSample: return id.wholeMatch(of: /SAM[NED][A-Z]?[0-9]+/) == nil ? nil : id
            }
        }

        mutating func missing(_ provider: SRAArchive.Provider, _ kind: Kind) {
            append(Answer(status: .unavailable), source: nil, provider: provider, kind: kind, node: nil)
        }

        mutating func append(_ response: Answer, source: URL?, provider: SRAArchive.Provider,
                             kind: Kind, node: XMLNode?) {
            let digest = node == nil ? nil : response.data.map(SRAArchive.sha256)
            if let digest { payloads[digest] = response.data }
            records.append(.init(
                provider: provider, kind: kind, accession: validID(kind), source: source,
                retrieved: response.date, status: node == nil && response.status == .present ? .failed : response.status,
                locator: node?.xPath, digest: digest, size: digest == nil ? nil : response.data?.count
            ))
        }

        mutating func addSummary(_ answer: Answer, url: URL?, provider: SRAArchive.Provider, run: String) {
            var locator: String?
            var status = answer.status
            if let data = answer.data, let text = String(data: data, encoding: .utf8) {
                if provider == .ncbi, text.hasPrefix("Run,") {
                    let rows = SRARunInfoCSVParser.parseRows(text)
                    if let i = rows.firstIndex(where: { $0.accession == run }) {
                        locator = "row=\(i + 2)"
                        let row = rows[i]
                        suggest(.experiment, row.experiment)
                        suggest(.study, row.study)
                        suggest(.sample, row.sample)
                        suggest(.bioProject, row.bioproject)
                        suggest(.bioSample, row.biosample)
                    } else if rows.isEmpty { status = .absent }
                } else if provider == .ena, let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                    if let i = rows.firstIndex(where: { $0["run_accession"] as? String == run }) {
                        locator = "/\(i)"
                        suggest(.experiment, rows[i]["experiment_accession"] as? String)
                        suggest(.sample, rows[i]["sample_accession"] as? String)
                        suggest(.study, rows[i]["study_accession"] as? String)
                    } else if rows.isEmpty { status = .absent }
                }
            }
            if locator == nil && status == .present { status = .failed }
            let digest = locator == nil ? nil : answer.data.map(SRAArchive.sha256)
            if let digest { payloads[digest] = answer.data }
            records.append(.init(
                provider: provider, kind: .run, accession: run, source: url, retrieved: answer.date,
                status: status, locator: locator, digest: digest, size: digest == nil ? nil : answer.data?.count,
                representation: provider == .ncbi ? .csv : .json
            ))
        }

        mutating func addPackage(_ response: Answer, url: URL, run: String) {
            let doc = response.data.flatMap { try? SRAArchive.document($0) }
            let owner = try? doc?.nodes(forXPath: "//EXPERIMENT_PACKAGE[RUN_SET/RUN[@accession='\(run)']]").first
            let paths: [(Kind, String)] = [
                (.run, "RUN_SET/RUN[@accession='\(run)']"), (.experiment, "EXPERIMENT"),
                (.sample, "SAMPLE"), (.study, "STUDY")
            ]
            for (kind, path) in paths {
                let node = (try? owner?.nodes(forXPath: path).first) as? XMLElement
                if let id = node?.attribute(forName: "accession")?.stringValue { ids[kind] = id }
                append(response, source: url, provider: .ncbi, kind: kind, node: node)
            }
            suggest(.bioProject, try? owner?.nodes(forXPath: "STUDY/IDENTIFIERS/EXTERNAL_ID[@namespace='BioProject']").first?.stringValue)
            suggest(.bioSample, try? owner?.nodes(forXPath: "SAMPLE/IDENTIFIERS/EXTERNAL_ID[@namespace='BioSample']").first?.stringValue)
        }

        mutating func addSingle(_ response: Answer, url: URL, provider: SRAArchive.Provider, kind: Kind, id: String) {
            let doc = response.data.flatMap { try? SRAArchive.document($0) }
            let path: String
            switch (provider, kind) {
            case (.ncbi, .bioProject): path = "//DocumentSummary[Project/ProjectID/ArchiveID[@accession='\(id)']]"
            case (.ncbi, .bioSample): path = "//BioSample[@accession='\(id)']"
            default:
                let tag: String
                switch kind {
                case .bioProject: tag = "PROJECT"
                case .bioSample: tag = "SAMPLE"
                default: tag = kind.rawValue.uppercased()
                }
                path = "//\(tag)[@accession='\(id)' or IDENTIFIERS/SECONDARY_ID='\(id)' or IDENTIFIERS/EXTERNAL_ID='\(id)']"
            }
            let node = try? doc?.nodes(forXPath: path).first
            append(response, source: url, provider: provider, kind: kind, node: node)
            if kind == .run {
                suggest(.experiment, try? node?.nodes(forXPath: "EXPERIMENT_REF/@accession").first?.stringValue)
            } else if kind == .experiment {
                suggest(.sample, try? node?.nodes(forXPath: "DESIGN/SAMPLE_DESCRIPTOR/@accession").first?.stringValue)
                suggest(.study, try? node?.nodes(forXPath: "STUDY_REF/@accession").first?.stringValue)
                suggest(.bioProject, try? node?.nodes(forXPath: "STUDY_REF/IDENTIFIERS/EXTERNAL_ID[@namespace='BioProject']").first?.stringValue)
                suggest(.bioSample, try? node?.nodes(forXPath: "DESIGN/SAMPLE_DESCRIPTOR/IDENTIFIERS/EXTERNAL_ID[@namespace='BioSample']").first?.stringValue)
            }
        }
    }
}
