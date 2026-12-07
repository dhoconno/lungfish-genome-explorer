---
title: What Is MHC Genotyping
chapter_id: 09-genotyping/01-what-is-mhc-genotyping
audience: bench-scientist
prereqs: [01-foundations/02-sequencing-reads, 01-foundations/03-amplicon-vs-shotgun, 01-foundations/06-the-lungfish-project]
estimated_reading_min: 14
task: Understand the question an MHC genotyping run answers, tell an allele apart from a haplotype, and pick between the two genotyping workflows LGE offers.
tags: [genotyping, mhc, immunogenetics, amplicon, macaque, rhesus]
tools: []
parameters_refs: []
entry_points:
  - "Tools > Genotyping > MiSeq Amplicon MHC Genotyping…"
  - "Tools > Genotyping > Full-Length ONT MHC Genotyping…"
shots:
  - id: genotyping-submenu
    caption: "The Tools menu open on its Genotyping submenu, showing MiSeq Amplicon MHC Genotyping…, then Enable Full-Length ONT MHC Genotyping… for the workflow that is not yet switched on, a separator, and MHC Haplotype Definitions…."
illustrations:
  - id: allele-read-support
    brief: "Two panels. Left, one allele target drawn as a Deep Ink bar about 156 bases long with two reads above it: the first read in Creamsicle spans the bar from its first base to its last and matches every base, labelled 'counted'; the second also spans it end to end but carries one mismatched base marked with a small Warm Grey cross, labelled 'one substitution, not counted'; a third, shorter read covers only part of the bar, labelled 'does not span, not counted'. Right, a haplotype drawn as two parallel chromosome copies, each a horizontal line with three loci marked (MHC-A region, MHC-DR, MHC-DP); copy 1 carries alleles labelled Mafa-G_02:31:01:01, Mafa-DRB_W001:03:01:01, Mafa-DPA1_07:02:01:01 bracketed as 'haplotype M4 / M7 / M1 region calls'; copy 2 carries a different set; a caption notes that each region's alleles are inherited together and a haplotype call names one block per region."
glossary_refs: [alignment, allele, allele-target, amplicon, bbmerge, consensus-sequence, class-i-mhc, class-ii-mhc, clustering, fasta, fastq, genotype, genotype-matrix, haplotype, homozygous, immunogenetics, ipd-mhc, locus, mcm, mhc, minimap2, paralog, pcr, plugin-pack, primer, provenance, read, reference-bundle, retained-read, sample-depth, savont, variant-caller, workflow-library]
features_refs: []
fixtures_refs: [mhc-simulated]
brand_reviewed: false
lead_approved: false
---

## What it is

