#!/usr/bin/env python3
"""Refresh the built-in primer scheme bundles from pinned upstream commits.

The built-in schemes live in Sources/LungfishWorkflow/Resources/PrimerSchemes, one
``.lungfishprimers`` folder each. This script writes them from

1. the PrimalScheme catalogue, quick-lab/primerschemes at a pinned commit (every entry
   except the two in EXCLUDED, and except the four ARTIC SARS-CoV-2 versions LGE already
   ships under its own names, which get the catalogue id as an alias),
2. the PHA4GE registry, pha4ge/primer-schemes at a pinned commit (only the versions the
   catalogue lacks, Midnight V1 again as an alias of LGE's own bundle),
3. two schemes from other repositories (Zaire Ebola V3, Zika Asian V1), and
4. the eight bundles LGE shipped before, which keep their BED and gain the reference
   sequence and an upstream record.

It checks every file against the checksum upstream publishes (catalogue md5, PHA4GE
sha256, git blob ids of the other repositories), copies BED and FASTA unchanged (the BED
is renamed from primer.bed to primers.bed), and writes manifest.json and PROVENANCE.md with
the authors, licence and pinned link. It refuses a scheme whose BED LGE's downsampler
cannot read. It writes primer-schemes.lock.json (each source's commit and the SHA-256 of
every file) and prints what changed against the previous lock.

Usage:
    scripts/primer-schemes/refresh-primalscheme.py [--commit SHA] [--tarball PATH]
        [--pha4ge-commit SHA] [--pha4ge-tarball PATH] [--extras DIR] [--output DIR] [--lock PATH]
    scripts/primer-schemes/refresh-primalscheme.py --check

Without --tarball the catalogue tarball is downloaded from codeload.github.com for the
commit, and likewise for PHA4GE and for files missing from --extras. --check reads only
the repository: it recomputes every file's SHA-256 against the lock and lists folders the
lock does not hold. Stdlib only. Run with python3 -I.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import re
import shutil
import statistics
import sys
import tarfile
import tempfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[2]
DEFAULT_OUTPUT = ROOT / "Sources/LungfishWorkflow/Resources/PrimerSchemes"
DEFAULT_LOCK = ROOT / "scripts/primer-schemes/primer-schemes.lock.json"
SCRIPT_NAME = "scripts/primer-schemes/refresh-primalscheme.py"
USER_AGENT = "lge-refresh-primalscheme/1"

QUICK_LAB = "quick-lab/primerschemes"
PHA4GE = "pha4ge/primer-schemes"
QUICK_LAB_COMMIT = "3e35883415426e82b7794b7352c154ad908c5133"
PHA4GE_COMMIT = "2d25c497c88392fef6235afec28d32889ef0aea4"
# Tarball SHA-256 values seen when the pins were set. GitHub does not promise byte-stable
# tarballs, so a different value is a warning. The per-file checksums are the check.
KNOWN_TARBALLS = {
    QUICK_LAB_COMMIT: "3e0eb920945db0c26f818ee46f6d429ceda57b6cd43f3b16fe33361a21a53095",
    PHA4GE_COMMIT: "36ec543abdfd910af6be6f445763b913589edf8857aa5f5bf231f05058645b3e",
}

# Catalogue entries LGE does not ship, with the reason (D2 section 7).
EXCLUDED = {
    "artic-training-lhf/600/v1.0.0": "a synthetic target for ARTIC workshops",
    "yale-powassan-virus/400/v1.0.0": "its RIGHT primers start after they end, and it names the West Nile taxon",
}

# Registry ids whose coordinates match a bundle LGE already ships row for row (D2 section 5).
# The registry entry becomes that bundle's alias instead of a second copy.
ALIASES = {
    "artic-sars-cov-2/400/v3.0.0": "ARTIC-nCoV-2019-V3",
    "artic-sars-cov-2/400/v4.0.0": "ARTIC-SARS-CoV-2-V4",
    "artic-sars-cov-2/400/v4.1.0": "ARTIC-SARS-CoV-2-V4.1",
    "artic-sars-cov-2/400/v5.3.2": "ARTIC-SARS-CoV-2-V5.3.2",
    "midnight-sars-cov-2/1200/v1.0.0": "Midnight-1200-V1",
}

# The reference sequence of the eight bundles LGE shipped before: MN908947.3 from the
# catalogue's ARTIC V5.3.2 entry. Its sequence (header and line breaks aside) hashes to the
# value build-primer-bundle.swift recorded from NCBI for MN908947.3 and NC_045512.2.
LOCAL_REFERENCE_SOURCE = "artic-sars-cov-2/400/v5.3.2"
MN908947_SEQUENCE_SHA256 = "7d5621cd3b3e498d0c27fcca9d3d3c5168c7f3d3f9776f3005c7011bd90068ca"

# NCBI taxonomy names of the taxa the pinned registries name (esummary, 2026-12-13).
TAXON_NAMES = {
    10244: "Monkeypox virus", 10407: "Hepatitis B virus", 11053: "Dengue virus type 1",
    11060: "Dengue virus type 2", 11069: "Dengue virus type 3", 11070: "Dengue virus type 4",
    11082: "West Nile virus", 11089: "Yellow fever virus", 11234: "Measles morbillivirus",
    11250: "Human respiratory syncytial virus", 11320: "Influenza A virus", 12080: "Poliovirus 1",
    12083: "Poliovirus 2", 12086: "Poliovirus 3", 122929: "Norovirus GII", 12637: "Dengue virus",
    1313: "Streptococcus pneumoniae", 1335626: "Middle East respiratory syndrome-related coronavirus",
    1570291: "Ebola virus", 1678145: "Rocahepevirus ratti", 1714621: "Borna disease virus 1",
    1773: "Mycobacterium tuberculosis", 1980456: "Orthohantavirus andesense", 208726: "Human hepatitis A virus",
    2697049: "Severe acute respiratory syndrome coronavirus 2", 291484: "Hepatitis E virus",
    3044781: "Orthoebolavirus", 3052458: "Orthoebolavirus bundibugyoense",
    3052505: "Orthomarburgvirus marburgense", 35511: "Jamestown Canyon virus", 36420: "H1N1 swine influenza virus",
    37124: "Chikungunya virus", 41857: "Influenza A virus H3N2",
    470424: "Human hepatitis A virus Hu/Arizona/HAS-15/1979", 5833: "Plasmodium falciparum",
    666: "Vibrio cholerae", 85708: "Porcine circovirus 2", 1515699: "miscellaneous sequences",
}

LICENSES = {
    "CC-BY-4.0": ("Creative Commons Attribution 4.0 International", "https://creativecommons.org/licenses/by/4.0/"),
    "CC-BY-SA-4.0": ("Creative Commons Attribution-ShareAlike 4.0 International",
                     "https://creativecommons.org/licenses/by-sa/4.0/"),
    "MIT": ("MIT License", "https://opensource.org/license/mit"),
    "AGPL-3.0-only": ("GNU Affero General Public License version 3", "https://www.gnu.org/licenses/agpl-3.0.html"),
}

# Schemes from other repositories, each file pinned by its git blob id at the commit.
EXTRAS = [
    {
        "name": "ARTIC-ZaireEbola-V3",
        "display_name": "ARTIC Zaire Ebola V3",
        "registry": "artic-network/primer-schemes",
        "commit": "e6ddb7c4a21a65e1e4ae3c21129f9d08c2cac12f",
        "id": "ZaireEbola/V3",
        "folder": "artic-primer-schemes",
        "bed": ("ZaireEbola/V3/ZaireEbola.primer.bed", "ZaireEbola.primer.bed", "83ef9ad4025e4ada7d3333d37f30b863cee42394"),
        "reference": ("ZaireEbola/V3/ZaireEbola.reference.fasta", "ZaireEbola.reference.fasta",
                      "b26c32d555b89cc530376d78c0fc1a3c7fc01b37"),
        "license_file": None,
        "license": "CC-BY-4.0",
        "authors": ["ARTIC Network"],
        "citations": ["Quick J, et al. Real-time, portable genome sequencing for Ebola surveillance. Nature 2016;530:228-232."],
        "organism": "Ebola virus",
        "description": "ARTIC Network tiling scheme for Zaire ebolavirus (Ebov-10-Pan), version 3.",
        "rename": None,
        # Upstream's reference holds ten genomes and the BED names only the first. Reads from
        # a closer genome would map there and miss every amplicon, so only that record ships.
        "reference_records_named_by_bed": True,
    },
    {
        "name": "ZiBRA-ZikaAsian-V1",
        "display_name": "ZiBRA Zika Asian V1",
        "registry": "zibraproject/zika-pipeline",
        "commit": "233b141055044aa40fb9dbd96b1f0ad96e05ea4a",
        "id": "schemes/ZikaAsian/V1",
        "folder": "zika-pipeline",
        "bed": ("schemes/ZikaAsian/V1/ZikaAsian.scheme.bed", "ZikaAsian.scheme.bed", "c5a43584cb6c355faea667edea3774a72c8d5349"),
        "reference": ("schemes/ZikaAsian/V1/ZikaAsian.reference.fasta", "ZikaAsian.reference.fasta",
                      "5e03e7102ccd186f630d53cd39a6bc7afa6039a1"),
        "license_file": ("LICENSE", "LICENSE", "36b9c3d4146b3d5984d5880e6fba0b5586829172", "LICENSE-MIT.txt"),
        "license": "MIT",
        "authors": ["Nick Loman", "the ZiBRA Project"],
        "citations": ["Quick J, et al. Multiplex PCR method for MinION and Illumina sequencing of Zika and other virus "
                      "genomes directly from clinical samples. Nat Protoc 2017;12:1261-1276."],
        "organism": "Zika virus",
        "description": "ZiBRA project 400 bp tiling scheme for Asian-lineage Zika virus, version 1.",
        # Upstream names primers 400_<n>_out_L and 400_<n>_out_R, which no LGE reader pairs.
        "rename": (re.compile(r"^400_(\d+)_out_([LR])$"), "ZikaAsian_{0}_{1}"),
        "reference_records_named_by_bed": False,
    },
]

VARSKIP_LICENSE = ("nebiolabs/VarSkip", "92d6ab662335851e617531e7bc6b3e194fc2633f", "LICENSE", "varskip/LICENSE",
                   "0ad25db4bd1d86c452db3f9602ccdbe172438f52", "LICENSE-AGPL-3.0.txt")

# The eight bundles LGE shipped before F10. Each keeps its primers.bed. `alias` names the
# registry entry its coordinates match. The others carry their maker's terms.
LOCAL = {
    "ARTIC-nCoV-2019-V3": {"alias": (QUICK_LAB, "artic-sars-cov-2/400/v3.0.0")},
    "ARTIC-SARS-CoV-2-V4": {"alias": (QUICK_LAB, "artic-sars-cov-2/400/v4.0.0")},
    "ARTIC-SARS-CoV-2-V4.1": {"alias": (QUICK_LAB, "artic-sars-cov-2/400/v4.1.0")},
    "ARTIC-SARS-CoV-2-V5.3.2": {"alias": (QUICK_LAB, "artic-sars-cov-2/400/v5.3.2")},
    "Midnight-1200-V1": {"alias": (PHA4GE, "midnight-sars-cov-2/1200/v1.0.0")},
    "NEB-VarSkip-vss1": {"maker": {
        "registry": "nebiolabs/VarSkip", "commit": VARSKIP_LICENSE[1], "id": "neb_vss1a", "license": "AGPL-3.0-only",
        "license_note": "The licence of nebiolabs/VarSkip, which holds NEB's primer files. LGE's BED is the copy "
                        "nf-core/test-datasets serves, which shares 147 of its 148 rows with neb_vss1a.primer.bed.",
        "authors": ["New England Biolabs"], "url": "https://github.com/nebiolabs/VarSkip/tree/" + VARSKIP_LICENSE[1]}},
    "NEB-VarSkip-Long-vsl1": {"maker": {
        "registry": "nebiolabs/VarSkip", "commit": VARSKIP_LICENSE[1], "id": "neb_vsl1a", "license": "AGPL-3.0-only",
        "license_note": "The licence of nebiolabs/VarSkip, which holds NEB's primer files. LGE's BED is the copy "
                        "nf-core/test-datasets serves, whose 50 rows are all in neb_vsl1a.primer.bed.",
        "authors": ["New England Biolabs"], "url": "https://github.com/nebiolabs/VarSkip/tree/" + VARSKIP_LICENSE[1]}},
    "QIASeqDIRECT-SARS2": {"maker": {
        "registry": "QIAGEN", "commit": None, "id": None, "license": None,
        "license_note": "No licence published by QIAGEN.",
        "authors": ["QIAGEN N.V."], "url": None}},
}


class RefreshError(RuntimeError):
    """A check failed. The message names the scheme and the file."""


# ---------------------------------------------------------------- checksums and downloads

def digest(data: bytes, algorithm: str) -> str:
    return hashlib.new(algorithm, data).hexdigest()


def git_blob_id(data: bytes) -> str:
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def download(url: str, destination: pathlib.Path) -> None:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=120) as response, destination.open("wb") as handle:
        shutil.copyfileobj(response, handle)
    print(f"downloaded {url}", file=sys.stderr)


def extract(tarball: pathlib.Path, registry: str, commit: str, workdir: pathlib.Path) -> pathlib.Path:
    """Extracts a codeload tarball and returns its single top folder."""
    seen = digest(tarball.read_bytes(), "sha256")
    known = KNOWN_TARBALLS.get(commit)
    if known and known != seen:
        print(f"warning: the {registry} tarball for {commit} hashes to {seen}, not {known}. The file checksums decide.",
              file=sys.stderr)
    target = workdir / registry.replace("/", "_")
    target.mkdir(parents=True)
    with tarfile.open(tarball) as archive:
        archive.extractall(target, filter="data")
    tops = [path for path in target.iterdir() if path.is_dir()]
    if len(tops) != 1:
        raise RefreshError(f"the {registry} tarball holds {len(tops)} top folders, not 1")
    return tops[0]


def obtain_tarball(registry: str, commit: str, given: str | None, workdir: pathlib.Path) -> tuple[pathlib.Path, str]:
    url = f"https://codeload.github.com/{registry}/tar.gz/{commit}"
    if given:
        path = pathlib.Path(given)
    else:
        path = workdir / f"{registry.replace('/', '_')}-{commit}.tar.gz"
        download(url, path)
    return path, url


# ---------------------------------------------------------------- the downsampler's BED rules

SPEC_PREFIX = re.compile(r"^[A-Za-z0-9-]+$")


def spec_name(name: str):
    """(prefix, amplicon number, side) for an ARTIC spec name, as AmpliconPrimerName reads it, else None."""
    parts = name.split("_")
    if len(parts) < 3:
        return None
    prefix, number, side, tail = parts[0], parts[1], parts[2], parts[3:]
    if not SPEC_PREFIX.match(prefix) or not (number.isascii() and number.isdigit()):
        return None
    if side not in ("LEFT", "RIGHT", "PROBE"):
        return None
    version_two = len(tail) == 1 and tail[0].isascii() and tail[0].isdigit()
    version_one = all(part[:3] in ("alt", "ALT") and (part[3:] == "" or (part[3:].isascii() and part[3:].isdigit()))
                      for part in tail)
    if not (version_one or version_two):
        return None
    return prefix, int(number), side


def older_rule(name: str):
    """The amplicon before the last _LEFT, else the last _RIGHT, and the side, as AmpliconPrimerScheme reads it."""
    left = name.rfind("_LEFT")
    if left >= 0:
        return name[:left], "LEFT"
    right = name.rfind("_RIGHT")
    if right >= 0:
        return name[:right], "RIGHT"
    return None


def alternate_base(name: str):
    """`X` for an alternate's amplicon name `X-2` (a dash and one or two digits), as AmpliconPrimerBEDRows reads it."""
    dash = name.rfind("-")
    tail = name[dash + 1:]
    if dash > 0 and 1 <= len(tail) <= 2 and tail.isascii() and tail.isdigit():
        return name[:dash]
    return None


