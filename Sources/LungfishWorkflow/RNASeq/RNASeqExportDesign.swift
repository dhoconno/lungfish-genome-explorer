// RNASeqExportDesign.swift - The settings of an export and the design check before a batch step (Phase 5.1 lane RS-HANDOFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `SCR/rulings/ADJ-BULK.md:104-107`. When a batch is nested in or equal to a level of a design factor, or holds only whole
// levels of it so that `~ batch + design` loses full rank (C7's batch B holds exactly days 3 and 10), ComBat-seq and sva
// are refused in words that name the batch, the factor and its levels. The same check runs in each template before its batch step.

import Foundation

/// One row a sample with named columns, as `samples.tsv` of the export holds them.
public struct RNASeqExportSampleTable: Equatable, Sendable {
    public var columns: [String]
    public var rows: [[String]]

    public init(columns: [String], rows: [[String]]) {
        self.columns = columns
        self.rows = rows
    }

    func values(of column: String) -> [String]? {
        columns.firstIndex(of: column).map { index in rows.map { index < $0.count ? $0[index] : "" } }
    }
}

public struct RNASeqExportSettings: Equatable, Sendable {
    public struct Contrast: Equatable, Sendable {
        public var factor: String
        public var numerator: String
        public var denominator: String

        public init(factor: String, numerator: String, denominator: String) {
            self.factor = factor
            self.numerator = numerator
            self.denominator = denominator
        }
    }

    public enum BatchCorrection: String, Sendable { case none, combatSeq = "combat-seq", sva }

    /// Columns of `samples.tsv` that enter the model. The last is the factor the contrasts test.
    public var design: [String]
    public var contrasts: [Contrast]
    public var padjCutoff: Double
    /// A bar on the MLE log2 fold change, none by default.
    public var lfcBar: Double?
    public var batch: String?
    public var batchCorrection: BatchCorrection

    public init(
        design: [String] = [], contrasts: [Contrast] = [], padjCutoff: Double = 0.05, lfcBar: Double? = nil, batch: String? = nil,
        batchCorrection: BatchCorrection = .none
    ) {
        self.design = design
        self.contrasts = contrasts
        self.padjCutoff = padjCutoff
        self.lfcBar = lfcBar
        self.batch = batch
        self.batchCorrection = batchCorrection
    }
}

