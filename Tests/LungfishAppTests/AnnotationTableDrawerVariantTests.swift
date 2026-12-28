// AnnotationTableDrawerVariantTests.swift - Tests for variant tab in annotation drawer
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp
@testable import LungfishOperations

@MainActor
final class AnnotationTableDrawerVariantTests: XCTestCase {

    private nonisolated(unsafe) var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("drawer_variant_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        super.tearDown()
    }

    func testAnnotationDatabaseFilteringRunsOffMainWithGenerationGuard() throws {
        let root = repositoryRoot()
        let filteringSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/LungfishApp/Views/Viewer/AnnotationTableDrawerView+Filtering.swift"
            ),
            encoding: .utf8
        )

        XCTAssertTrue(filteringSource.contains("DispatchQueue.global(qos: .userInitiated).async"))
        XCTAssertTrue(filteringSource.contains("fetchAnnotationRowsForDisplayOffMain"))
        XCTAssertTrue(filteringSource.contains("self.annotationQueryGeneration == generation"))
        XCTAssertTrue(filteringSource.contains("activeAnnotationQueryCancelToken"))
        XCTAssertTrue(filteringSource.contains("shouldCancel: { cancelToken.isCancelled }"))
    }

    func testAnnotationQueryContextScopesRowsCountsAndTypesByAllowedChromosomes() throws {
        let bedURL = tempDir.appendingPathComponent("scope.bed")
        try """
        record-a\t0\t10\tgene-a\t0\t+\t0\t10\t0,0,0\t1\t10\t0\tgene\tgene=gene-a
        record-b\t10\t20\texon-b\t0\t+\t10\t20\t0,0,0\t1\t10\t0\texon\tgene=gene-b
        record-c\t20\t30\tcds-c\t0\t+\t20\t30\t0,0,0\t1\t10\t0\tCDS\tgene=gene-c
        """.write(to: bedURL, atomically: true, encoding: .utf8)
        let databaseURL = tempDir.appendingPathComponent("scope.sqlite")
        try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: databaseURL)

        func context(_ scope: Set<String>?) -> AnnotationQueryContext {
            AnnotationQueryContext(
                databases: [(trackId: "annotations", databaseURL: databaseURL)],
                trackNames: ["annotations": "Annotations"],
                allowedChromosomes: scope
            )
        }

        let all = context(nil)
        XCTAssertEqual(all.totalCount(), 3)
        XCTAssertEqual(Set(all.allTypes()), ["CDS", "exon", "gene"])
        XCTAssertEqual(Set(all.queryAnnotationsOnly().map(\.chromosome)), ["record-a", "record-b", "record-c"])

        let none = context([])
        XCTAssertEqual(none.totalCount(), 0)
        XCTAssertEqual(none.allTypes(), [])
        XCTAssertTrue(none.queryAnnotationsOnly().isEmpty)

        let two = context(["record-a", "record-c"])
        XCTAssertEqual(two.totalCount(), 2)
        XCTAssertEqual(Set(two.allTypes()), ["CDS", "gene"])
        XCTAssertEqual(Set(two.queryAnnotationsOnly().map(\.chromosome)), ["record-a", "record-c"])
    }

    func testDrawerRecordScopeCancelsStaleRefreshAndDisplaysLatestScope() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants(bedLines: [
            "record-a\t0\t10\tgene-a\t0\t+\t0\t10\t0,0,0\t1\t10\t0\tgene\tgene=gene-a",
            "record-b\t10\t20\texon-b\t0\t+\t10\t20\t0,0,0\t1\t10\t0\texon\tgene=gene-b",
            "record-c\t20\t30\tcds-c\t0\t+\t20\t30\t0,0,0\t1\t10\t0\tCDS\tgene=gene-c",
        ])

        drawer.setAllowedChromosomes(["record-b"])
        drawer.setAllowedChromosomes(["record-a", "record-c"])
        waitForDisplayedAnnotations(drawer) {
            drawer.totalAnnotationCount == 2
                && Set(drawer.displayedAnnotations.map(\.chromosome)) == ["record-a", "record-c"]
        }

        XCTAssertEqual(drawer.allowedAnnotationChromosomes, ["record-a", "record-c"])
        XCTAssertEqual(drawer.totalAnnotationCount, 2)
        XCTAssertEqual(Set(drawer.availableAnnotationTypes), ["CDS", "gene"])
        XCTAssertEqual(Set(drawer.displayedAnnotations.map(\.chromosome)), ["record-a", "record-c"])
    }

    func testDisjointTypeRuleStaysEmptyAfterScopeMetadataArrives() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants(bedLines: [
            "a\t0\t10\tTurn-g\t0\t+\t0\t10\t0,0,0\t1\t10\t0\tgene\tID=g",
            "a\t1\t6\tTurn-e\t0\t+\t1\t6\t0,0,0\t1\t5\t0\texon\tID=e",
            "b\t0\t10\tTurn-other\t0\t+\t0\t10\t0,0,0\t1\t10\t0\texon\tID=other",
        ])
        drawer.visibleAnnotationTypes = ["gene"]
        let gate = AnnotationScopeMetadataQueryGate()
        drawer.debugAnnotationScopeMetadataQueryGate = gate
        drawer.setAllowedChromosomes(["a"])
        XCTAssertTrue(gate.waitUntilPaused())
        drawer.debugSetAnnotationFilterText("Turn type=exon")
        drawer.debugRefreshDisplayedAnnotations()
        gate.resume()

        waitForDisplayedAnnotations(drawer) {
            drawer.activeAnnotationScopeMetadataQueryCancelToken == nil && drawer.activeAnnotationQueryCancelToken == nil
        }
        XCTAssertNil(drawer.activeAnnotationScopeMetadataQueryCancelToken)
        XCTAssertNil(drawer.activeAnnotationQueryCancelToken)
        XCTAssertEqual(drawer.totalAnnotationCount, 2)
        XCTAssertEqual(drawer.visibleAnnotationTypes, ["gene"])
        XCTAssertTrue(drawer.displayedAnnotations.isEmpty)
        XCTAssertNil(drawer.annotationSearchRegion)

        drawer.selectAllTypes(drawer)
        waitForDisplayedAnnotations(drawer) { drawer.activeAnnotationQueryCancelToken == nil }
        XCTAssertEqual(drawer.displayedAnnotations.map(\.name), ["Turn-e"])
    }

    func testAnnotationFilterChangeDoesNotStrandInFlightScopeMetadata() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants(bedLines: [
            "record-a\t0\t10\tgene-a\t0\t+\t0\t10\t0,0,0\t1\t10\t0\tgene\tscope_key=A",
            "record-b\t10\t20\texon-b\t0\t+\t10\t20\t0,0,0\t1\t10\t0\texon\tother_key=B",
            "record-c\t20\t30\tcds-c\t0\t+\t20\t30\t0,0,0\t1\t10\t0\tCDS\tscope_key=C",
        ])
        let gate = AnnotationScopeMetadataQueryGate()
        drawer.debugAnnotationScopeMetadataQueryGate = gate

        drawer.setAllowedChromosomes(["record-a", "record-c"])
        XCTAssertTrue(gate.waitUntilPaused(), "Scope metadata query should enter the deterministic test gate")

        drawer.debugSetAnnotationFilterText("gene-a")
        drawer.debugRefreshDisplayedAnnotations()
        gate.resume()

        waitForDisplayedAnnotations(drawer) {
            drawer.totalAnnotationCount == 2
                && drawer.displayedAnnotations.map(\.name) == ["gene-a"]
                && drawer.annotationAttributeColumnKeys.contains("scope_key")
                && !drawer.annotationAttributeColumnKeys.contains("other_key")
        }

        XCTAssertEqual(drawer.totalAnnotationCount, 2)
        XCTAssertEqual(Set(drawer.availableAnnotationTypes), ["CDS", "gene"])
        XCTAssertEqual(drawer.displayedAnnotations.map(\.name), ["gene-a"])
        XCTAssertTrue(drawer.annotationAttributeColumnKeys.contains("scope_key"))
        XCTAssertFalse(drawer.annotationAttributeColumnKeys.contains("other_key"))
    }

    // MARK: - Helpers

    /// Creates a drawer with both annotation and variant databases.
    private func createDrawerWithAnnotationsAndVariants(
        bedLines: [String] = [
            "chr1\t100\t500\tBRCA1\t0\t+\t100\t500\t0,0,0\t1\t400\t0\tgene\tgene=BRCA1",
            "chr1\t200\t300\tXM_001\t0\t+\t200\t300\t0,0,0\t1\t100\t0\tmRNA\tproduct=test"
        ],
        vcfContent: String = """
        ##fileformat=VCFv4.2
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t150\trs12345\tA\tG\t30.0\tPASS\t.
        chr1\t250\trs67890\tTC\tT\t45.5\tPASS\t.
        chr1\t350\t.\tG\tGAA\t20.0\tLowQual\t.
        """
    ) throws -> AnnotationTableDrawerView {
        // Create annotation database
        let bedContent = bedLines.joined(separator: "\n")
        let bedURL = tempDir.appendingPathComponent("annotations.bed")
        try bedContent.write(to: bedURL, atomically: true, encoding: .utf8)
        let annotDbURL = tempDir.appendingPathComponent("annotations.db")
        try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: annotDbURL)

        // Create variant database
        let vcfURL = tempDir.appendingPathComponent("variants.vcf")
        try vcfContent.write(to: vcfURL, atomically: true, encoding: .utf8)
        let variantDbURL = tempDir.appendingPathComponent("variants.db")
        try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: variantDbURL)

        // Create manifest with both annotation and variant tracks
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Test",
            identifier: "test.bundle",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(
                path: "seq.fa.gz",
                indexPath: "seq.fa.gz.fai",
                totalLength: 1000,
                chromosomes: []
            ),
            annotations: [
                AnnotationTrackInfo(
                    id: "annotations",
                    name: "Annotations",
                    path: "annotations.bb",
                    databasePath: "annotations.db"
                )
            ],
            variants: [
                VariantTrackInfo(
                    id: "variants",
                    name: "Variants",
                    path: "variants.bcf",
                    indexPath: "variants.bcf.csi",
                    databasePath: "variants.db"
                )
            ]
        )

        let bundle = ReferenceBundle(url: tempDir, manifest: manifest)
        let searchIndex = AnnotationSearchIndex()
        let success = searchIndex.buildFromDatabase(bundle: bundle, trackId: "annotations", databasePath: "annotations.db")
        XCTAssertTrue(success, "Annotation database should open successfully")
        XCTAssertTrue(searchIndex.hasVariantDatabase, "Variant database should be available")

        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        drawer.setSearchIndex(searchIndex)
        return drawer
    }

    /// At the narrowest full-density widths the Profiles pop-up used to run
    /// under the "Table Sync: Visible Rows" badge because nothing tied its
    /// trailing edge to the right-hand controls. Bounding it on the right then
    /// made it slide left over the Calls/Genotypes control when the row was
    /// short of room (Preview 2026.9.57). No visible control on the variant
    /// toolbar row may overlap another or leave the row, at any width.
    func testProfilesButtonNeverOverlapsTableSyncBadge() throws {
        // INFO fields make the Presets button appear, as in real call sets.
        let drawer = try createDrawerWithAnnotationsAndVariants(vcfContent: """
        ##fileformat=VCFv4.2
        ##INFO=<ID=DP,Number=1,Type=Integer,Description="Depth">
        ##INFO=<ID=AF,Number=A,Type=Float,Description="Allele frequency">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t150\trs12345\tA\tG\t30.0\tPASS\tDP=20;AF=0.5
        chr1\t250\trs67890\tTC\tT\t45.5\tPASS\tDP=31;AF=1.0
        """)
        switchToVariantsAndWait(drawer)
        XCTAssertFalse(drawer.infoColumnKeys.isEmpty, "precondition: Presets is shown")
        for hasFilter in [false, true] {
            // An active query shows the Clear button.
            drawer.variantFilterText = hasFilter ? "DP > 10" : ""
            for width in stride(from: 480, through: 1100, by: 10) {
                drawer.setFrameSize(NSSize(width: CGFloat(width), height: 200))
                drawer.updateSearchFieldVisibility()
                XCTAssertEqual(drawer.clearFilterButton.isHidden, !hasFilter)
                drawer.layoutSubtreeIfNeeded()
                assertVariantToolbarRowHasNoOverlaps(drawer, width: width)
            }
        }
        // Dragging the split view resizes the drawer without any explicit
        // visibility refresh: layout alone must keep the row consistent.
        drawer.setFrameSize(NSSize(width: 1100, height: 200))
        drawer.updateSearchFieldVisibility()
        drawer.layoutSubtreeIfNeeded()
        for width in stride(from: 1100, through: 480, by: -10) {
            drawer.setFrameSize(NSSize(width: CGFloat(width), height: 200))
            drawer.layoutSubtreeIfNeeded()
            assertVariantToolbarRowHasNoOverlaps(drawer, width: width)
        }
    }

    private func assertVariantToolbarRowHasNoOverlaps(
        _ drawer: AnnotationTableDrawerView,
        width: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let rowControls: [(String, NSView)] = [
            ("Region/Genome", drawer.scopeControl),
            ("Haploid mode", drawer.haploidModeButton),
            ("Calls/Genotypes", drawer.variantSubtabControl),
            ("Profiles", drawer.profileButton),
            ("Clear", drawer.clearFilterButton),
            ("Table Sync badge", drawer.localVariantFilterBadgeLabel),
            ("Query Builder", drawer.searchBuilderButton),
            ("Presets", drawer.presetFiltersToggleButton),
            ("All", drawer.allTypesButton),
            ("None", drawer.noneTypesButton),
        ]
        let visible = rowControls.filter { !$0.1.isHidden && $0.1.frame.width > 0.5 }
        // The drawer's own width: a row that cannot fit pushes the search bar
        // past the drawer's trailing edge, where the controls are clipped.
        let bar = drawer.bounds
        for (name, view) in visible {
            XCTAssertGreaterThanOrEqual(view.frame.minX, bar.minX - 0.5,
                "\(name) leaves the toolbar row at drawer width \(width)", file: file, line: line)
            XCTAssertLessThanOrEqual(view.frame.maxX, bar.maxX + 0.5,
                "\(name) leaves the toolbar row at drawer width \(width)", file: file, line: line)
        }
        for (index, (name, view)) in visible.enumerated() {
            for (otherName, other) in visible[(index + 1)...] {
                let overlap = view.frame.intersection(other.frame)
                XCTAssertTrue(
                    overlap.isNull || overlap.width <= 0.5,
                    "\(name) \(view.frame) overlaps \(otherName) \(other.frame) at drawer width \(width)",
                    file: file, line: line
                )
            }
        }
        if !drawer.profileButton.isHidden {
            XCTAssertGreaterThanOrEqual(
                drawer.profileButton.frame.width, AnnotationTableDrawerView.minimumProfileButtonWidth,
                "Profiles is squeezed below a usable width at drawer width \(width)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(
                drawer.profileButton.frame.minX, drawer.variantSubtabControl.frame.maxX,
                "Profiles overlaps Calls/Genotypes at drawer width \(width)", file: file, line: line)
        }
    }

    /// A plain left click on a Variants header must only sort. The column
    /// menu (Size to Fit / Sort / Filter) belongs to a context click.
    func testHeaderLeftClickOnlySortsAndContextClickOpensColumnMenu() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertFalse(
            drawer.responds(to: NSSelectorFromString("tableView:didClickTableColumn:")),
            "A header left click must not also pop up the column menu")

        let header = try XCTUnwrap(drawer.tableView.headerView)
        var titles: [String] = []
        for column in 0..<drawer.tableView.numberOfColumns {
            let rect = header.headerRect(ofColumn: column)
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: header.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
            let menu = try XCTUnwrap(header.menu(for: event), "No context menu for column \(column)")
            titles += menu.items.map(\.title)
        }
        XCTAssertTrue(titles.contains { $0.hasSuffix("to Fit") }, titles.description)
        XCTAssertTrue(titles.contains { $0.hasPrefix("Sort ") }, titles.description)
        XCTAssertTrue(titles.contains { $0.hasPrefix("Filter ") }, titles.description)
    }

    func testGeneQueriesKeepIndependentRowsFromEachTrack() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        let index = try XCTUnwrap(drawer.searchIndex)
        let original = try XCTUnwrap(index.variantDatabaseHandles.first)
        let copyURL = tempDir.appendingPathComponent("second.db")
        // Import independently: SQLite row IDs restart in each track.
        try VariantDatabase.createFromVCF(vcfURL: tempDir.appendingPathComponent("variants.vcf"), outputURL: copyURL)
        let second = try VariantDatabase(url: copyURL)
        let context = AnnotationVariantQueryContext(
            databases: [(trackId: "first", db: original.db), (trackId: "second", db: second)],
            trackNames: ["first": "Caller A", "second": "Caller B"],
            trackChromosomes: ["first": ["chr1"], "second": ["chr1"]],
            annotationDatabases: index.annotationDatabaseHandles,
            infoKeys: [], variantAliasMap: [:]
        )
        let rows = context.queryVariantsForGenes(["BRCA1", "BRCA1"]).results
        XCTAssertEqual(rows.count, 6)
        XCTAssertEqual(rows.filter { $0.trackId == "first" }.count, 3)
        XCTAssertEqual(rows.filter { $0.trackId == "second" }.count, 3)
        XCTAssertEqual(Set(rows.compactMap(\.trackName)), ["Caller A", "Caller B"])

        let manifest = BundleManifest(
            formatVersion: "1.0", name: "Two tracks", identifier: "two.tracks",
            source: SourceInfo(organism: "Test", assembly: "test"),
            annotations: [AnnotationTrackInfo(id: "annotations", name: "Genes", path: "annotations.bed", databasePath: "annotations.db")],
            variants: [
                VariantTrackInfo(id: "first", name: "Caller A", path: "variants.vcf", indexPath: "variants.vcf.tbi", databasePath: "variants.db"),
                VariantTrackInfo(id: "second", name: "Caller B", path: "second.vcf", indexPath: "second.vcf.tbi", databasePath: "second.db")
            ]
        )
        let bundle = ReferenceBundle(url: tempDir, manifest: manifest)
        try original.db.setMetadataValues(["variant_caller_parameters_json": #"{"minimumDepth":10}"#])
        // Reopening/refreshing the index must retain both tracks and their own settings.
        for _ in 0..<2 {
            XCTAssertTrue(index.buildFromDatabase(bundle: bundle, trackId: "annotations", databasePath: "annotations.db"))
            XCTAssertEqual(index.queryVariantsForGenes(["BRCA1"]).count, 6)
            XCTAssertEqual(index.variantCallerSettings(for: "first"), "Minimum depth: 10")
            XCTAssertEqual(index.variantCallerSettings(for: "second"), "Not recorded")
        }
        drawer.activeTab = .variants
        drawer.displayedAnnotations = index.queryVariantsOnly()
        XCTAssertEqual(drawer.cellValueString(for: AnnotationTableDrawerView.trackNameColumn, row: 0), "Caller A")
        XCTAssertEqual(drawer.cellValueString(for: AnnotationTableDrawerView.callerSettingsColumn, row: 0), "Minimum depth: 10")
    }

    func testVariantColumnsIdentifyTrackAndRecordedSettings() {
        let columns = AnnotationTableDrawerView.variantColumnDefs.map { $0.0 }
        XCTAssertTrue(columns.contains(AnnotationTableDrawerView.trackNameColumn))
        XCTAssertTrue(columns.contains(AnnotationTableDrawerView.callerSettingsColumn))
        XCTAssertEqual(AnnotationSearchIndex.variantCallerSettingsSummary(parametersJSON:
            #"{"caller":"ivar","minimumDepth":10,"minimumAlleleFrequency":0.05,"ignoreStrandBias":true,"advancedArguments":[]}"#),
            "Caller: ivar; Ignore strand bias: true; Minimum allele frequency: 0.05; Minimum depth: 10")
        XCTAssertEqual(AnnotationSearchIndex.variantCallerSettingsSummary(parametersJSON: nil), "Not recorded")
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// Creates a drawer with only annotations (no variants).
    private func createDrawerWithAnnotationsOnly(
        bedLines: [String] = [
            "chr1\t100\t500\tBRCA1\t0\t+\t100\t500\t0,0,0\t1\t400\t0\tgene\tgene=BRCA1"
        ]
    ) throws -> AnnotationTableDrawerView {
        let bedContent = bedLines.joined(separator: "\n")
        let bedURL = tempDir.appendingPathComponent("annotations.bed")
        try bedContent.write(to: bedURL, atomically: true, encoding: .utf8)
        let dbURL = tempDir.appendingPathComponent("annotations.db")
        try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: dbURL)

        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Test",
            identifier: "test.bundle",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(
                path: "seq.fa.gz",
                indexPath: "seq.fa.gz.fai",
                totalLength: 1000,
                chromosomes: []
            ),
            annotations: [
                AnnotationTrackInfo(
                    id: "annotations",
                    name: "Annotations",
                    path: "annotations.bb",
                    databasePath: "annotations.db"
                )
            ]
        )
        let bundle = ReferenceBundle(url: tempDir, manifest: manifest)

        let searchIndex = AnnotationSearchIndex()
        searchIndex.buildFromDatabase(bundle: bundle, trackId: "annotations", databasePath: "annotations.db")

        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        drawer.setSearchIndex(searchIndex)
        return drawer
    }

    /// Creates a drawer with only variants (no annotations).
    private func createDrawerWithVariantsOnly(
        vcfContent: String = """
        ##fileformat=VCFv4.2
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\trs111\tA\tG\t50.0\tPASS\t.
        chr1\t200\trs222\tAT\tA\t35.0\tPASS\t.
        """
    ) throws -> AnnotationTableDrawerView {
        let vcfURL = tempDir.appendingPathComponent("variants.vcf")
        try vcfContent.write(to: vcfURL, atomically: true, encoding: .utf8)
        let variantDbURL = tempDir.appendingPathComponent("variants.db")
        try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: variantDbURL)

        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Test",
            identifier: "test.bundle",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(
                path: "seq.fa.gz",
                indexPath: "seq.fa.gz.fai",
                totalLength: 1000,
                chromosomes: []
            ),
            variants: [
                VariantTrackInfo(
                    id: "variants",
                    name: "Variants",
                    path: "variants.bcf",
                    indexPath: "variants.bcf.csi",
                    databasePath: "variants.db"
                )
            ]
        )

        let bundle = ReferenceBundle(url: tempDir, manifest: manifest)
        let searchIndex = AnnotationSearchIndex()
        searchIndex.buildIndex(bundle: bundle, chromosomes: [])

        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        drawer.setSearchIndex(searchIndex)
        return drawer
    }

    /// Searches top-level items and one level of submenus for a menu item.
    private func findMenuItem(titled title: String, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.title == title { return item }
            if let submenu = item.submenu {
                if let found = submenu.items.first(where: { $0.title == title }) {
                    return found
                }
            }
        }
        return nil
    }

    // MARK: - DrawerTab Enum Tests

    func testDrawerTabAnnotationsRawValue() {
        XCTAssertEqual(AnnotationTableDrawerView.DrawerTab.annotations.rawValue, 0)
    }

    func testDrawerTabVariantsRawValue() {
        XCTAssertEqual(AnnotationTableDrawerView.DrawerTab.variants.rawValue, 1)
    }

    func testDrawerTabRoundTrip() {
        XCTAssertEqual(AnnotationTableDrawerView.DrawerTab(rawValue: 0), .annotations)
        XCTAssertEqual(AnnotationTableDrawerView.DrawerTab(rawValue: 1), .variants)
        XCTAssertEqual(AnnotationTableDrawerView.DrawerTab(rawValue: 2), .samples)
        XCTAssertNil(AnnotationTableDrawerView.DrawerTab(rawValue: 3))
    }

    // MARK: - Initial State Tests

    func testInitialTabIsAnnotations() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        XCTAssertEqual(drawer.activeTab, .annotations)
    }

    func testInitialAnnotationsDisplayed() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        // Should show annotation data (not variants) in initial view
        XCTAssertFalse(drawer.displayedAnnotations.isEmpty)
        // All initial results should be annotations (not variants)
        for result in drawer.displayedAnnotations {
            XCTAssertFalse(result.isVariant, "Initial tab should show annotations, not variants")
        }
    }

    func testAnnotationCountTrackedSeparately() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        // Should display annotations, not all items
        XCTAssertEqual(drawer.displayedAnnotations.count, 2, "Should show 2 annotations in initial view")
    }

    /// Switches drawer to the variants tab and waits for the async variant query to complete.
    /// The variant query dispatches to a background thread and delivers results via
    /// `DispatchQueue.main.async`, so we need to drain the run loop to receive the results.
    /// The wait ends as soon as the query does; the 10 s timeout leaves room for the
    /// parallel unit tier.
    private func switchToVariantsAndWait(_ drawer: AnnotationTableDrawerView, timeout: TimeInterval = 10) {
        drawer.switchToTab(.variants)
        let deadline = Date().addingTimeInterval(timeout)
        // Wait until the async variant query finishes (isVariantQuerying becomes false)
        // or data arrives, whichever comes first.
        while (drawer.displayedAnnotations.isEmpty && drawer.isVariantQuerying) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func waitForDisplayedAnnotations(
        _ drawer: AnnotationTableDrawerView,
        timeout: TimeInterval = 10,
        matching predicate: () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    // MARK: - Tab Switching Tests

    func testSwitchToVariantsTab() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertEqual(drawer.activeTab, .variants)
    }

    func testVariantsTabShowsVariantData() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        // Should show variant data
        XCTAssertFalse(drawer.displayedAnnotations.isEmpty)
        for result in drawer.displayedAnnotations {
            XCTAssertTrue(result.isVariant, "Variants tab should show variants, not annotations")
        }
    }

    func testVariantsTabShowsCorrectCount() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertEqual(drawer.displayedAnnotations.count, 3, "Should show 3 variants")
    }

    func testSwitchBackToAnnotationsTab() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertEqual(drawer.activeTab, .variants)

        drawer.switchToTab(.annotations)
        XCTAssertEqual(drawer.activeTab, .annotations)
        // Should show annotations again
        for result in drawer.displayedAnnotations {
            XCTAssertFalse(result.isVariant, "Switching back to annotations should show annotations")
        }
    }

    func testVariantAsyncCompletionDoesNotOverwriteAnnotationsAfterTabSwitch() throws {
        let variantRows = (1...1200).map { idx in
            "chr1\t\(1000 + idx)\trs\(idx)\tA\tG\t30.0\tPASS\t."
        }.joined(separator: "\n")
        let vcf = """
        ##fileformat=VCFv4.2
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        \(variantRows)
        """

        let drawer = try createDrawerWithAnnotationsAndVariants(vcfContent: vcf)
        drawer.switchToTab(.variants)
        drawer.switchToTab(.annotations)

        let deadline = Date().addingTimeInterval(10)
        while drawer.isVariantQuerying && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))

        XCTAssertEqual(drawer.activeTab, .annotations)
        XCTAssertFalse(drawer.displayedAnnotations.isEmpty)
        XCTAssertTrue(drawer.displayedAnnotations.allSatisfy { !$0.isVariant })
    }

    func testActiveFilterInitiallyReturnsGenomeWideResultsEvenInRegionScope() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        drawer.debugSetVariantScopeRegionEnabled(true)
        drawer.debugSetViewportRegion(chromosome: "chr1", start: 240, end: 260)
        drawer.debugSetVariantFilterText("rs")

        switchToVariantsAndWait(drawer)

        let names = Set(drawer.displayedAnnotations.map(\.name))
        XCTAssertEqual(names, ["rs12345", "rs67890"], "Applying a new filter should show genome-wide hits before exploration narrowing")
    }

    func testActiveFilterIgnoresSelectedAnnotationRegionWhenGenomeScope() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        drawer.debugSetVariantScopeRegionEnabled(false) // Genome scope
        drawer.debugSetSelectedAnnotationRegion(chromosome: "chr1", start: 140, end: 160)
        drawer.debugSetVariantFilterText("rs")

        switchToVariantsAndWait(drawer)

        let names = Set(drawer.displayedAnnotations.map(\.name))
        XCTAssertEqual(names, ["rs12345", "rs67890"], "Filtered query should be genome-wide before optional viewport post-filtering")
    }

    func testViewportExplorationReusesCachedFilteredTableRows() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        drawer.debugSetVariantScopeRegionEnabled(true)
        drawer.debugSetVariantFilterText("rs")
        drawer.debugSetViewportRegion(chromosome: "chr1", start: 140, end: 180)
        switchToVariantsAndWait(drawer)

        let firstQueryCount = drawer.debugGetVariantQueryExecutionCount()
        XCTAssertEqual(Set(drawer.displayedAnnotations.map(\.name)), ["rs12345", "rs67890"])

        drawer.debugMarkViewportExploration()
        drawer.debugSetViewportRegion(chromosome: "chr1", start: 240, end: 280)
        drawer.debugRefreshDisplayedAnnotations()

        let deadline = Date().addingTimeInterval(10)
        while drawer.isVariantQuerying && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }

        XCTAssertEqual(drawer.debugGetVariantQueryExecutionCount(), firstQueryCount, "Viewport exploration should reuse cached filtered rows")
        XCTAssertEqual(Set(drawer.displayedAnnotations.map(\.name)), ["rs67890"])
    }

    // MARK: - Column Configuration Tests

    func testAnnotationTabHasAnnotationColumns() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        // Annotations tab should show annotation data
        XCTAssertFalse(drawer.displayedAnnotations.isEmpty)
        // The annotations should NOT have variant fields
        let first = drawer.displayedAnnotations[0]
        XCTAssertNil(first.ref)
        XCTAssertNil(first.alt)
    }

    func testVariantTabShowsVariantFields() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        XCTAssertFalse(drawer.displayedAnnotations.isEmpty)
        let first = drawer.displayedAnnotations[0]
        XCTAssertNotNil(first.ref)
        XCTAssertNotNil(first.alt)
        XCTAssertTrue(first.isVariant)
    }

    // MARK: - Variant Data Accuracy Tests

    func testVariantIDDisplayed() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        let names = drawer.displayedAnnotations.map { $0.name }
        XCTAssertTrue(names.contains("rs12345"), "Should contain rs12345")
        XCTAssertTrue(names.contains("rs67890"), "Should contain rs67890")
    }

    func testVariantTypesCorrect() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        let types = Set(drawer.displayedAnnotations.map { $0.type })
        // rs12345: A>G = SNP, rs67890: TC>T = DEL, .: G>GAA = INS
        XCTAssertTrue(types.contains("SNP"), "Should have SNP variant")
        XCTAssertTrue(types.contains("DEL"), "Should have DEL variant")
        XCTAssertTrue(types.contains("INS"), "Should have INS variant")
    }

    func testVariantRefAltFields() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        let snp = drawer.displayedAnnotations.first { $0.name == "rs12345" }
        XCTAssertEqual(snp?.ref, "A")
        XCTAssertEqual(snp?.alt, "G")

        let del = drawer.displayedAnnotations.first { $0.name == "rs67890" }
        XCTAssertEqual(del?.ref, "TC")
        XCTAssertEqual(del?.alt, "T")
    }

    func testVariantQualityField() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        let snp = drawer.displayedAnnotations.first { $0.name == "rs12345" }
        XCTAssertEqual(snp?.quality ?? -1, 30.0, accuracy: 0.01)

        let del = drawer.displayedAnnotations.first { $0.name == "rs67890" }
        XCTAssertEqual(del?.quality ?? -1, 45.5, accuracy: 0.01)
    }

    func testVariantFilterField() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        let snp = drawer.displayedAnnotations.first { $0.name == "rs12345" }
        XCTAssertEqual(snp?.filter, "PASS")

        let ins = drawer.displayedAnnotations.first { $0.type == "INS" }
        XCTAssertEqual(ins?.filter, "LowQual")
    }

    func testVariantPositionIs0Based() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        // VCF has POS=150 (1-based), DB stores 0-based = 149
        let snp = drawer.displayedAnnotations.first { $0.name == "rs12345" }
        XCTAssertEqual(snp?.start, 149)
    }

    // MARK: - Tab Control Visibility Tests

    func testTabControlHiddenWhenNoVariants() throws {
        let drawer = try createDrawerWithAnnotationsOnly()
        // Tab control should be hidden when there are no variants
        // (We verify via the active tab staying at annotations)
        XCTAssertEqual(drawer.activeTab, .annotations)
    }

    func testTabControlVisibleWhenVariantsExist() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        // Tab should be usable (we can switch to variants)
        switchToVariantsAndWait(drawer)
        XCTAssertEqual(drawer.activeTab, .variants)
        XCTAssertFalse(drawer.displayedAnnotations.isEmpty)
    }

    // MARK: - Variant Filtering Tests

    func testVariantTypeChipFiltering() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        // All 3 variants should be visible initially
        XCTAssertEqual(drawer.displayedAnnotations.count, 3)
        XCTAssertTrue(drawer.selectAnnotation(named: "rs12345"))

        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(findMenuItem(titled: "Filter to SNP Only", in: menu))
        drawer.filterToTypeAction(item)
        waitForDisplayedAnnotations(drawer) {
            drawer.displayedAnnotations.count == 1
        }

        XCTAssertEqual(drawer.displayedAnnotations.count, 1)
        XCTAssertEqual(drawer.displayedAnnotations.first?.name, "rs12345")
        XCTAssertEqual(Set(drawer.displayedAnnotations.map { $0.type }), ["SNP"])
    }

    func testAnnotationFilteringIndependentOfVariants() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        // On annotation tab, we should see only annotations
        XCTAssertEqual(drawer.displayedAnnotations.count, 2)
        let types = Set(drawer.displayedAnnotations.map { $0.type })
        // Annotation types should not include variant types
        XCTAssertFalse(types.contains("SNP"))
        XCTAssertFalse(types.contains("DEL"))
        XCTAssertFalse(types.contains("INS"))
    }

    // MARK: - Variant Context Menu Tests

    func testVariantContextMenuHasCopyVariantID() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertTrue(drawer.selectAnnotation(named: "rs12345"))

        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)

        let item = findMenuItem(titled: "Copy Variant ID", in: menu)
        XCTAssertNotNil(item, "Variant context menu should have 'Copy Variant ID'")
    }

    func testVariantContextMenuHasCopyCoordinates() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertTrue(drawer.selectAnnotation(named: "rs12345"))

        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)

        let item = findMenuItem(titled: "Copy Coordinates", in: menu)
        XCTAssertNotNil(item, "Variant context menu should have 'Copy Coordinates'")
    }

    func testVariantContextMenuHasCopyRefAlt() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertTrue(drawer.selectAnnotation(named: "rs12345"))

        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)

        let item = findMenuItem(titled: "Copy Ref/Alt", in: menu)
        XCTAssertNotNil(item, "Variant context menu should have 'Copy Ref/Alt'")
    }

    func testVariantContextMenuHasCopyAsVCFLine() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertTrue(drawer.selectAnnotation(named: "rs12345"))

        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)

        let item = findMenuItem(titled: "Copy as VCF Line", in: menu)
        XCTAssertNotNil(item, "Variant context menu should have 'Copy as VCF Line'")
    }

    func testVariantContextMenuHasZoomToVariant() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertTrue(drawer.selectAnnotation(named: "rs12345"))

        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)

        let item = findMenuItem(titled: "Zoom to Variant", in: menu)
        XCTAssertNotNil(item, "Variant context menu should have 'Zoom to Variant'")
    }

    func testVariantContextMenuHasFilterToType() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertTrue(drawer.selectAnnotation(named: "rs12345"))

        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)

        // rs12345 is a SNP
        let item = findMenuItem(titled: "Filter to SNP Only", in: menu)
        XCTAssertNotNil(item, "Variant context menu should have 'Filter to SNP Only'")
    }

    func testVariantContextMenuDoesNotHaveAnnotationItems() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        XCTAssertTrue(drawer.selectAnnotation(named: "rs12345"))

        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)

        // Variant context menu should NOT have annotation-specific items
        XCTAssertNil(findMenuItem(titled: "Copy Sequence", in: menu))
        XCTAssertNil(findMenuItem(titled: "Copy Reverse Complement", in: menu))
        XCTAssertNil(findMenuItem(titled: "Copy as FASTA", in: menu))
        XCTAssertNil(findMenuItem(titled: "Extract Sequence\u{2026}", in: menu))
    }

    func testAnnotationContextMenuDoesNotHaveVariantItems() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        // Stay on annotations tab
        XCTAssertTrue(drawer.selectAnnotation(named: "BRCA1"))

        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)

        // Annotation context menu should NOT have variant-specific items
        XCTAssertNil(findMenuItem(titled: "Copy Variant ID", in: menu))
        XCTAssertNil(findMenuItem(titled: "Copy Ref/Alt", in: menu))
        XCTAssertNil(findMenuItem(titled: "Copy as VCF Line", in: menu))
    }

    // MARK: - SearchResult isVariant Tests

    func testSearchResultIsVariantWhenRefPresent() {
        let result = AnnotationSearchIndex.SearchResult(
            name: "rs123",
            chromosome: "chr1",
            start: 100,
            end: 101,
            trackId: "variants",
            type: "SNP",
            ref: "A",
            alt: "G"
        )
        XCTAssertTrue(result.isVariant)
    }

    func testSearchResultIsNotVariantWhenRefNil() {
        let result = AnnotationSearchIndex.SearchResult(
            name: "BRCA1",
            chromosome: "chr1",
            start: 100,
            end: 500,
            trackId: "annotations",
            type: "gene"
        )
        XCTAssertFalse(result.isVariant)
    }

    func testSearchResultVariantFieldsPreserved() {
        let result = AnnotationSearchIndex.SearchResult(
            name: "rs999",
            chromosome: "chr1",
            start: 50,
            end: 51,
            trackId: "variants",
            type: "SNP",
            ref: "C",
            alt: "T",
            quality: 99.9,
            filter: "PASS",
            sampleCount: 42,
            variantRowId: 7
        )
        XCTAssertEqual(result.ref, "C")
        XCTAssertEqual(result.alt, "T")
        XCTAssertEqual(result.quality ?? -1, 99.9, accuracy: 0.01)
        XCTAssertEqual(result.filter, "PASS")
        XCTAssertEqual(result.sampleCount, 42)
        XCTAssertEqual(result.variantRowId, 7)
    }

    // MARK: - Sorting Tests

    func testVariantSortByQuality() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        // Verify initial data has different qualities
        let qualities = drawer.displayedAnnotations.compactMap { $0.quality }
        XCTAssertEqual(qualities.count, 3)

        // Verify qualities include expected values
        XCTAssertTrue(qualities.contains(where: { abs($0 - 30.0) < 0.01 }))
        XCTAssertTrue(qualities.contains(where: { abs($0 - 45.5) < 0.01 }))
        XCTAssertTrue(qualities.contains(where: { abs($0 - 20.0) < 0.01 }))
    }

    func testVariantSortByPosition() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)

        // Variants should be in order by position (default sort from SQLite is chromosome, position)
        let positions = drawer.displayedAnnotations.map { $0.start }
        XCTAssertEqual(positions, positions.sorted(), "Variants should be sorted by position")
    }

    // MARK: - Variants-Only Bundle Tests

    func testVariantsOnlyBundle() throws {
        let drawer = try createDrawerWithVariantsOnly()
        // With no annotations, the initial annotations tab should be empty or
        // we should be able to switch to variants
        switchToVariantsAndWait(drawer)
        XCTAssertEqual(drawer.displayedAnnotations.count, 2)
    }

    func testVariantsOnlyBundleVariantTypes() throws {
        let drawer = try createDrawerWithVariantsOnly()
        switchToVariantsAndWait(drawer)

        let types = Set(drawer.displayedAnnotations.map { $0.type })
        XCTAssertTrue(types.contains("SNP"))
        XCTAssertTrue(types.contains("DEL"))
    }

    // MARK: - Multi-Sample VCF Tests

    func testMultiSampleVCFSampleCount() throws {
        let multiSampleVCF = """
        ##fileformat=VCFv4.2
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tSample1\tSample2\tSample3
        chr1\t100\trs111\tA\tG\t50.0\tPASS\t.\tGT\t0/1\t1/1\t0/0
        chr1\t200\trs222\tAT\tA\t35.0\tPASS\t.\tGT\t./.\t0/1\t./0
        """

        let drawer = try createDrawerWithAnnotationsAndVariants(vcfContent: multiSampleVCF)
        switchToVariantsAndWait(drawer)

        let rs111 = drawer.displayedAnnotations.first { $0.name == "rs111" }
        XCTAssertEqual(rs111?.sampleCount, 3, "All 3 samples have genotype data")

        let rs222 = drawer.displayedAnnotations.first { $0.name == "rs222" }
        // ./. is fully missing (excluded), 0/1 and ./0 are counted (2 non-missing)
        XCTAssertEqual(rs222?.sampleCount, 2, "2 of 3 samples have non-missing genotype data")
    }

    // MARK: - VariantDatabaseRecord.toSearchResult Tests

    func testVariantDatabaseRecordToSearchResult() {
        let record = VariantDatabaseRecord(
            id: 42,
            chromosome: "chr5",
            position: 1000,
            end: 1001,
            variantID: "rs54321",
            ref: "G",
            alt: "A",
            variantType: "SNP",
            quality: 88.8,
            filter: "PASS",
            info: "DP=100",
            sampleCount: 5
        )

        let result = record.toSearchResult(trackId: "my-variants")
        XCTAssertEqual(result.name, "rs54321")
        XCTAssertEqual(result.chromosome, "chr5")
        XCTAssertEqual(result.start, 1000)
        XCTAssertEqual(result.end, 1001)
        XCTAssertEqual(result.trackId, "my-variants")
        XCTAssertEqual(result.type, "SNP")
        XCTAssertEqual(result.strand, ".")
        XCTAssertEqual(result.ref, "G")
        XCTAssertEqual(result.alt, "A")
        XCTAssertEqual(result.quality ?? -1, 88.8, accuracy: 0.01)
        XCTAssertEqual(result.filter, "PASS")
        XCTAssertEqual(result.sampleCount, 5)
        XCTAssertEqual(result.variantRowId, 42)
        XCTAssertTrue(result.isVariant)
    }

    // MARK: - AnnotationSearchIndex Tab-Specific Query Tests

    func testAnnotationSearchIndexQueryAnnotationsOnly() throws {
        let bedURL = tempDir.appendingPathComponent("annotations.bed")
        try "chr1\t100\t500\tBRCA1\t0\t+\t100\t500\t0,0,0\t1\t400\t0\tgene\t.".write(to: bedURL, atomically: true, encoding: .utf8)
        let annotDbURL = tempDir.appendingPathComponent("annotations.db")
        try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: annotDbURL)

        let vcfURL = tempDir.appendingPathComponent("variants.vcf")
        try "##fileformat=VCFv4.2\n#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\nchr1\t100\trs1\tA\tG\t30\tPASS\t.".write(to: vcfURL, atomically: true, encoding: .utf8)
        let variantDbURL = tempDir.appendingPathComponent("variants.db")
        try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: variantDbURL)

        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Test",
            identifier: "test",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(path: "s.fa.gz", indexPath: "s.fa.gz.fai", totalLength: 1000, chromosomes: []),
            annotations: [AnnotationTrackInfo(id: "a", name: "A", path: "a.bb", databasePath: "annotations.db")],
            variants: [VariantTrackInfo(id: "v", name: "V", path: "v.bcf", indexPath: "v.csi", databasePath: "variants.db")]
        )
        let bundle = ReferenceBundle(url: tempDir, manifest: manifest)
        let index = AnnotationSearchIndex()
        index.buildFromDatabase(bundle: bundle, trackId: "a", databasePath: "annotations.db")

        let annotResults = index.queryAnnotationsOnly()
        XCTAssertEqual(annotResults.count, 1)
        XCTAssertFalse(annotResults[0].isVariant)

        let variantResults = index.queryVariantsOnly()
        XCTAssertEqual(variantResults.count, 1)
        XCTAssertTrue(variantResults[0].isVariant)
    }

    func testAnnotationSearchIndexAnnotationCount() throws {
        let bedURL = tempDir.appendingPathComponent("annotations.bed")
        let lines = (1...5).map { "chr1\t\($0*100)\t\($0*100+50)\tGene\($0)\t0\t+\t\($0*100)\t\($0*100+50)\t0,0,0\t1\t50\t0\tgene\t." }
        try lines.joined(separator: "\n").write(to: bedURL, atomically: true, encoding: .utf8)
        let annotDbURL = tempDir.appendingPathComponent("annotations.db")
        try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: annotDbURL)

        let vcfURL = tempDir.appendingPathComponent("variants.vcf")
        try "##fileformat=VCFv4.2\n#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\nchr1\t100\trs1\tA\tG\t30\tPASS\t.\nchr1\t200\trs2\tC\tT\t40\tPASS\t.".write(to: vcfURL, atomically: true, encoding: .utf8)
        let variantDbURL = tempDir.appendingPathComponent("variants.db")
        try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: variantDbURL)

        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Test",
            identifier: "test",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(path: "s.fa.gz", indexPath: "s.fa.gz.fai", totalLength: 1000, chromosomes: []),
            annotations: [AnnotationTrackInfo(id: "a", name: "A", path: "a.bb", databasePath: "annotations.db")],
            variants: [VariantTrackInfo(id: "v", name: "V", path: "v.bcf", indexPath: "v.csi", databasePath: "variants.db")]
        )
        let bundle = ReferenceBundle(url: tempDir, manifest: manifest)
        let index = AnnotationSearchIndex()
        index.buildFromDatabase(bundle: bundle, trackId: "a", databasePath: "annotations.db")

        XCTAssertEqual(index.queryAnnotationCount(), 5)
        XCTAssertEqual(index.queryVariantCount(), 2)
        XCTAssertEqual(index.entryCount, 5)
        XCTAssertEqual(index.variantCount, 2)
    }

    func testAnnotationSearchIndexAnnotationTypesVsVariantTypes() throws {
        let bedURL = tempDir.appendingPathComponent("annotations.bed")
        try "chr1\t100\t500\tBRCA1\t0\t+\t100\t500\t0,0,0\t1\t400\t0\tgene\t.\nchr1\t600\t700\tXM_001\t0\t+\t600\t700\t0,0,0\t1\t100\t0\tmRNA\t.".write(to: bedURL, atomically: true, encoding: .utf8)
        let annotDbURL = tempDir.appendingPathComponent("annotations.db")
        try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: annotDbURL)

        let vcfURL = tempDir.appendingPathComponent("variants.vcf")
        try "##fileformat=VCFv4.2\n#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\nchr1\t100\trs1\tA\tG\t30\tPASS\t.\nchr1\t200\trs2\tAT\tA\t40\tPASS\t.".write(to: vcfURL, atomically: true, encoding: .utf8)
        let variantDbURL = tempDir.appendingPathComponent("variants.db")
        try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: variantDbURL)

        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Test",
            identifier: "test",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(path: "s.fa.gz", indexPath: "s.fa.gz.fai", totalLength: 1000, chromosomes: []),
            annotations: [AnnotationTrackInfo(id: "a", name: "A", path: "a.bb", databasePath: "annotations.db")],
            variants: [VariantTrackInfo(id: "v", name: "V", path: "v.bcf", indexPath: "v.csi", databasePath: "variants.db")]
        )
        let bundle = ReferenceBundle(url: tempDir, manifest: manifest)
        let index = AnnotationSearchIndex()
        index.buildFromDatabase(bundle: bundle, trackId: "a", databasePath: "annotations.db")

        let annotTypes = index.annotationTypes
        XCTAssertTrue(annotTypes.contains("gene"))
        XCTAssertTrue(annotTypes.contains("mRNA"))
        XCTAssertFalse(annotTypes.contains("SNP"))
        XCTAssertFalse(annotTypes.contains("DEL"))

        let variantTypes = index.variantTypes
        XCTAssertTrue(variantTypes.contains("SNP"))
        XCTAssertTrue(variantTypes.contains("DEL"))
        XCTAssertFalse(variantTypes.contains("gene"))
        XCTAssertFalse(variantTypes.contains("mRNA"))

        // allTypes should include everything
        let allTypes = index.allTypes
        XCTAssertTrue(allTypes.contains("gene"))
        XCTAssertTrue(allTypes.contains("mRNA"))
        XCTAssertTrue(allTypes.contains("SNP"))
        XCTAssertTrue(allTypes.contains("DEL"))
    }

    func testVariantInfoKeysMixedTypesResolveToString() throws {
        let numericVCF = """
        ##fileformat=VCFv4.2
        ##INFO=<ID=SCORE,Number=1,Type=Float,Description="Numeric score">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\trsN\tA\tG\t50\tPASS\tSCORE=1.5
        """
        let textVCF = """
        ##fileformat=VCFv4.2
        ##INFO=<ID=SCORE,Number=1,Type=String,Description="Text score">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t120\trsT\tC\tT\t40\tPASS\tSCORE=HIGH
        """

        let numericVCFURL = tempDir.appendingPathComponent("variants_numeric.vcf")
        let textVCFURL = tempDir.appendingPathComponent("variants_text.vcf")
        try numericVCF.write(to: numericVCFURL, atomically: true, encoding: .utf8)
        try textVCF.write(to: textVCFURL, atomically: true, encoding: .utf8)

        let numericDBURL = tempDir.appendingPathComponent("variants_numeric.db")
        let textDBURL = tempDir.appendingPathComponent("variants_text.db")
        try VariantDatabase.createFromVCF(vcfURL: numericVCFURL, outputURL: numericDBURL)
        try VariantDatabase.createFromVCF(vcfURL: textVCFURL, outputURL: textDBURL)

        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Test",
            identifier: "mixed.info.types",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(path: "s.fa.gz", indexPath: "s.fa.gz.fai", totalLength: 1000, chromosomes: []),
            variants: [
                VariantTrackInfo(id: "v_numeric", name: "Numeric", path: "numeric.bcf", indexPath: "numeric.csi", databasePath: "variants_numeric.db"),
                VariantTrackInfo(id: "v_text", name: "Text", path: "text.bcf", indexPath: "text.csi", databasePath: "variants_text.db"),
            ]
        )
        let bundle = ReferenceBundle(url: tempDir, manifest: manifest)
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: bundle, chromosomes: [])

        let scoreDef = index.variantInfoKeys.first(where: { $0.key == "SCORE" })
        XCTAssertEqual(scoreDef?.type, "String", "Mixed INFO types should normalize to String")
    }

    func testVariantToolbarDensityCompactsInNarrowPane() {
        XCTAssertEqual(AnnotationTableDrawerView.variantToolbarDensity(forWidth: 900), .full)
        XCTAssertEqual(AnnotationTableDrawerView.variantToolbarDensity(forWidth: 680), .compact)
        XCTAssertEqual(AnnotationTableDrawerView.variantToolbarDensity(forWidth: 520), .minimal)
    }

    func testEveryFixedVariantColumnMapsToItsDeclaredFilterKey() {
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 900, height: 240))

        for (identifier, _, _, _, key) in AnnotationTableDrawerView.variantColumnDefs {
            XCTAssertEqual(drawer.variantFilterKey(forColumnIdentifier: identifier.rawValue), key)
        }
        XCTAssertEqual(drawer.variantFilterKey(forColumnIdentifier: "info_DP"), "info_DP")
    }

    func testVariantColumnValuesIncludeTrackSettingsAndCodingFeature() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let row = AnnotationSearchIndex.SearchResult(
            name: "rs1", chromosome: "chr1", start: 9, end: 10,
            trackId: "caller-a", trackName: "Caller A", type: "SNP",
            ref: "A", alt: "G", variantRowId: 1
        )

        XCTAssertEqual(drawer.variantColumnValue(row, key: "track_name"), "Caller A")
        XCTAssertEqual(drawer.variantColumnValue(row, key: "caller_settings"), "Not recorded")
        XCTAssertNotNil(drawer.variantColumnValue(row, key: "coding_feature"))
    }

    func testNumericInfoEqualityAndInvalidValuesUseNumericSemantics() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.infoColumnKeys = [(key: "DP", type: "Integer", description: "Depth")]

        XCTAssertTrue(drawer.variantColumnMatches(actual: "2.0", op: "=", expected: "2", key: "info_DP"))
        XCTAssertFalse(drawer.variantColumnMatches(actual: "10", op: "=", expected: "2", key: "info_DP"))
        XCTAssertFalse(drawer.variantColumnMatches(actual: "", op: ">", expected: "2", key: "info_DP"))
        XCTAssertFalse(drawer.variantColumnMatches(actual: "invalid", op: "<", expected: "2", key: "info_DP"))
        XCTAssertTrue(drawer.variantColumnMatches(actual: "", op: "=", expected: "", key: "info_DP"))
    }

    func testStringInfoEqualityRemainsLexical() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.infoColumnKeys = [(key: "FLAG", type: "String", description: "Flag")]

        XCTAssertTrue(drawer.variantColumnMatches(actual: "PASS", op: "=", expected: "pass", key: "info_FLAG"))
        XCTAssertFalse(drawer.variantColumnMatches(actual: "2.0", op: "=", expected: "2", key: "info_FLAG"))
    }

    func testVariantSortIsRetainedWhenBaseResultsAndFiltersChange() {
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 900, height: 240))
        drawer.activeTab = .variants
        drawer.activeVariantSubtab = .calls
        drawer.configureColumnsForTab(.variants)
        drawer.tableView.sortDescriptors = [NSSortDescriptor(key: "track_name", ascending: false)]
        let alpha = AnnotationSearchIndex.SearchResult(
            name: "a", chromosome: "chr1", start: 1, end: 2,
            trackId: "a", trackName: "Alpha", type: "SNP", variantRowId: 1
        )
        let beta = AnnotationSearchIndex.SearchResult(
            name: "b", chromosome: "chr1", start: 2, end: 3,
            trackId: "b", trackName: "Beta", type: "SNP", variantRowId: 1
        )

        drawer.setVariantBaseResults([alpha, beta])
        XCTAssertEqual(drawer.displayedAnnotations.map(\.trackId), ["b", "a"])
        drawer.variantColumnFilterClauses = [.init(key: "track_name", op: "~", value: "a")]
        drawer.applyVariantColumnFiltersFromBase()
        XCTAssertEqual(drawer.displayedAnnotations.map(\.trackId), ["b", "a"])
        drawer.clearVariantColumnFilters(nil)
        XCTAssertEqual(drawer.displayedAnnotations.map(\.trackId), ["b", "a"])
    }

    // MARK: - Edge Cases

    func testEmptyVariantDatabase() throws {
        let vcfContent = """
        ##fileformat=VCFv4.2
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        """

        let drawer = try createDrawerWithAnnotationsAndVariants(vcfContent: vcfContent)
        switchToVariantsAndWait(drawer)
        XCTAssertTrue(drawer.displayedAnnotations.isEmpty, "Empty VCF should produce no variants")
    }

    func testSelectAnnotationWorksOnVariantTab() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        let found = drawer.selectAnnotation(named: "rs12345")
        XCTAssertTrue(found, "Should find rs12345 in variant tab")
    }

    func testSelectAnnotationFailsForMissingName() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        let found = drawer.selectAnnotation(named: "nonexistent")
        XCTAssertFalse(found, "Should not find nonexistent variant")
    }

    func testAnnotationNotFoundOnVariantTab() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        switchToVariantsAndWait(drawer)
        let found = drawer.selectAnnotation(named: "BRCA1")
        XCTAssertFalse(found, "BRCA1 is an annotation, not a variant — should not be on variant tab")
    }

    func testVariantNotFoundOnAnnotationTab() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        let found = drawer.selectAnnotation(named: "rs12345")
        XCTAssertFalse(found, "rs12345 is a variant — should not be on annotation tab")
    }

    func testVariantSearchParsesGenesWithCommaSpace() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        let parsed = drawer.debugParseVariantFilterText("genes=BRCA1, TP53")
        XCTAssertEqual(parsed.geneList, ["BRCA1", "TP53"])
        XCTAssertTrue(parsed.nameFilter.isEmpty)
    }

    func testVariantSearchParsesFilterEqualsWithoutSemicolon() throws {
        let drawer = try createDrawerWithAnnotationsAndVariants()
        let parsed = drawer.debugParseVariantFilterText("filter=PASS")
        XCTAssertEqual(parsed.filterValue, "PASS")
        XCTAssertTrue(parsed.geneList.isEmpty)
    }

    func testVariantSearchResolvesImpactAliasToAvailableInfoKey() throws {
        let vcfContent = """
        ##fileformat=VCFv4.2
        ##INFO=<ID=CSQ_IMPACT,Number=1,Type=String,Description=\"Impact\">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t150\trs12345\tA\tG\t30.0\tPASS\tCSQ_IMPACT=HIGH
        """
        let drawer = try createDrawerWithAnnotationsAndVariants(vcfContent: vcfContent)
        let keys = drawer.debugParseVariantInfoFilterKeys("IMPACT=HIGH")
        XCTAssertEqual(keys, ["CSQ_IMPACT"])
    }

    func testVariantSearchResolvesSemicolonImpactAliasToAvailableInfoKey() throws {
        let vcfContent = """
        ##fileformat=VCFv4.2
        ##INFO=<ID=ANN_IMPACT,Number=1,Type=String,Description=\"Impact\">
        ##INFO=<ID=DP,Number=1,Type=Integer,Description=\"Depth\">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t150\trs12345\tA\tG\t30.0\tPASS\tANN_IMPACT=HIGH;DP=22
        """
        let drawer = try createDrawerWithAnnotationsAndVariants(vcfContent: vcfContent)
        let keys = drawer.debugParseVariantInfoFilterKeys("IMPACT=HIGH; DP>=10")
        XCTAssertEqual(keys, ["ANN_IMPACT", "DP"])
    }
}
