# SPDX-License-Identifier: MIT
"""Opt-in local benchmark. Read a project bundle and compare 100 windows to an indexed original VCF."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def build(executable, products):
    io = ROOT / "Sources/LungfishIO"
    sources = [io / "Storage" / (name + ".swift") for name in
               ("DurableAtomicFileStore", "FileSystemObjectIdentity", "OwnedWorkDirectoryMarkerError")]
    for subdirectory in ("GFA", "Pangenome"):
        sources += sorted((io / "Formats" / subdirectory).glob("*.swift"))
    sources += [io / "Compression" / (name + ".swift") for name in ("GzipChildStream", "GzipSupport")]
    subprocess.run(["swiftc", "-O", "-package-name", "lungfish_genome_explorer", "-swift-version", "6",
                    "-I", products, "-L", products, "-lLungfishCore", "-lLungfishPortable",
                    *sources, HERE / "CohortBenchmark.swift", "-o", executable], check=True)


def verify(tabix, source, trial, sample_count):
    contig, interval = trial["interval"].rsplit(":", 1)
    lo, hi = map(int, interval.split("-"))
    digest = hashlib.sha256()
    count = 0
    # Tabix includes spanning records. This viewer indexes starts, including repeated POS.
    for line in subprocess.check_output([tabix, str(source), trial["interval"]]).splitlines():
        fields = line.split(b"\t")
        if not lo <= int(fields[1]) <= hi:
            continue
        if fields[0].decode() != contig or len(fields) != sample_count + 9:
            raise ValueError(f"Unexpected record in {trial['interval']}")
        count += 1
        selected = fields[:5] + fields[6:8]
        keys = fields[8].split(b":")
        for value in fields[9:]:
            fmt = dict(zip(keys, value.split(b":")))
            selected.append(fmt.get(b"GT", b".") + b":" + (fmt.get(b"PS") or b"."))
        digest.update(b"\t".join(selected) + b"\n")
    if count != trial["count"] or digest.hexdigest() != trial["digest"]:
        raise ValueError(f"Record or sample mismatch in {trial['interval']}")
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", type=Path)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("source", type=Path, help="Original local BGZF VCF with matching .tbi or .csi")
    parser.add_argument("--tabix", required=True, type=Path, help="Existing developer test executable")
    parser.add_argument("--products", type=Path, default=ROOT / ".build/debug")
    args = parser.parse_args()
    if not args.source.is_file():
        parser.error("Specify a local VCF.")
    with tempfile.TemporaryDirectory() as scratch:
        executable = Path(scratch) / "trial"
        build(executable, args.products)
        result = json.loads(subprocess.check_output([executable, args.project.resolve(), args.bundle.resolve()]))
    trials = result.pop("trials")
    count = sum(verify(args.tabix.resolve(), args.source.resolve(), trial, result["samples"]) for trial in trials)
    print(json.dumps(dict(result, windows=len(trials), recordHits=count,
                          sampleObservations=count * result["samples"]), indent=2))


if __name__ == "__main__":
    main()