def read_bed(text: str, label: str) -> dict:
    """The primer and amplicon counts, the contigs and the median amplicon length of a BED, read with the rules of
    AmpliconPrimerBEDRows. Raises RefreshError with the downsampler's words when it would refuse the BED."""
    lines = []
    for number, raw in enumerate(re.split(r"\r\n|\n|\r", text), start=1):
        line = raw[:-1] if raw.endswith("\r") else raw
        if line.strip(" \t") == "" or line.startswith("#"):
            continue
        fields = line.split("\t")
        if not 4 <= len(fields) <= 8:
            raise RefreshError(f"Line {number} of {label} has {len(fields)} columns. A primer BED line has 4 to 8.")
        try:
            start, end = int(fields[1]), int(fields[2])
        except ValueError:
            start, end = -1, -1
        if start < 0 or end < start:
            raise RefreshError(f"Line {number} of {label} does not give a start and an end in columns 2 and 3.")
        lines.append((number, fields, start, end))
    names = [spec_name(fields[3]) for _, fields, _, _ in lines]
    amplicons: dict = {}
    if all(names):
        for (_, fields, start, end), (prefix, amplicon, side) in zip(lines, names):
            if side == "PROBE":
                continue
            entry = amplicons.setdefault((fields[0], str(amplicon)), {"prefixes": set(), "LEFT": [], "RIGHT": []})
            entry["prefixes"].add(prefix)
            entry[side].append((start, end))
    else:
        rows = []
        for number, fields, start, end in lines:
            rule = older_rule(fields[3])
            if rule is None:
                if "_PROBE" in fields[3]:
                    continue
                raise RefreshError(f"Line {number} of {label} names primer {fields[3]}, which holds neither _LEFT nor _RIGHT.")
            rows.append((fields[0], rule[0], rule[1], start, end))
        sides: dict = {}
        for contig, amplicon, side, _, _ in rows:
            sides.setdefault((contig, amplicon), set()).add(side)
        one_sided = any(len(found) < 2 for found in sides.values())
        for contig, amplicon, side, start, end in rows:
            key = (contig, amplicon)
            base = alternate_base(amplicon)
            if one_sided and base is not None and (contig, base) in sides:
                key = (contig, base)
            entry = amplicons.setdefault(key, {"prefixes": set(), "LEFT": [], "RIGHT": []})
            entry[side].append((start, end))
    lengths = []
    for (contig, key), entry in amplicons.items():
        if not entry["LEFT"] or not entry["RIGHT"]:
            raise RefreshError(f"Amplicon {key} on {contig} in {label} needs both a LEFT and a RIGHT primer.")
        lengths.append(max(end for _, end in entry["RIGHT"]) - min(start for start, _ in entry["LEFT"]))
    if not amplicons:
        raise RefreshError(f"{label} names no primers.")
    return {
        "primers": sum(len(entry["LEFT"]) + len(entry["RIGHT"]) for entry in amplicons.values()),
        "amplicons": len(amplicons),
        "contigs": sorted({contig for contig, _ in amplicons}),
        "median_length": int(statistics.median(lengths)),
    }


