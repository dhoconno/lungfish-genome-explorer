#!/usr/bin/env python3
"""Package an arm64 vg and its recursive Mach-O dependencies for local use."""

import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys


def capture(*args):
    return subprocess.check_output(args, text=True).strip()


def libraries(path):
    lines = capture(OTOOL, "-L", path).splitlines()[1:]
    return [line.strip().split(" (compatibility")[0] for line in lines]


def search_paths(path):
    commands = capture(OTOOL, "-l", path)
    return re.findall(r"cmd LC_RPATH\s+cmdsize \d+\s+path (.*?) \(offset", commands)


def resolve_library(owner, name, root, directories):
    candidates = [Path(name)] if name.startswith("/") else [
        directory / Path(name).name for directory in (owner.parent, *directories)
    ]
    for candidate in candidates:
        if candidate.is_file() and root in candidate.resolve().parents:
            return candidate.resolve()
    raise RuntimeError(f"Unexpected dependency {name} in {owner}")


def sign_and_verify(path):
    subprocess.run(
        ["/usr/bin/codesign", "--force", "-s", "-", "--timestamp=none", path], check=True
    )
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", path], check=True)
    if capture(LIPO, "-archs", path) != "arm64":
        raise RuntimeError(f"Expected arm64 in {path}")


def package(root):
    src = root / "vg-v1.79.0"
    directories = [src / "lib", root / ".pixi/envs/default/lib"]
    target = root / "dist"
    target.mkdir()
    (target / "lib").mkdir()
    (target / "bin").mkdir()
    executable = target / "bin/vg"
    sources = {executable: src / "bin/vg"}
    queue = [executable]
    manifest = {}
    while queue:
        dest = queue.pop()
        original = sources[dest]
        if dest == executable:
            flags = ["-add_rpath", "@executable_path/../lib"]
            loads = libraries(original)
        else:
            flags = ["-id", "@rpath/" + dest.name]
            # otool lists a dylib's own install name first.
            loads = libraries(original)[1:]
        for path in search_paths(original):
            if path.startswith("/"):
                flags += ["-delete_rpath", path]
        for name in loads:
            if name.startswith(SYSTEM_PATHS):
                continue
            source = resolve_library(original, name, root, directories)
            out = target / "lib" / Path(name).name
            if out not in sources:
                sources[out] = source
                queue.append(out)
            elif sources[out] != source:
                raise RuntimeError(f"Library collision for {name}")
            new_name = "@rpath/" + out.name
            if name != new_name:
                flags += ["-change", name, new_name]

        shutil.copy2(original, dest)
        dest.chmod(0o755)
        subprocess.run([INSTALL_NAME_TOOL, *flags, dest], check=True)
        sign_and_verify(dest)
        manifest[str(dest.relative_to(target))] = {
            "sha256": hashlib.sha256(dest.read_bytes()).hexdigest(),
            "from": str(original.relative_to(root)),
            "loads": libraries(dest),
            "rpaths": search_paths(dest),
        }

    for path, record in manifest.items():
        if any(name.startswith("/") for name in record["rpaths"]):
            raise RuntimeError(f"Absolute search path in {path}")
        for name in record["loads"]:
            if name.startswith(SYSTEM_PATHS):
                continue
            if not name.startswith("@rpath/") or "lib/" + Path(name).name not in manifest:
                raise RuntimeError(f"Unresolved library {name} in {path}")

    (target / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    shutil.copy2(src / "LICENSE", target / "LICENSE")


if __name__ == "__main__":
    SYSTEM_PATHS = ("/usr/lib/", "/System/Library/")
    OTOOL = capture("xcrun", "--find", "otool")
    LIPO = capture("xcrun", "--find", "lipo")
    INSTALL_NAME_TOOL = capture("xcrun", "--find", "install_name_tool")
    package(Path(sys.argv[1]).resolve(strict=True))
