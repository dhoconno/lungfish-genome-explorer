"""Generate large synthetic files in a new directory. No input data."""
from pathlib import Path
import sys
if len(sys.argv) != 2:
    sys.exit("Specify a new output directory")
base = Path(sys.argv[1])
base.mkdir(parents=True)
n = 1_000_000
with (base / 'chain.gfa').open('w') as out:
    out.write("H\tVN:Z:1.1\n")
    for i in range(n):
        out.write(f"S\t{i}\tAC\n")
    for i in range(1,n):
        out.write(f"L\t{i-1}\t+\t{i}\t+\t0M\n")
    for phase, steps, sign in [(1, range(n), ">"),(2, reversed(range(n)), "<")]:
        out.write(f"W\tassembly\t{phase}\tcontig\t0\t{2*n}\t")
        for i in steps: out.write(f"{sign}{i}")
        out.write("\n")
with (base / 'sparse.Rtab').open('w') as out:
    out.write("Gene"+"".join(f"\ts{i}" for i in range(4096))+"\n")
    for i in range(1024):
        row = ['0'] * 4096
        for j in range(i,4096,1024): row[j] = '1'
        row[i+1]='.'
        out.write(f"gene{i}\t"+"\t".join(row)+"\n")
