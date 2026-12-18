#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Prepare an LGE Giraffe cache from a GBZ on an offline build host."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile


VERSION = "1.79.0"
WORKFLOWS = {"shortread": "sr-giraffe", "longread": "lr-giraffe"}


def digest(path):
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_size == 0:
        raise ValueError(f"Expected a nonempty regular file at {path}")
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            sha.update(block)
    return sha.hexdigest()


def save(path, record):
    with path.open("x", encoding="utf-8") as stream:
        json.dump(record, stream, indent=2, sort_keys=True)
        stream.write("\n")


def index_commands(vg, graph, group, threads, snarl_limit):
    if snarl_limit is None:
        return [[
            str(vg), "autoindex", "--no-guessing", "-G", str(graph),
            "-w", WORKFLOWS[group], "-p", "graph", "-t", str(threads), "-T", ".",
        ]]

    # vg 1.79.0 autoindex cannot take an explicit .dist input. Use the
    # matching presets from src/index_registry.cpp and pass our own -d.
    preset = ["-k", "29", "-w", "11"] if group == "shortread" else ["-k", "31", "-w", "50", "-W"]
    return [
        [str(vg), "index", "-t", str(threads), "--snarl-limit", str(snarl_limit),
         "-j", "graph.dist", str(graph)],
        [str(vg), "minimizer", "-t", str(threads), *preset, "-d", "graph.dist",
         "-o", f"graph.{group}.withzip.min", "-z", f"graph.{group}.zipcodes", str(graph)],
    ]


def build(graph, vg, output, group, threads, snarl_limit=None, expected_graph_sha256=None):
    # The vg index parser uses a signed int. Zero would omit distances.
    if snarl_limit is not None and not 1 <= snarl_limit <= 2147483647:
        raise ValueError("Use a positive --snarl-limit of at most 2147483647")
    if threads < 1:
        raise ValueError("Use at least one thread")
    graph = graph.resolve(strict=True)
    vg = vg.resolve(strict=True)
    tool_hash = digest(vg)
    probe = [str(vg), "version", "-s"]
    version = subprocess.check_output(probe, text=True).strip()
    if version != "v" + VERSION:
        raise ValueError(f"Expected vg v{VERSION}, got {version!r}")
    with graph.open("rb") as stream:
        if stream.read(4) != b"GBZ ":
            raise ValueError("Expected an uncompressed GBZ archive")
    graph_hash = digest(graph)
    if expected_graph_sha256 is not None and graph_hash != expected_graph_sha256.lower():
        raise ValueError(f"GBZ SHA-256 mismatch. Found {graph_hash}")
    output.mkdir(parents=True, exist_ok=True)
    destination = output / f".vg-{VERSION}-{graph_hash}-{group}"
    if os.path.lexists(destination):
        raise FileExistsError(f"Cache already exists at {destination}")

    # Work on the same filesystem as the destination. Only the three exact
    # sidecars go into the cache. Neither existing indexes nor reads are inputs.
    commands = index_commands(vg, graph, group, threads, snarl_limit)
    with tempfile.TemporaryDirectory(prefix=".building-vg-", dir=output) as tmp:
        work = Path(tmp)
        for command in commands:
            subprocess.run(command, cwd=work, check=True)
        if digest(graph) != graph_hash or digest(vg) != tool_hash:
            raise ValueError("GBZ or vg changed during indexing")
        cache = work / "cache"
        cache.mkdir()
        files = {}
        for name in ("graph.dist", f"graph.{group}.withzip.min", f"graph.{group}.zipcodes"):
            sidecar = work / name
            files[name] = digest(sidecar)
            sidecar.rename(cache / name)

        # Keep the Swift PanGiraffeIndex.Manifest separate from build details.
        save(cache / "index.json", {
            "graphSHA256": graph_hash, "vgVersion": VERSION,
            "presetGroup": group, "files": files,
        })
        save(cache / "build.json", {
            "graphSHA256": graph_hash, "vgSHA256": tool_hash,
            "vgVersion": version, "argv": [probe, *commands], "snarlLimit": snarl_limit,
            "workingDirectory": "new empty temporary directory for indexing",
        })
        if os.path.lexists(destination):
            raise FileExistsError(f"Cache already exists at {destination}")
        cache.rename(destination)
    return destination


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gbz", required=True, type=Path)
    parser.add_argument("--vg", required=True, type=Path, help="Path to the vg 1.79.0 executable")
    parser.add_argument("--output", required=True, type=Path, help="Parent of the hidden cache directory")
    parser.add_argument("--group", required=True, choices=WORKFLOWS)
    parser.add_argument("--threads", type=int, default=4)
    parser.add_argument("--snarl-limit", type=int, help="Use hub labeling above this positive size")
    parser.add_argument("--expected-graph-sha256", help="Reject a GBZ that differs from this SHA-256")
    args = parser.parse_args()
    try:
        print(build(args.gbz, args.vg, args.output, args.group, args.threads,
                    args.snarl_limit, args.expected_graph_sha256))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Index build failed: {error}\n")


if __name__ == "__main__":
    main()