def read_fasta(data: bytes) -> list[tuple[str, int]]:
    """Each record's first header word and its sequence length."""
    records: list[list] = []
    for raw in data.decode("utf-8", errors="replace").splitlines():
        if raw.startswith(">"):
            words = raw[1:].split()
            records.append([words[0] if words else "", 0])
        elif records:
            records[-1][1] += len("".join(raw.split()))
    return [(name, length) for name, length in records]


def fasta_records(data: bytes, keep: set[str]) -> bytes:
    """The records whose first header word is in `keep`, bytes unchanged."""
    out, keeping = [], False
    for line in data.splitlines(keepends=True):
        if line.startswith(b">"):
            words = line[1:].split()
            keeping = bool(words) and words[0].decode() in keep
        if keeping:
            out.append(line)
    return b"".join(out)


def sequence_sha256(data: bytes) -> str:
    body = b"".join(b"".join(line.split()) for line in data.splitlines() if not line.startswith(b">"))
    return digest(body, "sha256")


def spdx(text: str | None) -> str | None:
    if not text:
        return None
    normalised = text.strip().upper().replace(" ", "-")
    for key in LICENSES:
        if normalised == key.upper():
            return key
    raise RefreshError(f"licence {text!r} has no entry in LICENSES. Add its name and link.")


