# Build vg 1.79.0 on Apple Silicon

Use this recipe to build a local vg package for Lungfish Genome Explorer (LGE). The recipe uses the [vg 1.79.0 source release](https://github.com/vgteam/vg/releases/tag/v1.79.0), checks its SHA-256 digest and builds the upstream code without patches. The repository contains only the recipe and dependency lock.

When LGE launches vg, it sets `OPENSSL_CONF` to the macOS configuration at `/etc/ssl/openssl.cnf` for that process. This keeps the installed mapper independent of the build drive. On a Mac with an external build directory, test a local project with that drive disconnected.

## Build and test

Run on an arm64 Mac with Apple Clang 21, the macOS SDK, the Apple command line tools and Pixi on PATH. Testing used macOS 26.7.1 and Pixi 0.81.0. Choose a new directory on a Mac filesystem that supports symbolic links. The full build path must have no spaces.

From the repository root, run the following command. Change the destination to put the build on another volume.

```bash
JOBS=8 scripts/pangenomics/vg-native/build.sh "$HOME/vg-1.79.0-build"
```

To reuse a downloaded source archive, set `VG_ARCHIVE` to its absolute path before running the command. The same checksum check applies to either source. Pixi installs the locked osx-arm64 packages in the build directory. The build leaves system packages alone.

The script writes progress to `logs/build.log`. It signs the executable and each library locally, checks the architecture and signatures, and verifies that every dependency resolves to a system library or a file inside the package. The smoke test checks the exact version and runs autoindex, Giraffe and view on vg's own small fixture. Look for a mapped read with a positive score in `logs/smoke.log`.

## Use the local package

Keep the entire `dist` folder together. The executable in `bin/vg` loads the libraries in the adjacent `lib` directory. The manifest records SHA-256 checksums, relative build paths and Mach-O dependencies. Keep the manifest from the build you use. Compiler metadata, build paths and local signatures can change checksums on a rebuild. The package includes the upstream vg license. Local ad hoc signatures support testing on this Mac. Distribution needs a separate review of signing and third-party licenses.

To repeat the smoke test, pass the build directory to the script.

```bash
scripts/pangenomics/vg-native/smoke.sh "$HOME/vg-1.79.0-build"
```

To check distance calculations against the upstream tests, run the following commands. The suite includes randomized comparisons against Dijkstra's algorithm.

```bash
cd "$HOME/vg-1.79.0-build/vg-v1.79.0"
OMP_NUM_THREADS=2 ../dist/bin/vg test '[snarl_distance]'
```

## Troubleshooting

- If pkg-config cannot resolve HTSlib, check `logs/pixi.log` and the pinned zlib development package. An incomplete environment can make vcflib try to rebuild its own HTSlib.
- If compilation runs out of memory, retry in a new build directory with a lower `JOBS` value.
- If a copied executable cannot load a library, check the complete folder against `manifest.json`. Allow extra time for the first launch after copying. Use `vg version -s` to check the version. This release writes `vg giraffe --help` to standard error and exits with status 1.
- A distance index can spend a long time on one CPU core. In vg 1.79.0, `src/snarl_distance_index.cpp` splits work by connected component and uses hub labeling for snarls above the size limit. Lowering a positive `--snarl-limit` can send more work through hub labeling. Raising it can require a quadratic distance matrix. Keep the default for Giraffe. A limit of zero drops all distances, and `--no-nested-distance` is intended for other tasks such as haplotype sampling.
