#!/usr/bin/env python3
"""FLDFIX fixture cut. Usage: python3 -I make_fixture.py <out-folder>

Writes the smallest reads that show FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE, cut from the probe's inputs:
  chimera-cuts.fastq     every read of chimera-m06-s1 and chimera-e015-s1 whose insert, as the base CLI wrote it, is
                         longer than 300 bases and nearest (12-mers, either strand) another sample's error-free insert
  single-closest.fastq   every read of the five single-molecule sets whose written insert holds a CS1 or rc(CS2) within
                         edit distance 5 on either strand, the reads a too-wide tag search would lose
  labels.tsv             one line a read: set, read, written-to sample, nearest sample, insert length, the insert
"""
import glob, gzip, os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import measure  # noqa: E402  (main() runs only when argv names roots, so give it none)

PROBE = "/Volumes/lge_scratch/lge/probes/fld-chimera-2026-12-11"
RUN3 = "/Users/dho/lungfish-phase-records/backlog-zero-2026-11-29/rulings/tmp-FLD/run3"


def fastq(path):
    with open(path) as handle:
        lines = handle.read().split("\n")
    return [(lines[i][1:], lines[i + 1], lines[i + 3]) for i in range(0, len(lines) - 3, 4)]


def written(root):
    for bundle in sorted(glob.glob(root + "/FLD*.lungfishfastq")):
        sample = os.path.basename(bundle).split(".")[0]
        for path in glob.glob(bundle + "/*.fastq.gz"):
            for seq, size in measure.records(path):
                yield sample, seq, size


def source(reads, insert):
    return [r for r in reads if insert in r[1] or insert in measure.rc(r[1])]


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    nearest = measure.nearest_function()
    labels = open(out + "/labels.tsv", "w")
    labels.write("set\tread\twritten_to\tnearest\tinsert_length\tinsert\n")
    with open(out + "/chimera-cuts.fastq", "w") as cuts:
        for name in ("chimera-m06-s1", "chimera-e015-s1"):
            reads = fastq(PROBE + "/inputs/" + name + ".fastq")
            found = 0
            for sample, seq, size in written(PROBE + "/cli/" + name):
                true = nearest(seq)
                if len(seq) <= 300 or true == sample:
                    continue
                hits = source(reads, seq)
                assert len(hits) == size == 1, (name, sample, len(hits), size)
                rname, bases, qual = hits[0]
                cuts.write("@%s\n%s\n+\n%s\n" % (rname, bases, qual))
                labels.write("%s\t%s\t%s\t%s\t%d\t%s\n" % (name, rname, sample, true, len(seq), seq))
                found += 1
            print(name, "long wrong reads", found)
    with open(out + "/single-closest.fastq", "w") as close:
        for level in ("e00", "e01", "e03", "e06", "e10"):
            reads = fastq(RUN3 + "/single-" + level + ".fastq")
            found = 0
            for sample, seq, size in written(RUN3 + "/out-single-" + level + "-asread"):
                d1 = min(measure.myers(measure.CS1, seq), measure.myers(measure.CS1, measure.rc(seq)))
                d2 = min(measure.myers(measure.RCCS2, seq), measure.myers(measure.RCCS2, measure.rc(seq)))
                if min(d1, d2) > 5:
                    continue
                for rname, bases, qual in source(reads, seq):
                    close.write("@%s\n%s\n+\n%s\n" % (rname, bases, qual))
                    labels.write("single-%s\t%s\t%s\t%s\t%d\t%s\n" % (level, rname, sample, nearest(seq), len(seq), seq))
                    found += 1
            print("single-" + level, "closest reads", found)
    labels.close()


main()
