#!/bin/bash
# SPDX-License-Identifier: MIT
# Opt-in development check. Run after swift build --product lungfish-cli.
set -euo pipefail
if [ "$#" -ne 2 ]; then
    printf 'Usage: bash check-gbz.sh /path/Project.lungfish /path/Project.lungfish/Imports/Graph.lungfishpan\n' >&2
    exit 2
fi
project="$(cd "$1" && pwd -P)"
bundle="$(cd "$2" && pwd -P)"
cd "$(dirname "$0")/../.."
build="${SWIFT_BUILD_PRODUCTS:-$PWD/.build/debug}"
temp="$(mktemp -d)"
trap 'rm -f "$temp/benchmark"; rmdir "$temp"' EXIT
swiftc -O -swift-version 6 -package-name lungfish_genome_explorer \
    -target "$(uname -m)-apple-macosx26.0" -I "$build" -L "$build" -lLungfishCore -lLungfishPortable \
    Sources/LungfishIO/Storage/{DurableAtomicFileStore,FileSystemObjectIdentity,OwnedWorkDirectoryMarkerError}.swift \
    Sources/LungfishIO/Formats/GFA/*.swift Sources/LungfishIO/Formats/Pangenome/*.swift \
    Sources/LungfishIO/Compression/Gzip{ChildStream,Support}.swift \
    scripts/pangenome/GBZBenchmark.swift -o "$temp/benchmark"
DYLD_LIBRARY_PATH="$build" /usr/bin/time -l "$temp/benchmark" "$project" "$bundle"