public enum RNASeqExportDesignCheck {
    public static func check(_ settings: RNASeqExportSettings, samples: RNASeqExportSampleTable) throws {
        for term in settings.design {
            guard let values = samples.values(of: term) else {
                throw RNASeqExportRefusal(
                    "The design names the column \(term), which samples.tsv does not hold. Its columns are \(samples.columns.joined(separator: ", ")).")
            }
            if let at = values.firstIndex(of: "") {
                throw RNASeqExportRefusal("The design column \(term) has no value for the sample \(samples.rows[at].first ?? ""). Fill it in the sample sheet or leave the column out of the design.")
            }
            try requireRName(term, role: "design column", flag: "--design", step: settings.batchCorrection)
            // R reads a cell NA of samples.tsv as a missing value (read.delim's default na.strings), so the scripts would stop on it.
            if let at = values.firstIndex(of: "NA") {
                throw RNASeqExportRefusal(
                    "The design column \(term) holds NA for the sample \(samples.rows[at].first ?? ""), and R reads NA in samples.tsv as a missing value, "
                        + "so deseq2.R and edger-limma-dream.R would stop on it. Rename the level in the sample sheet, or leave the column out of the design.")
            }
            try requireDistinctRNames(term, levels: values)
        }
        try checkContrasts(settings, samples: samples)
        let step = settings.batchCorrection
        guard step != .none else {
            if settings.batch != nil {
                throw RNASeqExportRefusal("--batch names the column a batch step corrects, and --batch-correction is none, so no step would run. Pass --batch-correction combat-seq or sva, or name the column in --design to model it.")
            }
            return
        }
        guard let batch = settings.batch else {
            throw RNASeqExportRefusal("--batch-correction \(step.rawValue) needs --batch, the column of samples.tsv that names each sample's batch.")
        }
        guard let batches = samples.values(of: batch), !batches.contains("") else {
            throw RNASeqExportRefusal("The batch column \(batch) is missing from samples.tsv or has an empty cell. Its columns are \(samples.columns.joined(separator: ", ")).")
        }
        // Both steps keep the batch in the model formula (RNASEQ-S1 fix B), so its name must be one R can read.
        try requireRName(batch, role: "batch column", flag: "--batch", step: step)
        if batches.contains("NA") {
            throw RNASeqExportRefusal(
                "The batch column \(batch) holds NA, and R reads NA in samples.tsv as a missing value, so the batch step would stop on it. "
                    + "Rename the batch in the sample sheet, then run the export again.")
        }
        guard !settings.design.isEmpty else {
            throw RNASeqExportRefusal("--batch-correction \(step.rawValue) needs --design, so the correction can leave the tested difference alone.")
        }
        // ComBat-seq takes the batch out of the counts before any contrast tests them. A first contrast on the batch stopped sva's
        // ComBat_seq in its own words, and a later one passed and its table showed a batch effect near zero (SCR2/reviews/W3C-4.md B1).
        // sva keeps the batch in both of its models and runs (RNASEQ-EXPORT-COMBAT-SINGLETON-BATCH).
        if step == .combatSeq, let tested = settings.contrasts.first(where: { $0.factor == batch }) {
            throw RNASeqExportRefusal(
                "combat-seq cannot run with the contrast \(tested.factor):\(tested.numerator):\(tested.denominator), which tests the batch column \(batch). "
                    + "ComBat-seq takes the batch's difference out of the counts before the contrasts test them, "
                    + "so a contrast on the batch column has no batch difference left to test. "
                    + "Leave that contrast out, or leave out --batch and --batch-correction to test \(batch) with \(batch) in --design.")
        }
        let model = "~ \(batch) + \(settings.design.joined(separator: " + "))"
        let batchLevels = Array(Set(batches)).sorted()
        guard batchLevels.count > 1 else {
            throw RNASeqExportRefusal("The batch column \(batch) holds one value for every sample, so there is no batch to correct. Pass --batch-correction none.")
        }
        for factor in settings.design where factor != batch {
            let levels = samples.values(of: factor) ?? []
            var findings: [String] = []
            for level in batchLevels {
                let inside = Array(Set(zip(batches, levels).filter { $0.0 == level }.map(\.1))).sorted()
                let whole = inside.filter { member in zip(batches, levels).filter { $0.1 == member }.allSatisfy { $0.0 == level } }
                if inside.count == 1 {
                    findings.append("The batch \(level) holds only samples of the level \(inside[0]) of \(factor)")
                } else if whole == inside {
                    findings.append("The batch \(level) holds exactly the levels \(RNASeqExportWords.list(inside)) of \(factor) and every sample of them")
                }
            }
            // A batch nested in one level that also sits in another batch keeps full rank, so the reason follows the rank.
            let deficient = rank(columns: [batches, levels]) < dummyCount([batches, levels])
            // With the batch out of the model a comparison holds the batch's difference too, so the words never say to turn the
            // step off and stop there. A lost rank leaves no model that separates them, and a full rank lets the model hold the batch.
            if !findings.isEmpty {
                // The fallback fits ~ batch + design with no step, so it is offered only when that model keeps full rank (Codex R3-4).
                let joint = [batches] + settings.design.filter { $0 != batch }.map { samples.values(of: $0) ?? [] }
                let fallback = rank(columns: joint) < dummyCount(joint)
                    ? "Use a batch that crosses the levels of \(factor). The model \(model) loses full rank, so leave the batch or one design term out of it."
                    : "Use a batch that crosses the levels of \(factor), or leave out --batch and --batch-correction and add --design \(batch), so the model holds the batch."
                let reason = deficient
                    ? "So \(model) loses full rank, and the batch cannot be told apart from those levels of \(factor). Use a batch that crosses the levels of \(factor)."
                    : "So the batch and \(factor) overlap in part. A model that holds both still tells their effects apart, with less precision, but a batch step would remove part of the difference you test. "
                        + fallback
                throw RNASeqExportRefusal(
                    "\(step.rawValue) cannot run on the batch column \(batch) with the design \(model). \(findings.joined(separator: ". ")). " + reason)
            }
            if deficient {
                throw RNASeqExportRefusal(
                    "\(step.rawValue) cannot run on the batch column \(batch) with the design \(model), because \(model) loses full rank. "
                        + "The batch and \(factor) overlap so that no model can separate them. Use a batch that crosses the levels of \(factor).")
            }
        }
        // The per-term check above cannot see a batch that the design terms take up together. Both scripts run this test too
        // (`check_batch_overlap`, the joint rank): the design alone has a fit, and the batch with every design term loses rank.
        var seen = Set<String>()
        let others = settings.design.filter { $0 != batch && seen.insert($0).inserted }
        let design = others.map { samples.values(of: $0) ?? [] }
        if !others.isEmpty, rank(columns: design) == dummyCount(design), rank(columns: [batches] + design) < dummyCount([batches] + design) {
            throw RNASeqExportRefusal(
                "\(step.rawValue) cannot run on the batch column \(batch) with the design ~ \(([batch] + others).joined(separator: " + ")). "
                    + "Together the design terms take up a difference between the batches, so the contrasts cannot be separated from the batch. "
                    + "Use a batch that crosses the levels of the design.")
        }
    }

