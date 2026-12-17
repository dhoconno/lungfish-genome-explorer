# Pangenome producer fixtures

These inputs and graphs use synthetic DNA created for Lungfish Genome Explorer (LGE). They are available under the repository license. Neither tool nor any third-party sequence is bundled. The [vg v1.79.0 release](https://github.com/vgteam/vg/releases/tag/v1.79.0) and [minigraph v0.21 release](https://github.com/lh3/minigraph/releases/tag/v0.21) ran offline on Linux amd64 in Docker. [vg](https://github.com/vgteam/vg/blob/v1.79.0/LICENSE) and [minigraph](https://github.com/lh3/minigraph/blob/v0.21/LICENSE.txt) use MIT licenses for their own code.

To reproduce, copy the three FASTA files into an empty directory and run the following commands there. The tests read the captured GFA directly.

```sh
vg construct -t 1 -M aligned.fa > aligned.vg
vg convert -t 1 -f aligned.vg > vg.gfa
vg convert -t 1 -W -f aligned.vg > vgP.gfa
vg paths -x aligned.vg -F > paths.fa
minigraph -cxggs -t 1 -l 1000 -d 1000 backbone.fa assembly.fa > minigraph.gfa
shasum -a 256 *.gfa *.fa
```

vg v1.79.0 emits one P path named other and three W records for sprout. The -W option emits four P records. Both forms must spell every input row of aligned.fa after removing alignment gaps. The W columns carry explicit sample data. The P names require confirmation to interpret as PanSN. The source alignment columns are lost.

The synthetic backbone uses the first 4096 SHAKE-256 bytes of ASCII backbone, reduced modulo four to index ACGT. The assembly inserts 144 bases generated from ASCII insertion after 2048 bases. minigraph 0.21-r606 places the split after base 2047. Both strings reconstruct exactly by using s1 and s2 for the backbone and inserting s3 between them for the assembly. These traversals come from the source design. The graph has no path records. Its stable coordinates alone do not assert a sample walk.

Two runs with these commands gave identical GFA hashes. The last two hashes refer to the downloaded release artifacts.

```text
cedf8cf5b8e90f68357fdc3f34f05afd9a66ae572cea0ebd56fe5e062bc8944b  minigraph.gfa
fce7b390bef1dc91a3acb508c8d781d031f3c2249547de81f516e4c9e20477b0  vg.gfa
37ad65ac294ea119fd169acd6c8da448f4126865d762f89574d214a9839df262  vgP.gfa
a5135df9f17ca7243e5d04c5aa8e59cfb456ad520510393444bcd425e15167c5  aligned.fa
6c97169a0ab1a0e04ab5dacc7a8c5b189ca66fd134d8ef4951d7c4a15e948436  assembly.fa
5bd72a2561ad02198f1b87acea4682c91c7054d62d54325bb61616ad28e58e92  backbone.fa
cd364d5df85afde68814822b31c7baa9739c40f33e20976ef22f5913ec38a42b  paths.fa
29cb5732d32822f83c58a7dc243f3c181b17972baafa4664d343932a7dc9b207  vg
faa0ceebd34913286484772e4b102c25df97c8ab9c8ac67dd11a7311962d169f  minigraph-0.21_x64-linux.tar.bz2
```

## Optional large-file benchmark

Run this from the checkout root, with enough space for about 150 MB of generated data. The script uses an empty temporary directory for the million-segment chain, its two full traversals and a sparse matrix. The test times the import through the first support query, 4096 support and neighbor lookups, a portable save and reopen, and matrix loading and summaries. Its memory figure covers the test process. It measures no drawing or scrolling time.

```sh
export LUNGFISH_PANGENOME_BENCHMARK="$(mktemp -d)"
python3 - <<'PY'
from os import environ
from pathlib import Path

base = Path(environ["LUNGFISH_PANGENOME_BENCHMARK"])
n = 1_000_000
with (base / "chain.gfa").open("w") as out:
    out.write("H\tVN:Z:1.1\n")
    for i in range(n):
        out.write(f"S\t{i}\tAC\n")
    for i in range(1, n):
        out.write(f"L\t{i-1}\t+\t{i}\t+\t0M\n")
    for phase, steps, sign in [(1, range(n), ">"), (2, reversed(range(n)), "<")]:
        out.write(f"W\tassembly\t{phase}\tcontig\t0\t{2*n}\t")
        for i in steps:
            out.write(f"{sign}{i}")
        out.write("\n")

with (base / "sparse.Rtab").open("w") as out:
    out.write("Gene" + "".join(f"\ts{i}" for i in range(4096)) + "\n")
    for i in range(1024):
        row = ["0"] * 4096
        for j in range(i, 4096, 1024):
            row[j] = "1"
        row[i+1] = "."
        out.write(f"gene{i}\t" + "\t".join(row) + "\n")
PY
swift test --skip-update --filter PangenomeGraphBenchmarkTests
```
