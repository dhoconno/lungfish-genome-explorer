// RNASeqExportTemplates.swift - The DESeq2 template and the blocks both templates share (Phase 5.1 lane RS-HANDOFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The templates are text the export writes, not a resource. `deseq2.R` sets `alpha` in `results()` to the cutoff the person
// picks (`SCR/rulings/ADJ-BULK.md:82-85`), applies a bar to the MLE log2 fold change with padj beside it and reports a shrunken
// value only beside it (`ADJ-TAIL.md:11`), takes size factors from host rows only and keeps the not-host rows in the table.

import Foundation

public enum RNASeqExportTemplates {
    static func rString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// `minimumAnimals` is set for a pseudobulk export only, so the settings of a bulk export stay as they were.
    static func settingsBlock(_ s: RNASeqExportSettings, minimumAnimals: Int? = nil) -> String {
        let terms = s.design.map(rString).joined(separator: ", ")
        let contrasts = s.contrasts.map { "c(\(rString($0.factor)), \(rString($0.numerator)), \(rString($0.denominator)))" }.joined(separator: ", ")
        let animals = minimumAnimals.map { "min_animals <- \($0)   # fewest animals in each level a contrast compares, the rule of a pseudobulk comparison\n" } ?? ""
        return #"""
        # ---- Settings written by the export. Edit them here and run the script again. ----
        padj_cutoff <- \#(s.padjCutoff)   # the adjusted p-value cutoff you picked
        lfc_bar <- \#(s.lfcBar.map { "\($0)" } ?? "NULL")   # a bar on the MLE log2 fold change, NULL for none
        design_terms <- c(\#(terms))   # columns of samples.tsv in the model. Each contrast below names the factor it tests
        contrasts <- list(\#(contrasts))   # factor, numerator level, denominator level
        batch_column <- \#(s.batch.map(rString) ?? "NULL")
        batch_step <- "\#(s.batchCorrection.rawValue)"   # none, combat-seq or sva
        \#(animals)# ---- End of settings ----
        """#
    }

    /// Reads the folder's own files. The first column of counts.tsv and genes.tsv is the gene id.
    static let readBlock = #"""
    if (length(design_terms) == 0 || length(contrasts) == 0) {
      stop("This export was made without --design and --contrast. Run lungfish-cli rnaseq export again with them, or fill in the settings above.", call. = FALSE)
    }
    # Each contrast writes its tables to files named factor_numerator_denominator, so two contrasts must not share a name. A Mac disk
    # takes names that differ only in case for one name, so the names are compared in lower case, as the export does.
    contrast_spelled <- vapply(contrasts, paste, "", collapse = ":")
    contrast_files <- vapply(contrasts, paste, "", collapse = "_")
    contrast_same <- which(duplicated(tolower(contrast_files)) & !duplicated(contrast_spelled))
    if (length(contrast_same) > 0) {
      contrast_first <- match(tolower(contrast_files[contrast_same[1]]), tolower(contrast_files))
      contrast_named <- if (contrast_files[contrast_first] == contrast_files[contrast_same[1]]) contrast_files[contrast_first] else paste0(contrast_files[contrast_first], " and ", contrast_files[contrast_same[1]], ", which a Mac disk takes for one name")
      stop("The contrasts ", contrast_spelled[contrast_first], " and ", contrast_spelled[contrast_same[1]], " both write their results to files named ", contrast_named,
           ", so one would overwrite the other. Rename one of the levels in samples.tsv and in the contrasts above.", call. = FALSE)
    }
    # The gene id is read as written, so ids such as 007 match genes.tsv. R guesses the type of the count columns as before.
    # The export writes names raw, so no character quotes a field, and a " in a name is part of it. A cell NA is the name NA, as
    # the export's checks count it, and only an empty cell is a missing value.
    counts_header <- strsplit(readLines("counts.tsv", n = 1), "\t", fixed = TRUE)[[1]]
    counts  <- as.matrix(read.delim("counts.tsv", row.names = 1, check.names = FALSE, quote = "", na.strings = "", colClasses = c("character", rep(NA, length(counts_header) - 1))))
    genes   <- read.delim("genes.tsv", row.names = 1, check.names = FALSE, quote = "", na.strings = "", colClasses = "character")
    coldata <- read.delim("samples.tsv", check.names = FALSE, quote = "", na.strings = "", colClasses = "character")
    rownames(coldata) <- coldata$sample_id
    stopifnot(setequal(colnames(counts), rownames(coldata)))
    coldata <- coldata[colnames(counts), , drop = FALSE]
    for (term in unique(c(design_terms, batch_column))) coldata[[term]] <- factor(coldata[[term]])
    # Size factors and normalisation factors come from host rows only. Not-host rows stay in the table and in the results.
    not_host <- rownames(genes)[tolower(genes$not_host) %in% "true"]
    host <- !(rownames(counts) %in% not_host)
    """#

    /// The check both templates run before a batch step, as the export ran it in Swift.
    static let checkBlock = #"""
    check_batch_design <- function(coldata, design_terms, batch_column, step) {
      if (is.null(batch_column)) stop(step, " needs batch_column, the column of samples.tsv that names each sample's batch. Set it in the settings above.", call. = FALSE)
      batch <- as.character(coldata[[batch_column]])
      if (anyNA(batch) || any(batch == "") || length(unique(batch)) < 2) {
        stop(step, " needs a batch column with two or more batches and no empty cell, and ", batch_column, " has not.", call. = FALSE)
      }
      for (term in setdiff(design_terms, batch_column)) {
        level <- as.character(coldata[[term]])
        found <- character()
        for (b in sort(unique(batch))) {
          inside <- sort(unique(level[batch == b]))
          whole <- inside[vapply(inside, function(l) all(batch[level == l] == b), logical(1))]
          if (length(inside) == 1) found <- c(found, sprintf("The batch %s holds only samples of the level %s of %s", b, inside, term))
          else if (identical(whole, inside)) found <- c(found, sprintf("The batch %s holds exactly the levels %s of %s and every sample of them", b, paste(inside, collapse = ", "), term))
        }
        mm <- with_treatment(model.matrix(~ b + f, data.frame(b = factor(batch), f = factor(level))))
        # A batch nested in one level that also sits in another batch keeps full rank, so the reason follows the rank.
        deficient <- qr(mm)$rank < ncol(mm)
        if (!length(found) && deficient) found <- sprintf("The batch and %s overlap so that no model can separate them", term)
        if (length(found)) {
          # With the batch out of the model a comparison holds the batch's difference too, so the words never say to turn the step
          # off and stop there. A lost rank leaves no model that separates them, and a full rank lets the model hold the batch.
          reason <- if (deficient) {
            paste0("So the model loses full rank, and the batch cannot be told apart from those levels of ", term, ". Use a batch that crosses the levels of ", term, ".")
          } else {
            joint <- with_treatment(model.matrix(as.formula(paste("~", paste(c(batch_column, design_terms), collapse = " + "))), coldata))
            paste0("So the batch and ", term, " overlap in part. A model that holds both still tells their effects apart, with less precision, but a batch step would remove part of the difference you test. ",
                   if (qr(joint)$rank < ncol(joint)) paste0("Use a batch that crosses the levels of ", term, ". The model ~ ", batch_column, " + ", paste(design_terms, collapse = " + "), " loses full rank, so leave the batch or one design term out of it.")
                   else paste0("Use a batch that crosses the levels of ", term, ", or set batch_step to \"none\" and add ", batch_column, " to design_terms, so the model holds the batch."))
          }
          stop(step, " cannot run on the batch column ", batch_column, " with the design ~ ", batch_column, " + ", paste(design_terms, collapse = " + "), ". ",
               paste(found, collapse = ". "), ". ", reason, call. = FALSE)
        }
      }
    }
    """#

    /// The overlap check of `SCR2/rulings/RNASEQ-S1.md` Q2, written after `checkBlock` and run after `check_batch_design`. It stops
    /// when the batch and all design terms lose rank together, which the per-term check cannot see, and prints a message for each
    /// contrast whose comparison the batch in the model costs a third or more of its precision. `contrast_column` comes first, since
    /// the check and every fit of `edger-limma-dream.R` take the tested column from it.
    static let overlapBlock = #"""
    # Treatment coding for one call whatever the R session sets, so each factor's columns are its levels against the reference and
    # the model holds the columns the export means. dream drops the coding set on a factor, so its calls run through it too.
    with_treatment <- function(expr) { old <- options(contrasts = c("contr.treatment", "contr.poly")); on.exit(options(old)); expr }
    # The column of the model matrix x of the terms model that the contrast cn tests, taken by its term and level and not by its
    # name, since names can collide: a at the level bc and ab at the level c both make abc. cd holds cn's factor with cn[3] as
    # its reference level. The check below and every fit take the column from here. NA when x has no such column.
    contrast_column <- function(x, model, cn, cd) which(attr(x, "assign") == match(cn[1], model))[match(cn[2], levels(cd[[cn[1]]])[-1])]
    # How much the batch in the model costs each contrast: the variance of its estimate with the batch over that without.
    check_batch_overlap <- function(coldata, design_terms, batch_column, contrasts, step) {
      terms <- unique(c(batch_column, design_terms))
      others <- setdiff(design_terms, batch_column)
      if (length(others) == 0) return(invisible(NULL))   # no design term but the batch, so there is nothing to compare
      matrix_of <- function(model, data) with_treatment(model.matrix(as.formula(paste("~", paste(model, collapse = " + "))), data))
      # A QR of the model matrix with each column scaled to length 1, so the rank and the variance hold in any units.
      scaled_qr <- function(x) {
        norms <- sqrt(colSums(x^2))
        norms[norms == 0] <- 1
        list(qr = qr(sweep(x, 2, norms, "/")), norms = norms)
      }
      alone <- matrix_of(others, coldata)
      if (scaled_qr(alone)$qr$rank < ncol(alone)) return(invisible(NULL))   # the design alone has no fit, and DESeq2 and edgeR say so
      joint <- matrix_of(terms, coldata)
      if (scaled_qr(joint)$qr$rank < ncol(joint)) {
        if (step == "none") return(invisible(NULL))   # the batch is a design term here, so this is the design that has no fit
        stop(step, " cannot run on the batch column ", batch_column, " with the design ~ ", paste(terms, collapse = " + "), ". ",
             "Together the design terms take up a difference between the batches, so the contrasts cannot be separated from the batch. ",
             "Use a batch that crosses the levels of the design.", call. = FALSE)
      }
      # c' (X'X)^-1 c, the variance of a contrast's estimate over the residual variance. The contrast vector c picks the
      # contrast's column.
      variance <- function(model, cn, cd) {
        x <- matrix_of(model, cd)
        column <- contrast_column(x, model, cn, cd)
        s <- scaled_qr(x)
        if (is.na(column) || s$qr$rank < ncol(x)) stop("the model has no full-rank column for the level ", cn[2], call. = FALSE)
        contrast <- numeric(ncol(x))
        contrast[column] <- 1 / s$norms[column]
        sum(backsolve(qr.R(s$qr), contrast[s$qr$pivot], transpose = TRUE)^2)
      }
      for (cn in contrasts) {
        # A check of the design only, so a failure here, in setting the contrast's levels too, prints a note and the fit goes on.
        tryCatch({
          cd <- coldata
          cd[[cn[1]]] <- relevel(factor(cd[[cn[1]]]), ref = cn[3])
          contrasts(cd[[cn[1]]]) <- contr.treatment(levels(cd[[cn[1]]]))   # whatever the R session sets, a column is its level against the reference
          cost <- variance(terms, cn, cd) / variance(others, cn, cd)
          if (cost >= 1.5 - 1e-9) {   # the batch takes a third or more of the precision, with room for rounding at the bar
            held <- table(cd[[batch_column]], cd[[cn[1]]])[, c(cn[2], cn[3]), drop = FALSE]
            parts <- sprintf("the batch %s holds %d %s and %d %s", rownames(held), held[, 1], cn[2], held[, 2], cn[3])
            where <- if (length(parts) > 1) paste0(paste(parts[-length(parts)], collapse = ", "), ", and ", parts[length(parts)]) else parts
            message(sprintf("%s: the batch column %s overlaps %s, since %s. As a check of the design alone, with the batch in the model this comparison keeps %.0f%% of the inverse-variance precision it has without the batch, under a linear model with one residual variance.",
                            paste(cn, collapse = "_"), batch_column, cn[1], where, 100 / cost))
          }
        }, error = function(e) message(sprintf("%s: the precision check of the design could not run (%s), so the fit goes on without it.",
                                               paste(cn, collapse = "_"), conditionMessage(e))))
      }
    }
    """#

    /// The line both scripts run before they read batch_step. The batch block takes any value but none and combat-seq for sva, so
    /// an edit to a value the export never writes, such as combat, stops here (RNASEQ-EXPORT-BATCH-STEP-TYPO-RUNS-SVA).
    static let unknownBatchStepStop = #"""
    if (!batch_step %in% c("none", "combat-seq", "sva")) stop(sprintf("batch_step is \"%s\", which this script does not know. Use \"none\", \"combat-seq\" or \"sva\".", batch_step), call. = FALSE)
    """#

    /// The end of the batch branch of both scripts. The export sets batch_column only with a batch step, so batch_column set with
    /// batch_step "none" and the batch out of design_terms comes from an edit, and the scripts stop on it as the export refuses it.
    static let unusedBatchStop = #"""
    } else if (!is.null(batch_column)) {
      stop("batch_column names ", batch_column, ", the column a batch step corrects, and batch_step is \"none\", so no step runs and the model leaves ",
           batch_column, " out. Set batch_step to \"combat-seq\" or \"sva\", or add ", batch_column, " to design_terms so the model holds the batch. ",
           "Then run this script again.", call. = FALSE)
    }
    """#

    /// The internal names of the model (lane R3, Codex R3-4), written after the batch block and before any fit in both scripts.
    /// DESeq2 and dream go by column names, and a factor name and a level can run together into another's column name.
    static let internalBlock = #"""
    # The model takes internal names F1_, F2_ and so on, since a factor name and a level can run together into another's column
    # name: a at the level bc and ab at the level c both make abc, and DESeq2 and dream go by names. Each name ends at its
    # underscore, so no two columns can meet. The results and their files keep the names of samples.tsv.
    model_labels <- unique(model_terms)
    coldata <- coldata[, unique(c(model_labels, if (exists("random_terms")) random_terms)), drop = FALSE]
    kept_names <- setdiff(names(coldata), model_labels)   # a kept column the block does not rename, such as a random term, keeps its name
    internal <- setNames(setdiff(paste0("F", seq_len(length(model_labels) + length(kept_names)), "_"), kept_names)[seq_along(model_labels)], model_labels)
    names(coldata)[match(model_labels, names(coldata))] <- internal
    model_terms <- unname(internal[model_terms])
    contrasts <- lapply(contrasts, function(cn) c(internal[[cn[1]]], cn[2], cn[3]))
    label <- function(cn) paste(c(names(internal)[match(cn[1], internal)], cn[2], cn[3]), collapse = "_")

    """#

    /// The last step of both animals rules in R, `RNASeqExportDesignCheck.fitLevels` less the levels checked before it: one animal
    /// may give one column to each level of a contrasted factor, compared or not. With no contrast it checks nothing more. With
    /// `named` the stop puts `animal_from` before its words, the sentence of the bulk rule that names the column it read.
    static func otherLevelsPass(named: Bool) -> String {
        typealias Words = RNASeqExportDesignCheck.AnimalWords
        let twiceOther = rString(Words.rFormat(Words.twiceOther, order: ["found"]))
        let gives = rString(Words.rFormat(Words.gives, order: ["animal", "count", "columns", "level", "factor"]))
        let (open, close) = named ? ("paste0(animal_from, ", ")") : ("", "")
        return #"""
              # Every level of a contrasted factor enters the estimate of the noise, compared or not, so each animal may give one column to each.
              other <- character()
              for (f in unique(vapply(contrasts, function(cn) cn[1], ""))) {
                held <- as.character(coldata[[f]])
                for (l in setdiff(sort(unique(held), method = "radix"), pair_level[pair_factor == f])) {
                  for (a in sort(unique(animal[which(held == l & animal != "")]), method = "radix")) {
                    cols <- rownames(coldata)[which(held == l & animal == a)]
                    if (length(cols) > 1) other <- c(other, sprintf(\#(gives), a, length(cols), paste(cols, collapse = ", "), l, f))
                  }
                }
              }
              n <- length(other)
              if (n > 0) {
                options(warning.length = 8170)
                stop(\#(open)sprintf(\#(twiceOther), paste0(paste(other[seq_len(min(n, 10))], collapse = ", and "), if (n > 10) paste0(", and ", n - 10, " more") else ""))\#(close), call. = FALSE)
              }
            """#
    }

    /// The animals rule of a pseudobulk export, in the words of `RNASeqExportDesignCheck.AnimalWords`, on the levels of
    /// `RNASeqExportDesignCheck.comparedLevels` and then on the other levels of `fitLevels` (`otherLevelsPass`). Both templates run
    /// it right after the files are read, so an export edited down to 2 animals in a compared level stops before anything is fitted.
    static var animalsBlock: String {
        typealias Words = RNASeqExportDesignCheck.AnimalWords
        let none = rString(Words.rFormat(Words.none, order: ["columns", "ids", "hold", "sheet"]))
        let level = rString(Words.rFormat(Words.level, order: ["level", "factor", "count", "animals", "names"]))
        let tooFew = rString(Words.rFormat(Words.tooFew, order: ["min", "levels"]))
        let twice = rString(Words.rFormat(Words.twice, order: ["found"]))
        let gives = rString(Words.rFormat(Words.gives, order: ["animal", "count", "columns", "level", "factor"]))
        return #"""
        check_animals <- function(coldata, design_terms, contrasts, min_animals) {
          options(warning.length = 8170)   # R cuts an error at 1000 characters, and each stop below can run past that
          if (length(design_terms) == 0) return(invisible(NULL))
          animal <-if ("animal" %in% colnames(coldata)) trimws(as.character(coldata[["animal"]])) else rep("", nrow(coldata))
          animal[is.na(animal)] <- ""
          missing <- rownames(coldata)[animal == ""]
          n <- length(missing)
          if (n > 0) {
            shown <- if (n > 10) paste0(paste(missing[1:10], collapse = ", "), " and ", n - 10, " more")
                     else if (n == 1) missing
                     else paste0(paste(missing[-n], collapse = ", "), " and ", missing[n])
            stop(sprintf(\#(none), if (n == 1) "column" else "columns", shown, if (n == 1) "holds" else "hold", "samples.tsv"), call. = FALSE)
          }
          # Each contrast compares two levels of its own factor, counted in contrast order, the two in code-point order, each once.
          # A level no contrast names is not counted for the minimum. With no contrast every level of the last design term is counted.
          if (length(contrasts) > 0) {
            pair_factor <- unlist(lapply(contrasts, function(cn) rep(cn[1], 2)))
            pair_level <- unlist(lapply(contrasts, function(cn) sort(cn[2:3], method = "radix")))
          } else {
            term <- design_terms[length(design_terms)]
            pair_level <- sort(unique(as.character(coldata[[term]])), method = "radix")
            pair_factor <- rep(term, length(pair_level))
          }
          found <- character()
          twice <- character()
          for (i in which(!duplicated(cbind(pair_factor, pair_level)))) {
            held <- as.character(coldata[[pair_factor[i]]])
            kept <- sort(unique(animal[which(held == pair_level[i])]), method = "radix")
            if (length(kept) < min_animals) {
              found <- c(found, sprintf(\#(level), pair_level[i], pair_factor[i], length(kept), if (length(kept) == 1) "animal" else "animals", paste(kept, collapse = ", ")))
            }
            # No fit holds the animal, so two columns of one animal in a compared level would count as two animals.
            for (a in kept) {
              cols <- rownames(coldata)[which(held == pair_level[i] & animal == a)]
              if (length(cols) > 1) twice <- c(twice, sprintf(\#(gives), a, length(cols), paste(cols, collapse = ", "), pair_level[i], pair_factor[i]))
            }
          }
          if (length(found) > 0) stop(sprintf(\#(tooFew), min_animals, paste(found, collapse = ", and ")), call. = FALSE)
          n <- length(twice)
          if (n > 0) {
            stop(sprintf(\#(twice), paste0(paste(twice[seq_len(min(n, 10))], collapse = ", and "), if (n > 10) paste0(", and ", n - 10, " more") else "")), call. = FALSE)
          }
        \#(otherLevelsPass(named: false))
        }
        """#
    }

    /// The animals rule of a bulk export, `RNASeqExportDesignCheck.checkBulkAnimals` in its words: one animal may give one column
    /// to each level of a contrasted factor, a column with no animal is not counted, and with `animal` in `design_terms` nothing is
    /// checked. The animal is read from the column `RNASeqExportDesignCheck.bulkAnimalColumn` reads, and the words name it
    /// when it is not `animal`, and with it in `design_terms` nothing is checked either (RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN).
    static var bulkAnimalsBlock: String {
        typealias Words = RNASeqExportDesignCheck.AnimalWords
        let twice = rString(Words.rFormat(Words.bulkTwice, order: ["found", "column"]))
        let readFrom = rString(Words.rFormat(Words.readFrom, order: ["column"]))
        let gives = rString(Words.rFormat(Words.gives, order: ["animal", "count", "columns", "level", "factor"]))
        let columns = RNASeqExportDesignCheck.bulkAnimalColumns.map(rString).joined(separator: ", ")
        return #"""
        check_bulk_animals <- function(coldata, design_terms, contrasts) {
          # The animal is read from animal, and when no sample names one there, from the first of the other columns in which one
          # does, in this order, as the export reads it. A name matches whole and in its case.
          animal_column <- NULL
          for (named in c(\#(columns))) {
            cells <- if (named %in% colnames(coldata)) trimws(as.character(coldata[[named]])) else character()
            if (any(!is.na(cells) & cells != "")) {
              animal_column <- named
              break
            }
          }
          # With the animal in the design the fit holds it, so two columns of one animal are not counted as two animals.
          if (length(design_terms) == 0 || "animal" %in% design_terms || is.null(animal_column) || animal_column %in% design_terms) return(invisible(NULL))
          animal <- trimws(as.character(coldata[[animal_column]]))
          animal[is.na(animal)] <- ""
          # The words of a column other than animal start by naming it.
          animal_from <- if (animal_column == "animal") "" else paste0(sprintf(\#(readFrom), animal_column), " ")
          if (length(contrasts) > 0) {
            pair_factor <- unlist(lapply(contrasts, function(cn) rep(cn[1], 2)))
            pair_level <- unlist(lapply(contrasts, function(cn) sort(cn[2:3], method = "radix")))
          } else {
            term <- design_terms[length(design_terms)]
            pair_level <- sort(unique(as.character(coldata[[term]])), method = "radix")
            pair_factor <- rep(term, length(pair_level))
          }
          twice <- character()
          for (i in which(!duplicated(cbind(pair_factor, pair_level)))) {
            held <- as.character(coldata[[pair_factor[i]]])
            for (a in sort(unique(animal[which(held == pair_level[i] & animal != "")]), method = "radix")) {
              cols <- rownames(coldata)[which(held == pair_level[i] & animal == a)]
              if (length(cols) > 1) twice <- c(twice, sprintf(\#(gives), a, length(cols), paste(cols, collapse = ", "), pair_level[i], pair_factor[i]))
            }
          }
          n <- length(twice)
          if (n > 0) {
            options(warning.length = 8170)   # R cuts an error at 1000 characters, and ten of these run past that
            stop(paste0(animal_from, sprintf(\#(twice), paste0(paste(twice[seq_len(min(n, 10))], collapse = ", and "), if (n > 10) paste0(", and ", n - 10, " more") else ""), animal_column)), call. = FALSE)
          }
        \#(otherLevelsPass(named: true))
        }
        """#
    }

    /// The block and the call an export puts after the files are read: the pseudobulk rule, the bulk rule when a bulk export's
    /// samples name an animal, and nothing for a bulk export that names none, whose scripts stay as they were.
    static func animalsCheck(_ minimumAnimals: Int?, bulkAnimals: Bool = false) -> String {
        if minimumAnimals != nil { return "\(animalsBlock)\ncheck_animals(coldata, design_terms, contrasts, min_animals)\n" }
        return bulkAnimals ? "\(bulkAnimalsBlock)\ncheck_bulk_animals(coldata, design_terms, contrasts)\n" : ""
    }

    public static func deseq2(_ s: RNASeqExportSettings, minimumAnimals: Int? = nil, bulkAnimals: Bool = false) -> String {
        // Every export holds the batch block and runs it only when batch_step is not none, so an edit of the setting does what it says.
        let batch = """
        \(checkBlock)
        \(overlapBlock)
        \(unknownBatchStepStop)
        if (batch_step != "none") {
          check_batch_design(coldata, design_terms, batch_column, batch_step)
          check_batch_overlap(coldata, design_terms, batch_column, contrasts, batch_step)
          suppressPackageStartupMessages(library(sva))
          if (batch_step == "combat-seq") {
            # ComBat-seq takes the batch out of the counts before any contrast tests them, so an edit that puts a contrast on the
            # batch stops here in the export's words (COMBAT-SEQ-BATCH-CONTRAST-PASSES, SCR2/rulings/CBC-SEVERITY.md item 3).
            on_batch <- which(vapply(contrasts, function(contrast) contrast[1], "") == batch_column)
            if (length(on_batch) > 0) {
              stop("combat-seq cannot run with the contrast ", paste(contrasts[[on_batch[1]]], collapse = ":"),
                   ", which tests the batch column ", batch_column, ". ",
                   "ComBat-seq takes the batch's difference out of the counts before the contrasts test them, ",
                   "so a contrast on the batch column has no batch difference left to test. ",
                   "Leave that contrast out of contrasts, or set batch_column to NULL and batch_step to \\"none\\" to test ",
                   batch_column, " with ", batch_column, " in design_terms.", call. = FALSE)
            }
            # ComBat-seq keeps every design term: the factor the first contrast tests as group, the other terms as covariates.
            tested <- contrasts[[1]][1]
            others <- setdiff(design_terms, c(tested, batch_column))
            counts <- round(with_treatment(ComBat_seq(counts, batch = coldata[[batch_column]], group = coldata[[tested]],
                                                      covar_mod = if (length(others) > 0) coldata[, others, drop = FALSE] else NULL)))
            storage.mode(counts) <- "integer"
            # The adjusted counts keep no trace of the batch taken out, so the batch stays in the model and the p-values allow for it.
            # They can still run a little low. The batch in design_terms with batch_step "none" is the stricter fit.
            model_terms <- c(batch_column, design_terms)
          } else {
            # sva: surrogate variables with the design as the full model and the batch as the null model.
            norm <- counts(estimateSizeFactors(with_treatment(DESeqDataSetFromMatrix(counts, coldata, ~ 1)), controlGenes = which(host)), normalized = TRUE)
            norm <- norm[host, , drop = FALSE]   # host rows only, as edger-limma-dream.R takes them, so not-host rows make no surrogate variable
            norm <- norm[rowMeans(norm) > 1, , drop = FALSE]
            mod  <- with_treatment(model.matrix(as.formula(paste("~", paste(c(batch_column, design_terms), collapse = " + "))), coldata))
            mod0 <- with_treatment(model.matrix(as.formula(paste("~", batch_column)), coldata))
            n_sv <- num.sv(norm, mod, method = "be", seed = 1)   # "be" permutes at random, so a seed fixes the count
            sv_terms <- character()   # only the columns this step adds, under names no column of samples.tsv holds
            if (n_sv > 0) {
              sv <- svaseq(norm, mod, mod0, n.sv = n_sv)$sv
              sv_terms <- make.unique(c(names(coldata), paste0("SV", seq_len(ncol(sv)))))[-seq_along(names(coldata))]
              for (i in seq_len(ncol(sv))) coldata[[sv_terms[i]]] <- sv[, i]
            } else {
              message("sva found no surrogate variables, so the model holds the batch and the design only.")
            }
            model_terms <- c(batch_column, sv_terms, design_terms)
          }
        } else if (!is.null(batch_column) && batch_column %in% design_terms) {
          # No batch step, and the batch is a design term of the raw-count fit: one batch is a constant and leaves the model, and
          # two or more get the same check of the design as a batch step.
          if (length(unique(as.character(coldata[[batch_column]]))) < 2) {
            model_terms <- setdiff(model_terms, batch_column)
          } else {
            check_batch_overlap(coldata, design_terms, batch_column, contrasts, batch_step)
          }
        \(unusedBatchStop)

        """
        return """
        # deseq2.R - written by lungfish-cli rnaseq export. Run it in this folder with Rscript --vanilla deseq2.R
        # Needs DESeq2, and sva for a batch step.
        suppressPackageStartupMessages(library(DESeq2))
        \(settingsBlock(s, minimumAnimals: minimumAnimals))
        \(readBlock)
        \(animalsCheck(minimumAnimals, bulkAnimals: bulkAnimals))model_terms <- design_terms
        # Estimated counts, such as salmon's NumReads, are fractional, so they are rounded to whole counts here, as DESeq2
        # needs, the same step as scripts/repro/rnaseq/gse162164/de.R. Reads, pairs and UMI counts are whole already.
        # TPM, CPM and FPKM are not counts, and DESeq2 on them gives false p-values.
        counts <- round(counts)
        storage.mode(counts) <- "integer"
        \(batch)\(internalBlock)dds <- with_treatment(DESeqDataSetFromMatrix(counts, coldata, as.formula(paste("~", paste(unique(model_terms), collapse = " + ")))))
        dds <- estimateSizeFactors(dds, controlGenes = which(host))
        dds <- with_treatment(DESeq(dds, quiet = TRUE))
        dir.create("deseq2-results", showWarnings = FALSE)
        write.table(data.frame(sample_id = colnames(dds), size_factor = sizeFactors(dds)), "deseq2-results/size_factors.tsv", sep = "\\t", quote = FALSE, row.names = FALSE)
        shrink_type <- if (requireNamespace("ashr", quietly = TRUE)) "ashr" else "normal"
        for (cn in contrasts) {
          res <- with_treatment(results(dds, contrast = cn, alpha = padj_cutoff))
          # A failed shrink keeps the table and says so, and the column shrink_type reads failed in place of the type that ran.
          shrunk <- tryCatch(with_treatment(lfcShrink(dds, contrast = cn, res = res, type = shrink_type, quiet = TRUE)), error = function(e) e)
          failed <- inherits(shrunk, "error")
          if (failed) message(sprintf("%s: lfcShrink with type %s failed (%s), so log2FoldChange_shrunk is NA and shrink_type reads failed in this table. The genes that pass do not depend on it.", label(cn), shrink_type, conditionMessage(shrunk)))
          table <- data.frame(gene_id = rownames(res), as.data.frame(res), check.names = FALSE)
          # The shrunken value sits beside the MLE value and never decides which genes pass.
          table$log2FoldChange_shrunk <- if (failed) NA_real_ else shrunk$log2FoldChange
          table$shrink_type <- if (failed) "failed" else shrink_type
          table$not_host <- !host
          deg <- !is.na(table$padj) & table$padj < padj_cutoff
          if (!is.null(lfc_bar)) deg <- deg & abs(table$log2FoldChange) >= lfc_bar
          table$deg <- deg
          name <- label(cn)
          write.table(table, sprintf("deseq2-results/%s.tsv", name), sep = "\\t", quote = FALSE, row.names = FALSE)
          cat(sprintf("%s: %d genes pass padj < %s%s, %d up and %d down, alpha %s, %d genes have an adjusted p-value and independent filtering left out %d more\\n", name, sum(deg), padj_cutoff,
                      if (is.null(lfc_bar)) "" else paste0(" and |log2 fold change| >= ", lfc_bar),
                      sum(deg & table$log2FoldChange > 0), sum(deg & table$log2FoldChange < 0), metadata(res)$alpha, sum(!is.na(table$padj)), sum(!is.na(table$pvalue) & is.na(table$padj))))
        }

        """
    }
}