    /// The fewest animals each compared level may hold in a pseudobulk comparison. A test on single cells takes each cell for a
    /// replicate and gives false discoveries, so LGE counts the animals of a level and not its cells.
    public static let minimumAnimals = 3

    /// The animals rule of a pseudobulk export. Each contrast compares two levels of its own factor, and those are the levels counted,
    /// in contrast order, the two of one contrast in code-point order, each once. A level no contrast names is not counted for the
    /// minimum, since a thin third level does not make a contrast of two others false, but every level of a contrasted factor is
    /// checked for two columns of one animal, since every column enters the estimate of the noise. With no contrast every level of
    /// the last `--design` term is counted. A column with no animal is refused first, then each counted level with columns of fewer
    /// than `minimumAnimals` animals, and a named level that no column holds counts 0. Then a counted level in which one animal
    /// gives two or more columns is refused, since two columns of one animal are not two animals, and last any other level of a
    /// contrasted factor in which one animal does (`fitLevels`). With no design nothing is counted. `deseq2.R` and
    /// `edger-limma-dream.R` run the same rule in the same words before the fit.
    public static func checkAnimals(_ settings: RNASeqExportSettings, samples: RNASeqExportSampleTable) throws {
        guard let tested = settings.design.last else { return }
        let ids = samples.values(of: "sample_id") ?? samples.rows.map { $0.first ?? "" }
        let animals = (samples.values(of: "animal") ?? ids.map { _ in "" }).map { $0.trimmingCharacters(in: .whitespaces) }
        let missing = ids.indices.filter { animals[$0].isEmpty }.map { ids[$0] }
        if !missing.isEmpty {
            let shown = missing.count > 10 ? missing.prefix(10).joined(separator: ", ") + " and \(missing.count - 10) more" : RNASeqExportWords.list(missing)
            throw RNASeqExportRefusal(AnimalWords.fill(AnimalWords.none, [
                "columns": missing.count == 1 ? "column" : "columns", "ids": shown, "hold": missing.count == 1 ? "holds" : "hold", "sheet": "--sample-sheet",
            ]))
        }
        var found: [String] = []
        var twice: [String] = []
        for (factor, level) in comparedLevels(settings, tested: tested, samples: samples) {
            let levels = samples.values(of: factor) ?? []
            let names = Array(Set(zip(levels, animals).filter { $0.0 == level }.map(\.1))).sorted()
            // No script fits the animal, so two columns of one animal in a compared level would count as two animals.
            let inside = levels.indices.filter { levels[$0] == level }
            for name in names {
                let columns = inside.filter { animals[$0] == name }.map { ids[$0] }
                guard columns.count > 1 else { continue }
                twice.append(AnimalWords.fill(AnimalWords.gives, [
                    "animal": name, "count": "\(columns.count)", "columns": columns.joined(separator: ", "), "level": level, "factor": factor,
                ]))
            }
            guard names.count < minimumAnimals else { continue }
            found.append(AnimalWords.fill(AnimalWords.level, [
                "level": level, "factor": factor, "count": "\(names.count)", "animals": names.count == 1 ? "animal" : "animals",
                "names": names.joined(separator: ", "),
            ]))
        }
        if !found.isEmpty {
            throw RNASeqExportRefusal(AnimalWords.fill(AnimalWords.tooFew, ["min": "\(minimumAnimals)", "levels": found.joined(separator: ", and ")]))
        }
        if !twice.isEmpty {
            let shown = twice.prefix(10).joined(separator: ", and ") + (twice.count > 10 ? ", and \(twice.count - 10) more" : "")
            throw RNASeqExportRefusal(AnimalWords.fill(AnimalWords.twice, ["found": shown]))
        }
        try refuseRepeatsInOtherLevels(settings, tested: tested, ids: ids, animals: animals, samples: samples)
    }