# PHA4GE names a few organisms by a short name with no taxon id. The pickers group by organism, so these take the NCBI
# taxonomy name the catalogue uses for the same organism.
PHA4GE_ORGANISM_NAMES = {"sars-cov-2": "Severe acute respiratory syndrome coronavirus 2"}


def organism(taxids) -> str:
    names = []
    for taxid in taxids:
        if int(taxid) not in TAXON_NAMES:
            raise RefreshError(f"taxon {taxid} has no name in TAXON_NAMES. Add the NCBI taxonomy name.")
        names.append(TAXON_NAMES[int(taxid)])
    return " and ".join(dict.fromkeys(names))


# ---------------------------------------------------------------- bundle writing

def reference_block(data: bytes) -> dict:
    return {
        "path": "reference.fasta",
        "sha256": digest(data, "sha256"),
        "contigs": [{"name": name, "length": length} for name, length in read_fasta(data)],
    }


def write_json(path: pathlib.Path, value: dict) -> None:
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def licence_line(license_id: str | None, note: str | None) -> str:
    if license_id is None:
        return note or "No licence published."
    name, link = LICENSES[license_id]
    return f"{name} ({license_id}), {link}"


def provenance_text(scheme: dict) -> str:
    """PROVENANCE.md of a registry or other-repository bundle. Tables carry the facts."""
    catalogue = scheme["catalogue"]
    rows = [
        ("Scheme", catalogue.get("id") or scheme["name"]),
        ("Source", catalogue["registry"]),
        ("Commit", catalogue.get("commit") or "not applicable"),
        ("Link", catalogue.get("url") or "not applicable"),
        ("Status upstream", catalogue.get("status") or "not stated"),
        ("Authors", ", ".join(catalogue.get("authors") or []) or "not stated"),
        ("Citations", " ".join(catalogue.get("citations") or []) or "none given"),
        ("Licence", licence_line(catalogue.get("license"), catalogue.get("license_note"))),
        ("Written by", SCRIPT_NAME),
    ]
    lines = [f"# PROVENANCE - {scheme['display_name']}", "", "| Field | Value |", "|---|---|"]
    lines += [f"| {key} | {value} |" for key, value in rows]
    lines += ["", "## Files", "", "| File in this bundle | Upstream file | Changed | SHA-256 |", "|---|---|---|---|"]
    for row in scheme["files"]:
        lines.append(f"| {row['file']} | {row['upstream']} | {row['change']} | `{row['sha256']}` |")
    lines += ["", "## Licence", ""]
    if catalogue.get("license") in ("CC-BY-4.0", "CC-BY-SA-4.0"):
        name, link = LICENSES[catalogue["license"]]
        lines.append(f"The primer and reference files are licensed under the {name} licence ({link}) by the authors above. "
                     "The Lungfish Genome Explorer (LGE) MIT licence does not cover them. The licence's disclaimer of "
                     "warranties and limitation of liability (section 5) apply.")
        if catalogue.get("license") == "CC-BY-SA-4.0" and not catalogue.get("unmodified"):
            lines.append("")
            lines.append("A file marked as changed above is a modified copy, shared under the same licence.")
    elif catalogue.get("license") == "MIT":
        lines.append("The upstream files are under the MIT License. Its copyright and permission notice is "
                     "LICENSE-MIT.txt in this bundle.")
    lines.append("")
    return "\n".join(lines)


