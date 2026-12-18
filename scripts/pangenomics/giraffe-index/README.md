# Build a portable Giraffe index

Prepare an index for Lungfish Genome Explorer (LGE) on a second machine with enough memory and scratch space for the graph. The helper uses Python 3.8 or newer, its standard library and a local vg 1.79.0 executable. It runs offline and needs only the same GBZ archive you imported into LGE. The original GBZ or the unchanged `dataset.pan` from a GBZ bundle works.

## Build on the second machine

Run from the repository root, or copy `build.py` to the offline host. Set the paths for that host. The output directory holds both the temporary build and the finished cache.

```bash
python3 scripts/pangenomics/giraffe-index/build.py \
  --gbz graph.gbz --vg ./bin/vg --output ready \
  --group shortread --threads 8
```

Choose `shortread` for short reads and `longread` for HiFi or Oxford Nanopore reads. Run once for each group you need. By default the helper calls `vg autoindex --no-guessing` in an empty directory with the matching workflow. It builds all three sidecars from the specified GBZ. Lowering the thread count can reduce concurrent work. It cannot guarantee that a large graph fits in memory.

To check the input before indexing, pass `--expected-graph-sha256` with the value of `source.sourceSHA256` from the imported graph's `manifest.json`. The helper rejects a mismatch before running the indexer. It also checks for input and executable changes during the build.

## Optional snarl limit

A graph with a complex snarl can spend much of its indexing time filling a distance matrix. To try hub labeling for snarls with more than 500 nodes, add `--snarl-limit 500` to the build command. Both representations support distance queries. The best threshold depends on the graph, and lowering it can slow down other inputs. The default remains vg's normal autoindex workflow. Zero would remove distances, so the helper accepts only positive integers up to 2147483647.

With an explicit limit the helper runs `vg index --snarl-limit N -j graph.dist` on the GBZ. It passes that exact distance file and GBZ to `vg minimizer`. It uses the vg 1.79.0 short-read settings `-k 29 -w 11` or the weighted long-read settings `-k 31 -w 50 -W`. The build record includes the selected limit and both commands. The cache name stays the same for a given graph and group. Use a different output directory to compare builds.

## Transfer the cache

The helper prints the completed folder path. The folder is hidden because its name starts with a dot. Copy the entire folder, including the leading dot, directly into the project's `Analyses` directory. Finish the copy before mapping. The source and destination machines can use different builds of vg 1.79.0.

```text
Example.lungfish/Analyses/.vg-1.79.0-<GBZ SHA-256>-shortread/
    graph.dist
    graph.shortread.withzip.min
    graph.shortread.zipcodes
    index.json
    build.json
```

The long-read cache substitutes `longread` for `shortread`. LGE checks the graph digest, version, preset group and three sidecar checksums against `index.json`. The separate `build.json` records the graph and executable digests, exact vg version and command arguments, including local paths. Keep it with the cache. The helper refuses to overwrite an existing cache. Move an invalid copy aside before rebuilding.

## Check with the teaching graph

From the repository root, run the following command to test both groups with `Practice.gbz` and the supplied example reads. The test compares mapped and unmapped paths from the default workflow and a limit of 1, which forces hub labeling on this small graph. It verifies each sidecar checksum after mapping.

```bash
VG_TEST_BINARY=./bin/vg python3 scripts/pangenomics/giraffe-index/test_build.py -v
```

Without `VG_TEST_BINARY` the tests cover manifest creation, version and graph rejection, invalid limits, preset arguments, incomplete builds, changed inputs and existing caches. They skip the native mapping check.
