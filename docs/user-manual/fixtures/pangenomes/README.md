# Pangenome practice files

## Source

The Lungfish Genome Explorer contributors created all seven downloads for teaching. Walk125.gbz was built with vg gbwt from a synthetic graph with 12 named walks and all samples declared references. Practice.gbz divides the long Walk125 segments into pieces of at most 200 bases for Giraffe. The four synthetic 150-base reads in examples.fastq test a shared stretch, a bypass, a common route and an unmapped control. Variation.gfa and Families.Rtab come from Sources/LungfishPangenomeUI/Examples. Calls.msvcf contains invented genotypes. Practice-annotations.zip includes Practice in a graph bundle with invented genes on Atlas, Birch and Dahlia, the four reads and a short lesson. No animal or human data contributed to the files.

## License

MIT, as in the repository LICENSE.

## Citation

Lungfish Genome Explorer contributors. Pangenome practice files, User Manual, Part 12.

## Size

The seven downloads total 254,342 bytes.

## Internal consistency

Use examples.fastq with Practice.gbz or the annotated Practice bundle. With Atlas chrA at base 33,001, Detail 1 kb and All routes, Practice shows one row with nine visits. Use Walk125.gbz for the split into two groups in the reading paths lesson. The two graphs divide the same DNA into different segments. Variation.gfa has six segments and seven links. Families.Rtab has 11 families across six samples with missing observations. Calls.msvcf has two sites and four samples. Never join the unrelated examples by position or sample name.