def write_bundle(output: pathlib.Path, scheme: dict, files: dict[str, bytes]) -> None:
    folder = output / f"{scheme['name']}.lungfishprimers"
    if folder.exists():
        shutil.rmtree(folder)
    folder.mkdir(parents=True)
    for name, data in files.items():
        (folder / name).write_bytes(data)
    write_json(folder / "manifest.json", scheme["manifest"])
    (folder / "PROVENANCE.md").write_text(provenance_text(scheme), encoding="utf-8")


def manifest(name, display_name, description, organism_name, counts, size, version, source_url, reference, catalogue):
    value = {
        "schema_version": 2,
        "name": name,
        "display_name": display_name,
        "description": description,
        "organism": organism_name,
        "primer_count": counts["primers"],
        "amplicon_count": counts["amplicons"],
        "amplicon_size": size,
        "source": "built-in",
        "source_url": source_url,
        "version": version,
        "reference_fasta": reference,
        "catalogue": catalogue,
    }
    return {key: item for key, item in value.items() if item is not None}


def check_contigs(label: str, counts: dict, reference: dict) -> None:
    held = {contig["name"] for contig in reference["contigs"]}
    missing = [contig for contig in counts["contigs"] if contig not in held]
    if missing:
        raise RefreshError(f"{label} names contig {missing[0]}, which its reference does not hold.")


# ---------------------------------------------------------------- the registries

def quick_lab_schemes(root: pathlib.Path, commit: str) -> tuple[list[dict], dict]:
    """Bundles for the catalogue's entries, and every entry's record by id (for aliases)."""
    index = json.loads((root / "index.json").read_text(encoding="utf-8"))
    schemes, records = [], {}
    for scheme_name, sizes in sorted(index["primerschemes"].items()):
        for size, versions in sorted(sizes.items(), key=lambda item: int(item[0])):
            for version, entry in sorted(versions.items()):
                scheme_id = f"{scheme_name}/{size}/{version}"
                folder = root / "primerschemes" / scheme_name / size / version
                bed = (folder / "primer.bed").read_bytes()
                fasta = (folder / "reference.fasta").read_bytes()
                for label, data, key in (("primer.bed", bed, "primer_bed_md5"), ("reference.fasta", fasta, "reference_fasta_md5")):
                    if digest(data, "md5") != entry[key]:
                        raise RefreshError(f"{scheme_id}/{label} does not match the md5 in index.json ({entry[key]})")
                info = json.loads((folder / "info.json").read_text(encoding="utf-8"))
                url = f"https://github.com/{QUICK_LAB}/tree/{commit}/primerschemes/{scheme_id}"
                catalogue = {
                    "registry": QUICK_LAB, "commit": commit, "id": scheme_id, "status": entry["status"].lower(),
                    "license": spdx(entry["license"]), "authors": entry.get("authors") or [],
                    "citations": entry.get("citations") or [], "primer_bed_md5": entry["primer_bed_md5"],
                    "reference_fasta_md5": entry["reference_fasta_md5"], "url": url, "unmodified": True,
                    "aliases": [],
                }
                records[scheme_id] = {"catalogue": catalogue, "size": int(size), "fasta": fasta}
                if scheme_id in EXCLUDED or scheme_id in ALIASES:
                    continue
                name = scheme_id.replace("/", "-")
                counts = read_bed(bed.decode("utf-8"), f"{name}.lungfishprimers/primers.bed")
                reference = reference_block(fasta)
                check_contigs(name, counts, reference)
                schemes.append({
                    "name": name, "display_name": f"{scheme_name} {size} bp {version}", "catalogue": catalogue,
                    "manifest": manifest(name, f"{scheme_name} {size} bp {version}", info.get("description"),
                                         organism(entry.get("species") or []), counts, int(size), version, url,
                                         reference, catalogue),
                    "files": [
                        {"file": "primers.bed", "upstream": "primer.bed", "change": "no (renamed only)",
                         "sha256": digest(bed, "sha256")},
                        {"file": "reference.fasta", "upstream": "reference.fasta", "change": "no",
                         "sha256": digest(fasta, "sha256")},
                    ],
                    "payload": {"primers.bed": bed, "reference.fasta": fasta},
                })
    return schemes, records