MHC genotyping identifies which versions of MHC genes an individual carries. The [MHC](../../GLOSSARY.md#mhc), or major histocompatibility complex, is a region of the genome that contains a cluster of genes. Some of these genes encode proteins that display peptides, short chains of amino acids, on the cell surface. T cells can recognize these peptides when they are bound to MHC proteins. The MHC varies widely among individuals. Reads from one animal can be hard to align to another animal's MHC sequence, so researchers often use a dedicated assay and analysis. A [locus](../../GLOSSARY.md#locus) is a location in the genome. An [allele](../../GLOSSARY.md#allele) is one version of the DNA sequence at that location. Hundreds of alleles have been catalogued at some MHC loci.

The assay works by [amplicon](../../GLOSSARY.md#amplicon) sequencing. An amplicon is a short stretch of DNA copied many times from one defined region by [PCR](../../GLOSSARY.md#pcr), the reaction that makes millions of copies of a chosen piece of DNA. A pair of [primers](../../GLOSSARY.md#primer), short synthetic DNA pieces that mark where copying starts, sits in sequence shared by every allele at a locus and flanks the variable stretch between them, so whatever alleles the animal carries come back as amplicons. The [reads](../../GLOSSARY.md#read), each one stretch of sequence from one DNA fragment, arrive as a [FASTQ](../../GLOSSARY.md#fastq) file.

Lungfish Genome Explorer (LGE) then compares each read against a library of known allele sequences held as a [FASTA](../../GLOSSARY.md#fasta) file, a plain-text file listing each sequence under a name. The library comes from the [immunogenetics](../../GLOSSARY.md#immunogenetics) community, the researchers who study immune-system genes, through a database such as [IPD-MHC](../../GLOSSARY.md#ipd-mhc). You supply it yourself as a [reference bundle](../../GLOSSARY.md#reference-bundle). Every sequence in it is an [allele target](../../GLOSSARY.md#allele-target), a reference sequence the workflow can compare with the sample's sequence. The short-amplicon workflow counts reads that match each target exactly. The [genotype matrix](../../GLOSSARY.md#genotype-matrix) puts allele targets in rows and samples in columns. Each filled cell gives the number of reads that support that target in that sample.

A [variant caller](../../GLOSSARY.md#variant-caller) reports differences at positions in a reference genome. Here the result names the alleles supported by the sample's reads. A read that differs from every target by one base contributes no exact match in the short-amplicon workflow. The named allele is what immunologists track across animals and in published records. The word [genotype](../../GLOSSARY.md#genotype) describes which alleles the sample carries. In [Variants and VCF Files](../01-foundations/05-variants-and-vcf.md), `0/1` or `1/1` describes the genotype at one position. Here the result is a list of named MHC alleles. The [Which variant-calling route](../01-foundations/05-variants-and-vcf.md#which-variant-calling-route) decision sends a sample here when the region is too variable to line up against one reference.

Before you run anything, decide whether your reads are short amplicons or full-length sequences. Read length is the test, and the summary cards LGE shows for an imported read bundle give it. Reads of a few hundred bases or less are short amplicons. Reads long enough to cover a whole allele, typically well over a thousand bases from an Oxford Nanopore instrument, are full length. LGE's two genotyping workflows divide on that question.

## Why you would do this

The MHC alleles an animal carries can help explain differences in its immune response.

The first case is study design in nonhuman primate research. Macaques are the standard model for vaccine and infectious-disease studies, and MHC genotype strongly shapes how an animal's immune system responds. Assigning animals to groups without knowing their genotypes risks filling one treatment group with animals that keep virus levels low on their own, so the study measures their genetics rather than the treatment. HLA, short for human leukocyte antigen, is the name for the human MHC system. The same workflow applies to human HLA work, provided you supply a human allele library.

The second is interpreting an immune response after the fact. A T cell is an immune cell that can recognize a peptide bound to an MHC protein. The animal's MHC alleles tell you which forms of that protein it can make.

The third is colony management. A breeding colony tracks genotypes across generations, and confirming which animals are the parents of which needs the same assay run consistently on every animal.

The chapters that follow run on the MHC Genotyping demo project, which **Help > Demo Projects…** opens as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. It holds two simulated samples, A and B, generated from three published Mauritian cynomolgus macaque alleles, one each at the MHC-G, MHC-DRB, and MHC-DPA1 loci, together with the three-allele library and a small set of [MCM](../../GLOSSARY.md#mcm) haplotype definitions built from the same public records. Cynomolgus macaque MHC gene names use the prefix `Mafa`, from *Macaca fascicularis*. The simulated reads give you a known set of alleles to compare with the calls in the result. Neither sample represents the genotype of an actual animal.

For a larger example, the chapters also quote the MHC MiSeq cohort project, a de-identified rhesus macaque MHC amplicon cohort of 30 animals sequenced on an Illumina MiSeq, a benchtop sequencing instrument, under headings marked "At scale". It does not ship with LGE, so its figures are for orientation. Rhesus macaque MHC gene names use the prefix `Mamu`, from *Macaca mulatta*. The MiSeq cohort run matched its reads against the <a href="https://www.ebi.ac.uk/ipd/mhc/" target="_blank" rel="noopener noreferrer">IPD-MHC</a> Mamu allele library dated 2021-07-09, which holds 970 allele targets, 362 of them group records, single entries standing for several alleles each, as [How to read an allele name](#how-allele-names-are-built) explains. A 2021 library is still usable in 2026 provided every run in a study uses the same one, because calls made against different releases are not comparable.

## Choosing a tool

The read-length test at the end of [What it is](#what-it-is) decides between LGE's two MHC workflows, and [Know your reads before you choose a tool](../01-foundations/02-sequencing-reads.md#know-your-reads-before-you-choose-a-tool) shows where LGE reports read length and platform.

**MiSeq Amplicon MHC Genotyping** counts reads that match a library allele exactly. It takes Illumina paired reads or short Oxford Nanopore reads. Import Illumina pairs with the Illumina Amplicon Merge recipe, which joins the two reads of each pair into one longer read so a read can span the 244-base DRB amplicons, as [Importing Sequencing Reads](../03-reads/01-importing-fastq.md#settings) describes. If the pairs arrive unmerged, the workflow merges them itself with [BBMerge](../../GLOSSARY.md#bbmerge) before mapping and says so in the Operations Panel, so the DRB loci are still genotyped, but the read counts differ from a run on reads merged at import. The workflow then places every read against the allele library with [minimap2](../../GLOSSARY.md#minimap2), a fast alignment program, and counts a read for an allele target only when it covers that target from end to end with no substituted base, as [What counts as a supporting read](#what-counts-as-a-supporting-read) explains. It was built for typing many animals with an established panel, such as the 156-base class I and 244-base DRB amplicons from exon 2 in the MiSeq cohort project, an exon being one protein-coding stretch of a gene. It is fast, since the 30-animal MiSeq cohort run took under six minutes. It can only report sequences the library already holds, so a new allele shows up as missing reads rather than as a new sequence. It also cannot separate alleles that are identical across the short amplicon, which is why the library carries group records.

**Full-Length ONT MHC Genotyping**, ONT being short for Oxford Nanopore Technologies, builds one clean sequence of each allele from many long reads before comparing it with the library. It keeps reads inside a length window, 2,000 to 4,000 bases by default, and groups each sample's near-identical reads with [Savont](../../GLOSSARY.md#savont), a [clustering](../../GLOSSARY.md#clustering) program. Each group yields one [consensus sequence](../../GLOSSARY.md#consensus-sequence), the base most reads agree on at each position. LGE then places each consensus against the library with minimap2, and a consensus with no substituted base against a library allele becomes a known call. Small insertions and deletions do not block the call. A consensus averages away the random errors of single reads but not the systematic ones, and Nanopore reads often miscount the length of a homopolymer, a run of one repeated base such as `AAAAAA`, so a strict rule would reject true alleles. The cost is that a real allele differing from a library allele only by an insertion or deletion, such as one whose frameshift leaves no working protein, is called as that library allele. The run's report file marks such calls with `indel` in its `review_flag` column, so check them before you rely on them. It was built for describing whole alleles, such as full-length macaque class I genes of about 3,000 bases. It separates alleles that look identical over a short amplicon, but it needs deeper sequencing, since each allele in each sample must gather enough reads to form its own cluster, and it runs slower than the amplicon workflow.

A consensus that matches no library allele is kept, not discarded. One close to a library allele becomes a candidate allele, a provisional new allele named after its closest library relative, and it appears as a row in the genotype comparison beside the known alleles. A candidate is a lead to confirm, for example by sequencing it again or finding it in a second animal, not a published allele. [What changes on the full-length ONT route](02-running-genotyping.md#6-what-changes-on-the-full-length-ont-route) in Running Amplicon MHC Genotyping explains how candidates are named and where the unmatched sequences are saved.

| Workflow | Built for | Choose it when | Choose something else when |
|---|---|---|---|
| MiSeq Amplicon MHC Genotyping | Short amplicons from Illumina pairs or short ONT reads, typed against an established library | You are assigning many animals with an established panel | You need whole allele sequences or expect alleles the library lacks |
| Full-Length ONT MHC Genotyping | ONT reads spanning a whole allele, 2,000 to 4,000 bases by default | You must separate alleles identical over a short amplicon, or find new alleles | Your reads are short, or each sample has too few reads to cluster |

The demo project and the MiSeq cohort project are both MiSeq short-amplicon data, so this part of the manual follows the amplicon workflow. Switch to the full-length workflow when you are building a reference for a new colony or population, or when group records leave too many animals with ambiguous calls. Human HLA work fits either workflow, but LGE ships no HLA library, so you supply a human allele library yourself. A full-length assay needs one long amplicon whose primers sit in sequence shared by every allele, and [What Is Primer Design](../10-primer-design/01-what-is-primer-design.md) covers how to design one. The [Tool Bibliography](../appendices/bibliography.md#tools-installed-by-a-plugin-pack) cites the programs these workflows run, minimap2 in both and Savont and BLAST+ in the full-length workflow.

## Alleles, loci, and haplotypes

A locus is a location in the genome, such as the position of a gene. An allele is one version of the sequence at that locus. The assay uses the reads to call alleles. The MHC includes many genes in both humans and macaques. [Class I](../../GLOSSARY.md#class-i-mhc) genes encode molecules on the surface of most nucleated cells. These molecules present peptides, short pieces of protein, mostly from within the cell. [Class II](../../GLOSSARY.md#class-ii-mhc) molecules appear mainly on immune cells that present peptides from proteins they’ve taken up. The demo project's three alleles come from one class I gene, MHC-G, and two class II genes, MHC-DRB and MHC-DPA1. The MiSeq cohort result uses 13 locus-family labels. Its class I labels are MHC-A, MHC-AG, MHC-B, MHC-E, MHC-F, MHC-G, MHC-I, and MHC-J, and its class II labels are MHC-DPA1, MHC-DPB1, MHC-DQA1, MHC-DQB1, and MHC-DRB. For example, `MHC-A` includes calls at the rhesus macaque locus written `Mamu-A1` in an allele name. Which loci appear depends on the allele library, and the run's [provenance](../../GLOSSARY.md#provenance) record names the library it read.

### Why one locus label can have many allele rows {#duplicated-genes-and-many-rows-per-locus}

Humans and macaques carry two copies of the chromosome with their MHC genes. When a gene occurs once on each copy, an individual can carry at most two distinct alleles of that gene. Both copies may carry the same allele. In the rhesus MHC-A region, A1 is usually the most strongly transcribed gene. Some haplotypes also carry a second strongly transcribed gene, A7, and haplotypes vary in which minor genes from A2 to A6 they carry. At the B region, humans have one HLA-B gene per chromosome copy. Macaques have several B genes, and the number varies by haplotype. Genes copied like this are [paralogs](../../GLOSSARY.md#paralog), related genes within one genome that share much of their sequence.

The result groups allele rows by locus family. MHC-B covers all the B genes in an animal, and the A and DRB labels also group duplicated genes. Some rows name a group record that represents several possible alleles. Separate library records can also share a sequence across the short amplicon. A single locus-family label can therefore have a dozen or more rows. On the MiSeq cohort plate samples showed between 2 and 117 allele rows each, and one well-sequenced animal, `Animal_01`, showed 102. The rows under MHC-B can represent several B genes and the way the library reports their alleles. [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md#reading-the-results) describes the rows per locus a normal animal shows. The simulated samples, with one allele per locus, show the simplest case.

### Haplotypes

A [haplotype](../../GLOSSARY.md#haplotype) is a set of alleles on the same copy of a chromosome. [Human Germline Variants](../06-human-germline-variants/01-haplotype-caller.md#candidate-haplotypes) uses the same term for a stretch of a human chromosome. Nearby MHC alleles are often inherited together because recombination, the exchange of chromosome segments as eggs and sperm form, is less likely to separate close loci. In rhesus macaques, researchers name the blocks by region. On each chromosome copy, the Mamu-A and Mamu-B haplotype names identify the sets of alleles across the genes in those regions.

A run calls alleles from the reads. Haplotype assignment is an inference from those allele calls. LGE can make that interpretation when you give it haplotype definitions, lists of the diagnostic alleles that mark each haplotype, by choosing Deterministic haplotyping in the MiSeq run dialog or a definition in the full-length one. A diagnostic allele helps narrow the possibilities because only certain haplotypes carry it. [MCM](../../GLOSSARY.md#mcm) stands for Mauritian cynomolgus macaque. This population descends from a small number of founders and has seven common MHC haplotypes, named M1 to M7. That makes it a useful teaching example. The demo project's definition set uses three of them, one per region.

<!-- ILLUSTRATION: allele-read-support -->

For each region in a sample, H1 and H2 show the two inferred haplotypes, one per chromosome copy. Haplotype Calls shortens the region labels, so MHC-A appears as A. An animal carrying the same haplotype on both copies is [homozygous](../../GLOSSARY.md#homozygous). When LGE infers a homozygous call, it displays a dash in the second slot. When two definitions share every observed diagnostic allele, LGE cannot tell them apart and reports both joined by a vertical bar, as in `M4|M7`. [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md#haplotype-calls) shows how to read these calls.

## How to read an allele name {#how-allele-names-are-built}

LGE displays the allele name as it appears in the FASTA library. The library’s naming convention tells you how to read it.

The IPD-MHC library the MiSeq cohort project used builds each name in three parts. Take `01_Mamu-A1_001_05_01_01` and read it left to right. The leading `01` groups records by locus, so every record beginning `01_` belongs to the same locus family. Next comes the species and locus prefix, `Mamu-A1` here. Last comes the allele designation, `001_05_01_01`, numbers separated by underscores that run from broad to specific.

The library follows <a href="https://www.ebi.ac.uk/ipd/mhc/group/NHP/" target="_blank" rel="noopener noreferrer">IPD-MHC nomenclature</a>. In that convention, colons separate the fields, as in `Mamu-A1*001:05:01:01`. The first field, `001`, names the allele group, or [lineage](../../GLOSSARY.md#lineage). Alleles in a lineage often have similar peptide-binding regions, the parts of the protein that bind the displayed fragment. The second field, `05`, distinguishes proteins within the group. Together, the first two fields identify the protein. The third field marks a synonymous difference, a change in the coding DNA that leaves the protein sequence unchanged. The fourth marks a difference outside the coding sequence, in an intron or an untranslated region. Full-length genomic submissions can capture those differences. [What Is Primer Design](../10-primer-design/01-what-is-primer-design.md) uses whole-gene sequences of this kind.

Many records carry a `g` and a list after a vertical bar, as in `01_Mamu-A1_001g1|A1_001_01_01_01,A1_001_01_01_02,A1_001_02`. That marks a group record. The `g` says the record stands for several alleles, and the digit after it numbers the groups within that allele family. The amplicon this panel sequences covers about 156 bases within a variable exon of a gene that runs to several thousand bases. Several published alleles are identical across that short stretch while differing elsewhere, so the library folds them into one record and lists every member after the bar.

A group record represents one call compatible with any of its listed alleles. The name is long because it lists the possible members of the group.

A library can still hold two records whose sequences are identical, either directly or as reverse complements (the same sequence read from the opposite DNA strand), when the curators did not group them. A read would then match both equally. LGE finds such records when it loads the library, keeps the first one, and credits it with all their reads, so the group appears as one row. The run's report file names the others, as [Running Amplicon MHC Genotyping](02-running-genotyping.md#reading-the-results) describes.

## MHC workflows and menu locations {#what-lge-offers-and-where-it-lives}

The **Tools > Genotyping** submenu lists **MiSeq Amplicon MHC Genotyping…** and **Full-Length ONT MHC Genotyping…**. Below those entries, **MHC Haplotype Definitions…** opens the window described in [Where haplotype definitions come from](02-running-genotyping.md#where-haplotype-definitions-come-from). 12S Amplicon Matching uses the same exact-matching method to identify vertebrate species from a short mitochondrial marker, but it names species rather than alleles, so it sits under **Tools > Classification**, where its item reads **Enable 12S Amplicon Matching…** until you turn it on. [12S Amplicon Metabarcoding](../06-classification/10-twelve-s-metabarcoding.md) covers it.

<!-- SHOT: genotyping-submenu -->

[Choosing a tool](#choosing-a-tool) compares the two MHC workflows. **MiSeq Amplicon MHC Genotyping** handles both Illumina paired reads and Oxford Nanopore reads from a short-amplicon panel. It works out which your reads are and says so in a caption in its dialog. There is no separate short-read ONT item.

Running either workflow on the wrong reads raises no error. It produces a poor result instead. Full-length reads pushed through the short-amplicon workflow rarely span an allele target end to end and mostly go uncounted, and short reads pushed through the full-length workflow cluster into nothing usable.

Both MHC workflows are specialized workflows. MiSeq Amplicon MHC Genotyping is on from the start, and the other reads **Enable Full-Length ONT MHC Genotyping…** until you turn it on once, as [Turning on a specialized workflow](../01-foundations/07-plugin-packs.md#turning-on-a-specialized-workflow) shows. The packs each workflow needs are listed in [Before you start](02-running-genotyping.md#before-you-start) of Running Amplicon MHC Genotyping.

## What counts as a supporting read

A genotyping run is strict about what it counts, and the rule explains most of the numbers in a finished result.

The unit being judged is the [alignment](../../GLOSSARY.md#alignment), one record of where a single read was placed against one allele target. An alignment is retained only when it covers the allele target from its first base to its last, and the read agrees with the reference at every one of those bases. One substituted base disqualifies it.

The indel case needs stating carefully. LGE counts substitutions, positions where the read carries a different base from the reference. An insertion or a deletion inside the span does not by itself disqualify a read. In practice this rarely widens what passes, because a read must still cover every reference base and agree at each one. Treat the rule as exact matching over the full length, with the narrow exception that a gap is not counted as a mismatch.

Reads that fail are discarded, not counted weakly. A read matching an allele target over 90 percent of its length with two differences is evidence for some allele, but not for that one, and counting it would create a call the data does not support.

The [retained read](../../GLOSSARY.md#retained-read) count in a result cell is the number of reads that passed for that allele target in that sample. Because the rule is strict, the retained fraction is much smaller than a mapping workflow would report, and a low fraction is not by itself a problem. In the MiSeq cohort run 1,427,046 read pairs went in, each merged into one fragment before matching, and 682,925 were retained, 47.9 percent of the fragments. LGE defines no threshold for that percentage, so compare your own runs against each other.

A run where nearly everything passes is worth a second look on real data. The usual cause is an allele library built from these very reads, which guarantees a good-looking result and proves nothing. The demo project's simulated reads are the planned exception, since they were generated error-free from the library itself, and every one of them passes. The run's own count of why reads were dropped is read in [Running Amplicon MHC Genotyping](02-running-genotyping.md#reading-the-results).

The full-span rule matters for Illumina paired reads, where each DNA fragment is read from both ends and each of the two reads, called a mate, can be shorter than the longest amplicons. Merged pairs let the 244-base DRB amplicons be spanned, which is why [Choosing a tool](#choosing-a-tool) asks you to import pairs with the Illumina Amplicon Merge recipe, and [Platform detection and automatic read merging](02-running-genotyping.md#read-the-mode-caption-and-leave-the-merge-alone) in Running Amplicon MHC Genotyping shows the fallback merge the workflow runs when you did not.

### Sample depth

The retained reads add up per sample to that sample's [sample depth](../../GLOSSARY.md#sample-depth), the number of reads it kept after the full-span, zero-substitution test. It is the figure that decides how far a sample's calls can be trusted, because a blank cell means the allele is absent only when the sample kept enough reads for the allele to have shown up. LGE's line sits at 1,000 retained reads per sample, as [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md#qc-status) shows. That number measures something different from the per-position [depth](../../GLOSSARY.md#depth) floor of about 10 reads in variant calling, which counts the reads over one base, and the two are never compared. The simulated samples keep 204 and 172 reads, far below the line on purpose, so the demo result also shows what a thin sample looks like.

## Genotype bundles and reports {#what-a-finished-run-looks-like}

Both workflows save a `.lungfishgenotype` bundle under the project's `Analyses/` folder. Click the bundle in the sidebar to open the genotype matrix. The matrix lists allele targets down the rows and samples across the columns. [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md) describes the matrix. The run also saves CSV reports that open in a spreadsheet or text editor. [Running Amplicon MHC Genotyping](02-running-genotyping.md#reading-the-results) lists the files.

## What good looks like

The checks that make a result worth interpreting are about sample depth, whether each sample kept enough reads for a blank cell to mean the allele is absent, and [Run Summary and QC Status](03-reading-the-genotype-comparison.md#qc-status) in Reading the Genotype Comparison applies them. Check also that the run used the allele library you meant, because a run against the wrong species or release produces a full result that is entirely wrong, and only the provenance record names the library.

## Next

Continue to [Running Amplicon MHC Genotyping](02-running-genotyping.md), which walks a run from selecting reads to a finished bundle. [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md) covers the matrix once you have a result open, and [Exporting Genotypes](04-haplotype-definitions-and-export.md) covers taking a result out of LGE.