    /// The columns a bulk export reads each sample's animal from, in order (RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN, ruling o182
    /// BIO-UNDER-RATED section 9). The rule reads `animal`, and when no sample names one there, the first of the others in which a
    /// sample names one. A name matches whole and in its case, as `RNASeqExportSheet.read` matches `animal`.
    public static let bulkAnimalColumns = ["animal", "donor", "subject", "individual"]

    /// The column the bulk animals rule reads, or nil when no sample names an animal in any of `bulkAnimalColumns`.
    public static func bulkAnimalColumn(_ samples: RNASeqExportSampleTable) -> String? {
        bulkAnimalColumns.first { name in
            samples.values(of: name)?.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } == true
        }
    }

    /// The animals rule of a bulk export (RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE, ruling RNX-adjudication): only the last steps of
    /// `checkAnimals`, which refuse a compared level, and then any other level of a contrasted factor, in which one animal gives two
    /// or more columns. The animal is read from `bulkAnimalColumn`, and when that is not `animal` the words start by naming the
    /// column and name it in the way on (RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN). A column with no animal is not counted, and there is
    /// no minimum. With `animal` or the column read a `--design` term the fit holds the animal, so nothing is refused.
    /// `deseq2.R` and `edger-limma-dream.R` run the same rule in the same words when a sample names an animal.
    public static func checkBulkAnimals(_ settings: RNASeqExportSettings, samples: RNASeqExportSampleTable) throws {
        guard let tested = settings.design.last, !settings.design.contains("animal"), let column = bulkAnimalColumn(samples),
              !settings.design.contains(column),
              let animals = samples.values(of: column)?.map({ $0.trimmingCharacters(in: .whitespaces) }) else { return }
        let from = column == "animal" ? "" : AnimalWords.fill(AnimalWords.readFrom, ["column": column]) + " "
        let ids = samples.values(of: "sample_id") ?? samples.rows.map { $0.first ?? "" }
        var twice: [String] = []
        for (factor, level) in comparedLevels(settings, tested: tested, samples: samples) {
            let levels = samples.values(of: factor) ?? []
            let inside = levels.indices.filter { levels[$0] == level && !animals[$0].isEmpty }
            for name in Set(inside.map { animals[$0] }).sorted() {
                let columns = inside.filter { animals[$0] == name }.map { ids[$0] }
                guard columns.count > 1 else { continue }
                twice.append(AnimalWords.fill(AnimalWords.gives, [
                    "animal": name, "count": "\(columns.count)", "columns": columns.joined(separator: ", "), "level": level, "factor": factor,
                ]))
            }
        }
        guard !twice.isEmpty else {
            return try refuseRepeatsInOtherLevels(settings, tested: tested, ids: ids, animals: animals, samples: samples, from: from)
        }
        let shown = twice.prefix(10).joined(separator: ", and ") + (twice.count > 10 ? ", and \(twice.count - 10) more" : "")
        throw RNASeqExportRefusal(from + AnimalWords.fill(AnimalWords.bulkTwice, ["found": shown, "column": column]))
    }

    /// The (factor, level) pairs the animals rule counts: the two levels of each contrast on its own factor, in contrast order and
    /// in code-point order within a contrast, each once, or with no contrast every level of the tested factor in code-point order.
    static func comparedLevels(_ settings: RNASeqExportSettings, tested: String, samples: RNASeqExportSampleTable) -> [(factor: String, level: String)] {
        guard !settings.contrasts.isEmpty else {
            return Array(Set(samples.values(of: tested) ?? [])).sorted().map { (factor: tested, level: $0) }
        }
        var pairs: [(factor: String, level: String)] = []
        for contrast in settings.contrasts {
            for level in [contrast.numerator, contrast.denominator].sorted()
            where !pairs.contains(where: { $0.factor == contrast.factor && $0.level == level }) {
                pairs.append((factor: contrast.factor, level: level))
            }
        }
        return pairs
    }

    /// The (factor, level) pairs that enter the fit of each contrast (RNASEQ-EXPORT-REPEATED-COLUMNS-UNCOMPARED-LEVEL): every
    /// level the columns hold of each contrast's factor, the factors in contrast order, each once, and the levels of one factor in
    /// code-point order. With no contrast these are `comparedLevels`.
    static func fitLevels(_ settings: RNASeqExportSettings, tested: String, samples: RNASeqExportSampleTable) -> [(factor: String, level: String)] {
        guard !settings.contrasts.isEmpty else { return comparedLevels(settings, tested: tested, samples: samples) }
        var pairs: [(factor: String, level: String)] = []
        for factor in settings.contrasts.map(\.factor) where !pairs.contains(where: { $0.factor == factor }) {
            pairs += Array(Set(samples.values(of: factor) ?? [])).sorted().map { (factor: factor, level: $0) }
        }
        return pairs
    }

    /// The last step of both animals rules: `fitLevels` less `comparedLevels`, each level in which one animal gives two or more
    /// columns, since every column of a contrasted factor enters the scripts' estimate of the noise. A blank animal is not counted.
    /// `from` goes before the words, the sentence that names the column a bulk rule read when that is not `animal`.
    private static func refuseRepeatsInOtherLevels(
        _ settings: RNASeqExportSettings, tested: String, ids: [String], animals: [String], samples: RNASeqExportSampleTable, from: String = ""
    ) throws {
        let compared = comparedLevels(settings, tested: tested, samples: samples)
        var twice: [String] = []
        for (factor, level) in fitLevels(settings, tested: tested, samples: samples)
        where !compared.contains(where: { $0.factor == factor && $0.level == level }) {
            let levels = samples.values(of: factor) ?? []
            let inside = levels.indices.filter { levels[$0] == level && !animals[$0].isEmpty }
            for name in Set(inside.map { animals[$0] }).sorted() {
                let columns = inside.filter { animals[$0] == name }.map { ids[$0] }
                guard columns.count > 1 else { continue }
                twice.append(AnimalWords.fill(AnimalWords.gives, [
                    "animal": name, "count": "\(columns.count)", "columns": columns.joined(separator: ", "), "level": level, "factor": factor,
                ]))
            }
        }
        guard !twice.isEmpty else { return }
        let shown = twice.prefix(10).joined(separator: ", and ") + (twice.count > 10 ? ", and \(twice.count - 10) more" : "")
        throw RNASeqExportRefusal(from + AnimalWords.fill(AnimalWords.twiceOther, ["found": shown]))
    }

    /// The words of the animals rule, one text for Swift and R. A field is written `{name}`. The scripts carry each text as an R
    /// `sprintf` format made by `rFormat`, so `deseq2.R` stops with the words of the refusal. Only the sheet differs, which is
    /// `--sample-sheet` here and `samples.tsv` in the script.
    enum AnimalWords {
        static let tooFew = "A pseudobulk comparison needs columns of at least {min} animals in each level it compares, "
            + "because tests on single cells give false discoveries, so LGE counts animals and not cells. "
            + "Here {levels}. Add animals so that each compared level holds {min} or more, or compare levels that already do."
        static let level = "the level {level} of {factor} holds columns of {count} {animals} ({names})"
        static let none = "The pseudobulk {columns} {ids} {hold} no animal. LGE counts animals and not cells in a pseudobulk comparison, "
            + "because tests on single cells give false discoveries, so each column needs its animal. "
            + "Give the animal of each column in the animal column of {sheet}."
        static let twice = "A pseudobulk comparison takes one column from each animal in each level it compares, "
            + "because two columns of one animal are not two animals and the scripts would report false genes. "
            + "Here {found}. Make a pseudobulk of one label at a time and export each, or compare levels that each animal gives one column, such as two labels."
        static let gives = "the animal {animal} gives {count} columns ({columns}) to the level {level} of {factor}"
        /// `{column}` is the column the bulk rule read the animal from, animal or the first of donor, subject and individual.
        static let bulkTwice = "With no {column} in the design, a comparison takes one column from each animal in each level it compares, "
            + "because two columns of one animal are not two animals and the scripts would report false genes. "
            + "Here {found}. Export a result that holds one tissue or time point at a time, "
            + "or add {column} to the design when you compare levels within each animal, such as two tissues."
        /// Put before the words of the bulk rule when it read the animal from a column other than animal.
        static let readFrom = "No sample names an animal in the animal column, so LGE takes each sample's animal from the {column} column."
        static let twiceOther = "Every level of the factor a comparison tests enters the scripts' estimate of the noise, compared or not, "
            + "so each animal may give only one column to each level. Two columns of one animal make the noise look smaller than it is, "
            + "and the scripts would report false genes. Here {found}. Export a result that holds one column of each animal in that "
            + "level, such as one tissue, time point or library at a time."

        /// Each `{field}` filled in one pass, so a value that holds braces is never read as a field.
        static func fill(_ text: String, _ fields: [String: String]) -> String {
            var out = ""
            var rest = Substring(text)
            while let open = rest.firstIndex(of: "{") {
                out += rest[..<open]
                let after = rest.index(after: open)
                if let close = rest[after...].firstIndex(of: "}"), let value = fields[String(rest[after..<close])] {
                    out += value
                    rest = rest[rest.index(after: close)...]
                } else {
                    out += "{"
                    rest = rest[after...]
                }
            }
            return out + rest
        }

        /// The text as an R `sprintf` format, each `{field}` as the positional `%n$s` of its place in `order`.
        static func rFormat(_ text: String, order: [String]) -> String {
            order.enumerated().reduce(text.replacingOccurrences(of: "%", with: "%%")) {
                $0.replacingOccurrences(of: "{\($1.element)}", with: "%\($1.offset + 1)$s")
            }
        }
    }

    /// R reads a column in a model formula only when its name holds letters, numbers, dots and underscores, starts with a letter or
    /// with a dot that no number follows, and is not a reserved word. `time point` is a parse error in `as.formula` and `cell-type`
    /// reads as a subtraction, so both scripts stopped on them in R's words.
    private static func requireRName(_ name: String, role: String, flag: String, step: RNASeqExportSettings.BatchCorrection) throws {
        // Both scripts read a column name in a formula only in the batch step. With no step they fit under internal names, so neither
        // stops on the name as written, and the words say that a batch step set later in either one would (RNASEQ-EXPORT-RESERVED-NAME-WORDS).
        let stops = step == .none
            ? "so a batch step set later in deseq2.R or in edger-limma-dream.R would stop on it"
            : "so the batch step of deseq2.R and of edger-limma-dream.R would stop on it"
        // A lone dot in a model formula stands for every other column, so the batch check that both scripts run before they rename
        // the columns would read the sheet's other columns in its place (RNASEQ-EXPORT-COMBAT-SINGLETON-BATCH).
        if name == "." {
            let misreads = step == .none
                ? "so a batch step set later in deseq2.R or in edger-limma-dream.R would read those columns in its place"
                : "so the batch step of deseq2.R and of edger-limma-dream.R would read those columns in its place"
            throw RNASeqExportRefusal(
                "The \(role) . is not a name that R can use in a model formula, because R reads a lone dot there as every other column "
                    + "of samples.tsv, \(misreads). Rename the column in the sample sheet, then pass the new name to \(flag).")
        }
        // A reserved word already holds only letters, so its words say that R keeps it.
        if reservedWords.contains(name) {
            throw RNASeqExportRefusal(
                "The \(role) \(name) is not a name that R can use in a model formula, because R keeps the word \(name) for itself, "
                    + "\(stops). Rename the column in the sample sheet, then pass the new name to \(flag).")
        }
        let afterDot = name.dropFirst().first
        let starts = name.first.map { $0.isLetter || ($0 == "." && afterDot?.isNumber != true) } ?? false
        guard starts, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" }) else {
            throw RNASeqExportRefusal(
                "The \(role) \(name) is not a name that R can use in a model formula, \(stops). "
                    + "Rename the column in the sample sheet so that it holds only letters, numbers, dots and underscores and starts with a letter, "
                    + "then pass the new name to \(flag).")
        }
    }

    /// The words R keeps for itself, which neither a column nor a level can be called as written.
    private static let reservedWords: Set<String> = [
        "if", "else", "repeat", "while", "function", "for", "in", "next", "break", "TRUE", "FALSE", "NULL", "Inf", "NaN", "NA",
        "NA_integer_", "NA_real_", "NA_complex_", "NA_character_",
    ]

    /// DESeq2 names the levels of a column by R's `make.names`, so two levels that it turns into one name, as CD4+ and CD4- (both
    /// CD4.) or if and if. (both if.), stopped deseq2.R in DESeq2's words (RNASEQ-EXPORT-LEVELS-MAKE-NAMES-CLASH). This is R's own
    /// rule in its order: an X in front when the level starts with neither a letter nor a dot, or with a dot and a digit, then a dot
    /// for each sign other than a letter, a digit, a dot or an underscore, then a dot after a reserved word.
    private static func requireDistinctRNames(_ term: String, levels: [String]) throws {
        var named: [String: String] = [:]
        for level in Array(Set(levels)).sorted() {
            let digitAfterDot = level.first == "." && level.dropFirst().first.map { $0.isASCII && $0.isNumber } == true
            let startsWell = level.first.map { $0.isLetter || $0 == "." } ?? false
            var name = String(((startsWell && !digitAfterDot) ? level : "X" + level).map {
                $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" ? $0 : "."
            })
            if reservedWords.contains(name) { name += "." }
            if let other = named[name] {
                throw RNASeqExportRefusal(
                    "The design column \(term) holds the levels \(other) and \(level), which R turns into one name, \(name), when it names "
                        + "the levels, so deseq2.R would stop on them. Rename one level in the sample sheet, then run the export again.")
            }
            named[name] = level
        }
    }

    /// A contrast tests a column the design names, between two levels that column holds, and a result file is named from its levels,
    /// so a level that holds a slash cannot be written. Each of these stopped the scripts in R, after the folder was written.
    private static func checkContrasts(_ settings: RNASeqExportSettings, samples: RNASeqExportSampleTable) throws {
        for contrast in settings.contrasts {
            let spelled = "\(contrast.factor):\(contrast.numerator):\(contrast.denominator)"
            guard settings.design.contains(contrast.factor), let values = samples.values(of: contrast.factor) else {
                let held = settings.design.isEmpty ? "--design names no column." : "--design names \(RNASeqExportWords.list(settings.design))."
                throw RNASeqExportRefusal(
                    "The contrast \(spelled) tests the column \(contrast.factor), which --design does not name. \(held) "
                        + "Add --design \(contrast.factor), or test a column that --design names.")
            }
            // group:TB:TB tests no difference, and the scripts stopped on it in R after the folder was written.
            guard contrast.numerator != contrast.denominator else {
                throw RNASeqExportRefusal(
                    "The contrast \(spelled) compares the level \(contrast.numerator) of \(contrast.factor) with itself, so it tests no difference. "
                        + "Name two different levels of \(contrast.factor) in --contrast.")
            }
            let levels = Array(Set(values)).sorted()
            for level in [contrast.numerator, contrast.denominator] {
                guard levels.contains(level) else {
                    throw RNASeqExportRefusal(
                        "The contrast \(spelled) compares the level \(level) of \(contrast.factor), and no sample holds that level. "
                            + "The column \(contrast.factor) holds the levels \(RNASeqExportWords.list(levels)). Correct the level in --contrast.")
                }
                if level.contains("/") {
                    throw RNASeqExportRefusal(
                        "The contrast \(spelled) compares the level \(level) of \(contrast.factor), and the result of a contrast is written to "
                            + "a file named from its levels, so a level cannot hold a slash. Rename the level in the sample sheet, then use the new name in --contrast.")
                }
            }
        }
        // Each contrast writes its tables to files named factor_numerator_denominator, so two different contrasts must not share a
        // name, as condition:a_b:c and condition:a:b_c would (Codex R3-5). The same contrast twice writes the same table twice.
        // A Mac disk takes names that differ only in case for one name, so the names are compared in lower case, as the scripts do.
        var written: [String: (spelled: String, name: String)] = [:]
        for contrast in settings.contrasts {
            let spelled = "\(contrast.factor):\(contrast.numerator):\(contrast.denominator)"
            let name = "\(contrast.factor)_\(contrast.numerator)_\(contrast.denominator)"
            if let other = written[name.lowercased()], other.spelled != spelled {
                let named = other.name == name ? name : "\(other.name) and \(name), which a Mac disk takes for one name"
                throw RNASeqExportRefusal(
                    "The contrasts \(other.spelled) and \(spelled) both write their results to files named \(named), so one would overwrite the other. "
                        + "Rename one of the levels in the sample sheet, then use the new name in --contrast.")
            }
            written[name.lowercased()] = written[name.lowercased()] ?? (spelled, name)
        }
    }

    private static func dummyCount(_ factors: [[String]]) -> Int { 1 + factors.reduce(0) { $0 + Set($1).count - 1 } }

    /// The rank of the model matrix of an intercept and the treatment dummies of each factor, by elimination.
    private static func rank(columns factors: [[String]]) -> Int {
        let rows = factors[0].count
        var columns: [[Double]] = [Array(repeating: 1, count: rows)]
        for factor in factors {
            for level in Array(Set(factor)).sorted().dropFirst() { columns.append(factor.map { $0 == level ? 1 : 0 }) }
        }
        var rank = 0
        for column in columns.indices {
            guard let pivot = (rank..<rows).max(by: { abs(columns[column][$0]) < abs(columns[column][$1]) }), abs(columns[column][pivot]) > 1e-9 else { continue }
            for other in columns.indices { columns[other].swapAt(rank, pivot) }
            for next in (column + 1)..<max(column + 1, columns.count) {
                let factor = columns[next][rank] / columns[column][rank]
                for row in rank..<rows { columns[next][row] -= factor * columns[column][row] }
            }
            rank += 1
        }
        return rank
    }
}