def pha4ge_schemes(root: pathlib.Path, commit: str, quick_lab_ids: set[str]) -> tuple[list[dict], dict]:
    """Bundles for the PHA4GE versions the catalogue lacks, and their records by id."""
    index = json.loads((root / "index.json").read_text(encoding="utf-8"))
    schemes, records = [], {}
    for scheme_name, sizes in sorted(index["primerschemes"].items()):
        for size, versions in sorted(sizes.items(), key=lambda item: int(item[0])):
            for version, entry in sorted(versions.items()):
                scheme_id = f"{scheme_name}/{size}/{version}"
                if scheme_id in quick_lab_ids:
                    continue
                folder = root / "schemes" / scheme_name / size / version
                bed = (folder / "primer.bed").read_bytes()
                fasta = (folder / "reference.fasta").read_bytes()
                sums = entry["primer_scheme_checksums"]
                for label, data, key in (("primer.bed", bed, "primer_scheme_sha256"),
                                         ("reference.fasta", fasta, "reference_sequence_sha256")):
                    if digest(data, "sha256") != sums[key]:
                        raise RefreshError(f"PHA4GE {scheme_id}/{label} does not match the SHA-256 in index.json")
                info = json.loads((folder / "info.json").read_text(encoding="utf-8"))
                url = f"https://github.com/{PHA4GE}/tree/{commit}/schemes/{scheme_id}"
                authors = [person["primer_scheme_contributor_name"] for person in info.get("primer_scheme_contributor", [])]
                taxa = info.get("primer_scheme_target_organism", [])
                catalogue = {
                    "registry": PHA4GE, "commit": commit, "id": scheme_id,
                    "status": info.get("primer_scheme_development_status", "").lower() or None,
                    "license": spdx(info.get("primer_scheme_license")), "authors": authors,
                    "citations": info.get("citation") or [], "url": url, "unmodified": True,
                    "aliases": list(info.get("primer_scheme_identifier_alias") or []),
                }
                records[scheme_id] = {"catalogue": catalogue, "size": int(size), "fasta": fasta}
                if scheme_id in ALIASES:
                    continue
                name = scheme_id.replace("/", "-")
                counts = read_bed(bed.decode("utf-8"), f"{name}.lungfishprimers/primers.bed")
                reference = reference_block(fasta)
                check_contigs(name, counts, reference)
                organism_name = " and ".join(PHA4GE_ORGANISM_NAMES.get(taxon["primer_scheme_target_organism_name"],
                                                                     taxon["primer_scheme_target_organism_name"])
                                             for taxon in taxa) or None
                details = info.get("primer_scheme_details") or []
                schemes.append({
                    "name": name, "display_name": f"{scheme_name} {size} bp {version}", "catalogue": catalogue,
                    "manifest": manifest(name, f"{scheme_name} {size} bp {version}", details[0] if details else None,
                                         organism_name, counts, int(size), version, url, reference, catalogue),
                    "files": [
                        {"file": "primers.bed", "upstream": "primer.bed", "change": "no (renamed only)",
                         "sha256": digest(bed, "sha256")},
                        {"file": "reference.fasta", "upstream": "reference.fasta", "change": "no",
                         "sha256": digest(fasta, "sha256")},
                    ],
                    "payload": {"primers.bed": bed, "reference.fasta": fasta},
                })
    return schemes, records


# ---------------------------------------------------------------- other repositories

def pinned_file(extras: pathlib.Path | None, registry: str, commit: str, folder: str, spec: tuple,
                workdir: pathlib.Path) -> tuple[bytes, str]:
    """A file of another repository at a pinned commit, from --extras or downloaded, checked by git blob id."""
    path_in_repo, local_name, blob = spec[0], spec[1], spec[2]
    url = f"https://raw.githubusercontent.com/{registry}/{commit}/{path_in_repo}"
    candidate = extras / folder / local_name if extras else None
    if candidate is not None and candidate.is_file():
        data = candidate.read_bytes()
    else:
        target = workdir / f"{folder}-{local_name}"
        download(url, target)
        data = target.read_bytes()
    if git_blob_id(data) != blob:
        raise RefreshError(f"{registry} {path_in_repo} at {commit} has git blob id {git_blob_id(data)}, not {blob}")
    return data, url


def renamed_bed(bed: bytes, rename) -> bytes:
    pattern, template = rename
    out = []
    for line in bed.decode("utf-8").split("\n"):
        fields = line.split("\t")
        if len(fields) >= 4 and not line.startswith("#"):
            match = pattern.match(fields[3])
            if match:
                fields[3] = template.format(match.group(1), "LEFT" if match.group(2) == "L" else "RIGHT")
        out.append("\t".join(fields))
    return "\n".join(out).encode("utf-8")


def extra_schemes(extras: pathlib.Path | None, workdir: pathlib.Path) -> list[dict]:
    schemes = []
    for extra in EXTRAS:
        registry, commit = extra["registry"], extra["commit"]
        bed, _ = pinned_file(extras, registry, commit, extra["folder"], extra["bed"], workdir)
        fasta, _ = pinned_file(extras, registry, commit, extra["folder"], extra["reference"], workdir)
        name = extra["name"]
        label = f"{name}.lungfishprimers/primers.bed"
        bed_out, bed_change = bed, "no (renamed only)"
        if extra["rename"]:
            bed_out = renamed_bed(bed, extra["rename"])
            bed_change = "yes, column 4 renamed from 400_n_out_L and 400_n_out_R to ZikaAsian_n_LEFT and ZikaAsian_n_RIGHT"
        counts = read_bed(bed_out.decode("utf-8"), label)
        fasta_out, fasta_change = fasta, "no"
        if extra["reference_records_named_by_bed"]:
            fasta_out = fasta_records(fasta, set(counts["contigs"]))
            fasta_change = (f"yes, only the record the BED names ({', '.join(counts['contigs'])}) of the "
                            f"{len(read_fasta(fasta))} upstream records")
        reference = reference_block(fasta_out)
        check_contigs(name, counts, reference)
        payload = {"primers.bed": bed_out, "reference.fasta": fasta_out}
        files = [
            {"file": "primers.bed", "upstream": extra["bed"][0], "change": bed_change, "sha256": digest(bed_out, "sha256")},
            {"file": "reference.fasta", "upstream": extra["reference"][0], "change": fasta_change,
             "sha256": digest(fasta_out, "sha256")},
        ]
        if extra["license_file"]:
            data, _ = pinned_file(extras, registry, commit, extra["folder"], extra["license_file"], workdir)
            payload[extra["license_file"][3]] = data
            files.append({"file": extra["license_file"][3], "upstream": extra["license_file"][0], "change": "no",
                          "sha256": digest(data, "sha256")})
        url = f"https://github.com/{registry}/tree/{commit}/{extra['id']}"
        catalogue = {
            "registry": registry, "commit": commit, "id": extra["id"], "license": extra["license"],
            "authors": extra["authors"], "citations": extra["citations"], "url": url,
            "unmodified": bed_out == bed and fasta_out == fasta, "aliases": [],
        }
        size = int(round(counts["median_length"], -1))
        schemes.append({
            "name": name, "display_name": extra["display_name"], "catalogue": catalogue,
            "manifest": manifest(name, extra["display_name"], extra["description"], extra["organism"], counts, size,
                                 None, url, reference, catalogue),
            "files": files, "payload": payload,
        })
    return schemes


