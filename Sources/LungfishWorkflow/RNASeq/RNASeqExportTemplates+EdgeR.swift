// RNASeqExportTemplates+EdgeR.swift - The edgeR, limma voom and dream template (Phase 5.1 lane RS-HANDOFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Library sizes and normalisation factors come from host rows only, and the not-host rows stay in the table and in the
// results. The dream part runs only when `variancePartition` is installed and otherwise stops in words, after edgeR and limma
// have written their results. The design check runs again before the batch step, as in `deseq2.R`.

import Foundation

extension RNASeqExportTemplates {
    public static func edgerLimmaDream(_ s: RNASeqExportSettings, minimumAnimals: Int? = nil, bulkAnimals: Bool = false) -> String {
        // Every export holds the batch block and runs it only when batch_step is not none, as in deseq2.R.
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
            counts <- with_treatment(ComBat_seq(counts, batch = coldata[[batch_column]], group = coldata[[tested]],
                                                covar_mod = if (length(others) > 0) coldata[, others, drop = FALSE] else NULL))
            # The adjusted counts keep no trace of the batch taken out, so the batch stays in the model and the p-values allow for it.
            # They can still run a little low. The batch in design_terms with batch_step "none" is the stricter fit.
            model_terms <- c(batch_column, design_terms)
          } else {
            # sva: surrogate variables with the design as the full model and the batch as the null model.
            norm <- cpm(counts[host, , drop = FALSE], log = FALSE)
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
        # edger-limma-dream.R - written by lungfish-cli rnaseq export. Run it in this folder with Rscript --vanilla edger-limma-dream.R
        # Needs edgeR and limma, sva for a batch step, and variancePartition for the dream part.
        suppressPackageStartupMessages({ library(edgeR); library(limma) })
        \(settingsBlock(s, minimumAnimals: minimumAnimals))
        random_terms <- character()   # columns of samples.tsv that dream fits as random intercepts. It does not let two columns of one animal in one compared level count as one animal
        \(readBlock)
        \(animalsCheck(minimumAnimals, bulkAnimals: bulkAnimals))model_terms <- design_terms
        \(batch)\(internalBlock)dir.create("edger-limma-dream-results", showWarnings = FALSE)
        y <- DGEList(counts)
        # Library sizes and normalisation factors come from the host rows only, and every row stays in the table.
        host_y <- calcNormFactors(DGEList(counts[host, , drop = FALSE]))
        y$samples$lib.size <- host_y$samples$lib.size
        y$samples$norm.factors <- host_y$samples$norm.factors
        # The filter keeps a gene expressed in the smallest group a contrast compares. Each contrasted factor is the group in turn and
        # a gene kept on any is kept, so a cell where two factors meet in one sample does not set the bar.
        keep <- Reduce("|", lapply(unique(vapply(contrasts, function(cn) cn[1], "")), function(f) filterByExpr(y, group = coldata[[f]]))) | !host
        cat(sprintf("filterByExpr removed %d of %d genes, so %d are tested\\n", sum(!keep), length(keep), sum(keep)))
        design_formula <- as.formula(paste("~", paste(unique(model_terms), collapse = " + ")))
        report <- function(table, name, p, lfc) {
          deg <- !is.na(table[[p]]) & table[[p]] < padj_cutoff
          if (!is.null(lfc_bar)) deg <- deg & abs(table[[lfc]]) >= lfc_bar
          table$deg <- deg
          write.table(table, sprintf("edger-limma-dream-results/%s.tsv", name), sep = "\\t", quote = FALSE, row.names = FALSE)
          cat(sprintf("%s: %d genes pass %s < %s%s, %d up and %d down\\n", name, sum(deg), p, padj_cutoff, if (is.null(lfc_bar)) "" else paste0(" and |log2 fold change| >= ", lfc_bar), sum(deg & table[[lfc]] > 0), sum(deg & table[[lfc]] < 0)))
        }
        for (cn in contrasts) {
          cd <- coldata
          cd[[cn[1]]] <- relevel(factor(cd[[cn[1]]]), ref = cn[3])
          contrasts(cd[[cn[1]]]) <- contr.treatment(levels(cd[[cn[1]]]))   # whatever the R session sets, a column is its level against the reference
          design <- with_treatment(model.matrix(design_formula, cd))
          # The tested column by its term and level, as the design check takes it, so a name two columns share cannot pick the wrong one.
          coef <- contrast_column(design, unique(model_terms), cn, cd)
          name <- label(cn)
          if (is.na(coef)) stop(name, ": the model has no column for the level ", cn[2], " of ", names(internal)[match(cn[1], internal)], ". Each contrast names a column of design_terms and two levels it holds.", call. = FALSE)
          yk <- y[keep, , keep.lib.sizes = TRUE]
          yk <- estimateDisp(yk, design)
          qlf <- glmQLFTest(glmQLFit(yk, design), coef = coef)
          tt <- topTags(qlf, n = Inf, sort.by = "none")$table
          report(data.frame(gene_id = rownames(tt), tt, not_host = !host[keep], check.names = FALSE), paste0("edger_", name), "FDR", "logFC")
          v <- voom(yk, design)
          tv <- topTable(eBayes(lmFit(v, design)), coef = coef, number = Inf, sort.by = "none")
          report(data.frame(gene_id = rownames(tv), tv, not_host = !host[keep], check.names = FALSE), paste0("limma_voom_", name), "adj.P.Val", "logFC")
        }
        if (!requireNamespace("variancePartition", quietly = TRUE)) {
          stop("variancePartition is not installed, so the dream part cannot run. The edgeR and limma results are in edger-limma-dream-results. ",
               "Install variancePartition from Bioconductor and run this script again.", call. = FALSE)
        }
        suppressPackageStartupMessages(library(variancePartition))
        # paste0 of a zero-length vector gives "(1|)", so the random part is built only when random_terms names a column.
        random_part <- if (length(random_terms) > 0) paste0("(1|", random_terms, ")") else character()
        dream_formula <- as.formula(paste("~", paste(c(unique(model_terms), random_part), collapse = " + ")))
        for (cn in contrasts) {
          cd <- coldata
          cd[[cn[1]]] <- relevel(factor(cd[[cn[1]]]), ref = cn[3])
          contrasts(cd[[cn[1]]]) <- contr.treatment(levels(cd[[cn[1]]]))   # whatever the R session sets, a column is its level against the reference
          yk <- y[keep, , keep.lib.sizes = TRUE]
          vobj <- with_treatment(voomWithDreamWeights(yk, dream_formula, cd))
          fit <- eBayes(with_treatment(dream(vobj, dream_formula, cd)))
          # dream's fixed effects are the columns of design_formula, so it tests the column that edgeR and limma tested.
          coef <- contrast_column(with_treatment(model.matrix(design_formula, cd)), unique(model_terms), cn, cd)
          td <- topTable(fit, coef = coef, number = Inf, sort.by = "none")
          report(data.frame(gene_id = rownames(td), td, not_host = rownames(td) %in% not_host, check.names = FALSE), paste0("dream_", label(cn)), "adj.P.Val", "logFC")
        }

        """
    }
}
