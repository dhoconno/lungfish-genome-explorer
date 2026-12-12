#!/usr/bin/env python3
"""FLDFIX threshold measure. Usage: python3 -I measure.py <split-root> [<split-root> ...]

For each written insert of a split, label it by the nearest error-free insert (12-mers, either strand, the probe's
method) and find the smallest edit distance (indels allowed, Myers bit-vector, free ends in the insert) of CS1 and of
rc(CS2) inside it, on either strand. Print, per split and threshold, how many long wrong inserts and how many other
inserts carry a tag within that distance.
"""
import collections, glob, gzip, os, sys

TRUTH = "/Volumes/lge_scratch/lge/probes/fld-chimera-2026-12-11/inputs/out-single-e00-asread"
CS1 = "ACACTGACGACATGGTTCTACA"
CS2 = "TACGGTAGCAGAGACTTGGTCT"
TR = str.maketrans("ACGTN", "TGCAN")


def rc(s):
    return s.translate(TR)[::-1]


RCCS2 = rc(CS2)


def records(path):
    with gzip.open(path, "rt") as handle:
        lines = handle.read().split("\n")
    for i in range(0, len(lines) - 3, 4):
        size = 1
        for field in lines[i][1:].split(";"):
            if field.startswith("size="):
                size = int(field[5:])
        yield lines[i + 1], size


def myers(pattern, text):
    m = len(pattern)
    peq = collections.defaultdict(int)
    for i, c in enumerate(pattern):
        peq[c] |= 1 << i
    mask = (1 << m) - 1
    high = 1 << (m - 1)
    pv, mv, score, best = mask, 0, m, m
    for c in text:
        eq = peq.get(c, 0)
        xv = eq | mv
        xh = ((((eq & pv) + pv) & mask) ^ pv) | eq
        ph = mv | (~(xh | pv) & mask)
        mh = pv & xh
        if ph & high:
            score += 1
        elif mh & high:
            score -= 1
        ph = (ph << 1) & mask
        mh = (mh << 1) & mask
        pv = (mh | (~(xv | ph) & mask)) & mask
        mv = ph & xv
        best = min(best, score)
    return best


def truth():
    out = {}
    for bundle in sorted(glob.glob(TRUTH + "/FLD*.lungfishfastq")):
        best = max(records(glob.glob(bundle + "/*.fastq.gz")[0]), key=lambda r: r[1])
        out[os.path.basename(bundle).split(".")[0]] = best[0]
    return out


def main():
    inserts = truth()
    kidx = collections.defaultdict(set)
    for sample, seq in inserts.items():
        for strand in (seq, rc(seq)):
            for i in range(len(strand) - 11):
                kidx[strand[i:i + 12]].add(sample)

    def nearest(seq):
        counts = collections.Counter()
        for i in range(len(seq) - 11):
            for sample in kidx.get(seq[i:i + 12], ()):
                counts[sample] += 1
        return counts.most_common(1)[0][0] if counts else None

    for root in sys.argv[1:]:
        rows = []
        for bundle in sorted(glob.glob(root + "/FLD*.lungfishfastq")):
            sample = os.path.basename(bundle).split(".")[0]
            paths = glob.glob(bundle + "/*.fastq.gz")
            if not paths:
                continue
            for seq, size in records(paths[0]):
                d1 = min(myers(CS1, seq), myers(CS1, rc(seq)))
                d2 = min(myers(RCCS2, seq), myers(RCCS2, rc(seq)))
                bad = nearest(seq) != sample and len(seq) > 300
                rows.append((sample, len(seq), size, bad, d1, d2))
        name = os.path.basename(root.rstrip("/"))
        bad = [r for r in rows if r[3]]
        good = [r for r in rows if not r[3]]
        print("%s: unique %d, reads %d, long wrong unique %d reads %d" % (
            name, len(rows), sum(r[2] for r in rows), len(bad), sum(r[2] for r in bad)))
        for k in (2, 3, 4, 5):
            def hit(r, mode):
                return (mode != "rc" and r[4] <= k) or (mode != "cs1" and r[5] <= k)
            print("  k=%d" % k, " ".join("%s bad %d/%d other %d" % (
                mode, sum(hit(r, mode) for r in bad), len(bad), sum(hit(r, mode) for r in good))
                for mode in ("cs1", "rc", "either")))
        for r in bad:
            print("  bad", r)
        close = sorted(good, key=lambda r: min(r[4], r[5]))[:3]
        for r in close:
            print("  closest other", r)


def nearest_function():
    kidx = collections.defaultdict(set)
    for sample, seq in truth().items():
        for strand in (seq, rc(seq)):
            for i in range(len(strand) - 11):
                kidx[strand[i:i + 12]].add(sample)

    def nearest(seq):
        counts = collections.Counter()
        for i in range(len(seq) - 11):
            for sample in kidx.get(seq[i:i + 12], ()):
                counts[sample] += 1
        return counts.most_common(1)[0][0] if counts else None

    return nearest


if __name__ == "__main__":
    main()