# ---------------------------------------------------------------- the bundles LGE shipped before

LOCAL_BEGIN = "<!-- refresh-primalscheme:begin -->"
LOCAL_END = "<!-- refresh-primalscheme:end -->"


def local_block(name: str, catalogue: dict, reference_sha256: str, quick_lab_commit: str) -> str:
    alias = catalogue.get("registry") in (QUICK_LAB, PHA4GE)
    rows = [
        ("reference.fasta", f"MN908947.3, copied unmodified from {QUICK_LAB} {LOCAL_REFERENCE_SOURCE} at "
                            f"{quick_lab_commit} (CC-BY-4.0, ARTIC Network). Its sequence hashes to the MN908947.3 and "
                            f"NC_045512.2 values above. SHA-256 `{reference_sha256}`"),
        ("Upstream record", f"{catalogue['registry']} {catalogue.get('id') or ''}".strip()),
        ("Same coordinates as", catalogue["id"] if alias else "no registry entry"),
        ("Status upstream", catalogue.get("status") or "not stated"),
        ("Authors", ", ".join(catalogue.get("authors") or []) or "not stated"),
        ("Licence of primers.bed", licence_line(catalogue.get("license"), catalogue.get("license_note"))),
        ("Link", catalogue.get("url") or "not applicable"),
        ("Written by", SCRIPT_NAME),
    ]
    lines = [LOCAL_BEGIN, "## Reference sequence and upstream record", "", "| Field | Value |", "|---|---|"]
    lines += [f"| {key} | {value} |" for key, value in rows]
    if catalogue.get("license") == "AGPL-3.0-only":
        lines += ["", "The licence text is LICENSE-AGPL-3.0.txt in this bundle, copied from nebiolabs/VarSkip at "
                  f"{VARSKIP_LICENSE[1]}. LGE ships primers.bed unmodified beside its own code as an aggregate."]
    lines.append(LOCAL_END)
    return "\n".join(lines) + "\n"


def refresh_local(output: pathlib.Path, records: dict, reference: bytes, varskip_license: bytes,
                  quick_lab_commit: str) -> list[str]:
    names = []
    block = reference_block(reference)
    for name, spec in LOCAL.items():
        folder = output / f"{name}.lungfishprimers"
        label = f"{name}.lungfishprimers/primers.bed"
        counts = read_bed((folder / "primers.bed").read_text(encoding="utf-8"), label)
        check_contigs(name, counts, block)
        if "alias" in spec:
            record = records[spec["alias"][1]]
            catalogue = dict(record["catalogue"])
            catalogue["unmodified"] = False
            catalogue["aliases"] = [spec["alias"][1]] + list(catalogue.get("aliases") or [])
            size = record["size"]
        else:
            maker = spec["maker"]
            catalogue = {key: maker[key] for key in ("registry", "commit", "id", "license", "license_note", "authors", "url")
                         if maker.get(key) is not None}
            catalogue["citations"] = []
            catalogue["aliases"] = []
            size = int(round(counts["median_length"], -1))
        path = folder / "manifest.json"
        value = json.loads(path.read_text(encoding="utf-8"))
        if value["primer_count"] != counts["primers"]:
            raise RefreshError(f"{name}: manifest primer_count {value['primer_count']} but the BED holds {counts['primers']}")
        value["schema_version"] = 2
        value["amplicon_size"] = size
        value["reference_fasta"] = block
        value["catalogue"] = catalogue
        write_json(path, value)
        (folder / "reference.fasta").write_bytes(reference)
        if catalogue.get("license") == "AGPL-3.0-only":
            (folder / VARSKIP_LICENSE[5]).write_bytes(varskip_license)
        provenance = (folder / "PROVENANCE.md").read_text(encoding="utf-8")
        if LOCAL_BEGIN in provenance:
            provenance = provenance[:provenance.index(LOCAL_BEGIN)].rstrip("\n") + "\n"
        provenance = provenance.rstrip("\n") + "\n\n" + local_block(name, catalogue, block["sha256"], quick_lab_commit)
        (folder / "PROVENANCE.md").write_text(provenance, encoding="utf-8")
        names.append(name)
    return names


# ---------------------------------------------------------------- lock, diff and check

def folder_files(folder: pathlib.Path) -> dict[str, str]:
    return {path.name: digest(path.read_bytes(), "sha256")
            for path in sorted(folder.iterdir()) if path.is_file() and not path.name.startswith(".")}


def bundle_entry(output: pathlib.Path, name: str, origin: str) -> dict:
    folder = output / f"{name}.lungfishprimers"
    value = json.loads((folder / "manifest.json").read_text(encoding="utf-8"))
    catalogue = value.get("catalogue") or {}
    return {"origin": origin, "id": catalogue.get("id"), "status": catalogue.get("status"),
            "license": catalogue.get("license"), "files": folder_files(folder)}


def lock_diff(previous: dict, current: dict) -> list[str]:
    before, after = previous.get("bundles", {}), current.get("bundles", {})
    lines = []
    for source, pin in sorted(current.get("sources", {}).items()):
        old = previous.get("sources", {}).get(source, {}).get("commit")
        if old != pin.get("commit"):
            lines.append(f"source {source}: {old or 'none'} -> {pin.get('commit')}")
    for name in sorted(set(after) - set(before)):
        lines.append(f"added {name} ({after[name].get('id') or after[name]['origin']})")
    for name in sorted(set(before) - set(after)):
        lines.append(f"removed {name}")
    for name in sorted(set(before) & set(after)):
        if before[name].get("status") != after[name].get("status"):
            lines.append(f"status {name}: {before[name].get('status')} -> {after[name].get('status')}")
        changed = sorted(file for file in set(before[name]["files"]) | set(after[name]["files"])
                         if before[name]["files"].get(file) != after[name]["files"].get(file))
        if changed:
            lines.append(f"changed {name}: {', '.join(changed)}")
    return lines or ["no change against the previous lock"]


