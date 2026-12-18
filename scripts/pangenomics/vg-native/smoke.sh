#!/bin/bash
# Exercise the packaged executable using only the upstream vg test fixture.
set -euo pipefail
cd "$1"
base=$PWD
vg=$base/dist/bin/vg
export PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$base/home" TMPDIR="$base/tmp/" OMP_NUM_THREADS=2
unset DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH DYLD_INSERT_LIBRARIES
testdir=$base/vg-v1.79.0/test
work=$(mktemp -d "$base/tmp/giraffe.XXXXXXXX")
cd "$work"
echo "Running in $work"
/usr/bin/file "$vg"
"$vg" version
[[ $("$vg" version -s) == v1.79.0 ]]
"$vg" autoindex -t 2 -w giraffe -p x -r "$testdir/small/x.fa" -v "$testdir/small/x.vcf.gz"
"$vg" giraffe -t 2 -Z x.giraffe.gbz -m x.shortread.withzip.min -z x.shortread.zipcodes \
    -d x.dist -f "$testdir/reads/small.middle.ref.fq" > mapped.gam
"$vg" view -aj mapped.gam > mapped.jsonl
/usr/bin/python3 - <<'PY'
import json
from pathlib import Path

read = json.loads(Path("mapped.jsonl").read_text())
hits = read.get("path", {}).get("mapping", [])
if read.get("name") != "read" or not hits or int(read.get("score", 0)) <= 0:
    raise SystemExit("Expected one mapped read with a positive score")
print(f"PASS {read['name']} score={read['score']} mappings={len(hits)}")
PY