def check(output: pathlib.Path, lock_path: pathlib.Path) -> list[str]:
    """Faults between the bundles on disk and the lock, empty when they agree."""
    lock = json.loads(lock_path.read_text(encoding="utf-8"))
    faults = []
    on_disk = {path.name[:-len(".lungfishprimers")] for path in output.iterdir() if path.suffix == ".lungfishprimers"}
    for name in sorted(on_disk - set(lock["bundles"])):
        faults.append(f"{name}.lungfishprimers is not in {lock_path.name}")
    for name, entry in sorted(lock["bundles"].items()):
        folder = output / f"{name}.lungfishprimers"
        if not folder.is_dir():
            faults.append(f"{name}.lungfishprimers is missing")
            continue
        files = folder_files(folder)
        for file in sorted(set(files) | set(entry["files"])):
            if files.get(file) != entry["files"].get(file):
                faults.append(f"{name}.lungfishprimers/{file} does not match {lock_path.name}")
    return faults


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--commit", default=QUICK_LAB_COMMIT, help="quick-lab/primerschemes commit")
    parser.add_argument("--tarball", help="the catalogue's codeload tarball for --commit, instead of downloading it")
    parser.add_argument("--pha4ge-commit", default=PHA4GE_COMMIT, help="pha4ge/primer-schemes commit")
    parser.add_argument("--pha4ge-tarball", help="the PHA4GE codeload tarball, instead of downloading it")
    parser.add_argument("--extras", type=pathlib.Path, help="folder of files fetched from the other repositories")
    parser.add_argument("--output", type=pathlib.Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--lock", type=pathlib.Path, default=DEFAULT_LOCK)
    parser.add_argument("--check", action="store_true", help="compare the bundles with the lock and change nothing")
    args = parser.parse_args(argv)

    if args.check:
        faults = check(args.output, args.lock)
        for fault in faults:
            print(fault, file=sys.stderr)
        if not faults:
            print(f"{args.output} matches {args.lock.name}")
        return 1 if faults else 0

    previous = json.loads(args.lock.read_text(encoding="utf-8")) if args.lock.is_file() else {}
    try:
        with tempfile.TemporaryDirectory(prefix="refresh-primalscheme-") as temp:
            workdir = pathlib.Path(temp)
            ql_tarball, ql_url = obtain_tarball(QUICK_LAB, args.commit, args.tarball, workdir)
            ph_tarball, ph_url = obtain_tarball(PHA4GE, args.pha4ge_commit, args.pha4ge_tarball, workdir)
            ql_root = extract(ql_tarball, QUICK_LAB, args.commit, workdir)
            ph_root = extract(ph_tarball, PHA4GE, args.pha4ge_commit, workdir)
            catalogue, ql_records = quick_lab_schemes(ql_root, args.commit)
            pha4ge, ph_records = pha4ge_schemes(ph_root, args.pha4ge_commit, set(ql_records))
            extras = extra_schemes(args.extras, workdir)
            reference = ql_records[LOCAL_REFERENCE_SOURCE]["fasta"]
            if sequence_sha256(reference) != MN908947_SEQUENCE_SHA256:
                raise RefreshError(f"{LOCAL_REFERENCE_SOURCE}/reference.fasta is not the MN908947.3 sequence LGE verified")
            varskip, _ = pinned_file(args.extras, VARSKIP_LICENSE[0], VARSKIP_LICENSE[1], "varskip",
                                     (VARSKIP_LICENSE[2], "LICENSE", VARSKIP_LICENSE[4]), workdir)
            sources = {
                QUICK_LAB: {"commit": args.commit, "tarball": ql_url, "tarball_sha256": digest(ql_tarball.read_bytes(), "sha256")},
                PHA4GE: {"commit": args.pha4ge_commit, "tarball": ph_url,
                         "tarball_sha256": digest(ph_tarball.read_bytes(), "sha256")},
            }
            for extra in EXTRAS:
                sources[extra["registry"]] = {"commit": extra["commit"]}
            sources[VARSKIP_LICENSE[0]] = {"commit": VARSKIP_LICENSE[1]}

            written: dict[str, str] = {}
            for origin, schemes in ((QUICK_LAB, catalogue), (PHA4GE, pha4ge), ("other repository", extras)):
                for scheme in schemes:
                    if scheme["name"] in written or scheme["name"] in LOCAL:
                        raise RefreshError(f"two schemes are named {scheme['name']}")
                    write_bundle(args.output, scheme, scheme["payload"])
                    written[scheme["name"]] = origin
            for name in refresh_local(args.output, {**ql_records, **ph_records}, reference, varskip, args.commit):
                written[name] = "built-in"
            for name, entry in previous.get("bundles", {}).items():
                stale = args.output / f"{name}.lungfishprimers"
                if name not in written and entry.get("origin") != "built-in" and stale.is_dir():
                    shutil.rmtree(stale)
            lock = {
                "schema": 1,
                "written_by": SCRIPT_NAME,
                "sources": sources,
                "excluded": EXCLUDED,
                "aliases": ALIASES,
                "bundles": {name: bundle_entry(args.output, name, origin) for name, origin in sorted(written.items())},
            }
    except RefreshError as error:
        print(f"refresh-primalscheme.py: {error}", file=sys.stderr)
        return 65
    write_json(args.lock, lock)
    for line in lock_diff(previous, lock):
        print(line)
    print(f"wrote {len(lock['bundles'])} bundles to {args.output} and {args.lock}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
