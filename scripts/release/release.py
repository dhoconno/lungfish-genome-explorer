#!/usr/bin/env python3
"""Coordinate one receipt-bound Lungfish release transaction."""

from __future__ import annotations

import argparse
from dataclasses import dataclass, replace
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import plistlib
from datetime import datetime, timezone
from typing import Any, Protocol


SCRIPT_DIR = Path(__file__).resolve().parent
PROJECT_ROOT = SCRIPT_DIR.parents[1]
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from release_identity import prepare_identity_plist, identity_plist, fork_contract, PublicIdentity
from bounded_process import run_bounded, timeout_words
from release_profiles import (ReleaseProfile, ProfileError, CERTIFICATE_POLICIES, default_profile_path,
                              load_release_profile as _load_profile, write_release_profile)
from developer_id import SigningIdentityError, select_from_keychain  # noqa: E402
from release_contract import load_contract  # noqa: E402
from release_version import ReleaseVersionError, release_version  # noqa: E402
from sparkle_yank import (  # noqa: E402
    FeedTarget,
    GitHubYankRunner,
    YankError,
    confirm_version,
    execute_yank,
    load_appcast_bytes,
    parse_appcast_items,
    plan_yank,
)
from gate_evidence import (EvidenceError, _descendant_pids, create_manifest,  # noqa: E402
                           deciding_unit_gate, find_full_evidence, find_unit_evidence, preview_unit_evidence,
                           full_evidence_results, live_gate_runs, package_test_folders,
                           local_gate_run, process_command_lines, related_live_gates, source_identity,
                           verify_manifest)
from release_cache_fingerprint import (  # noqa: E402
    CacheFingerprintError,
    CachePaths,
    cache_paths,
    collect_fingerprint_document,
)
from linux_executor import (  # noqa: E402
    ExecutorBuildError,
    app_record as linux_executor_record,
    build as build_linux_executor_stage,
    forbidden_findings as linux_executor_findings,
    missing_pins as missing_linux_executor_pins,
)
from release_repository import (  # noqa: E402
    RepositoryIdentity,
    RepositoryIdentityError,
    repository_identity_from_endpoints,
    resolve_repository_identity,
)
from release_xcode import XcodeSelectionError, resolve_developer_dir  # noqa: E402


MAX_JSON_BYTES = 2 * 1024 * 1024
MAX_METADATA_BYTES = 128 * 1024
CALVER = re.compile(r"^[1-9]\d{3}\.(?:[1-9]|1[0-2])\.[1-9]\d*$")
HEX_SHA256 = re.compile(r"^[0-9a-f]{64}$")
HEX_COMMIT = re.compile(r"^[0-9a-f]{40}$")
PUBLIC_SPARKLE_KEY = "FtnZIDTqGTwkglQR0z8iSgVvxvT26a05QB3cI4xQw/c="
COORDINATOR_CAPABILITY_ENV = "LUNGFISH_RELEASE_COORDINATOR_CAPABILITY"
# Q2. In recovery the coordinator names the candidate to the Sparkle floors, which
# check-sparkle-build-number.py reads, the builder's own floors included.
SPARKLE_RECOVERY_VERSION_ENV = "LUNGFISH_SPARKLE_RECOVERY_VERSION"
SPARKLE_RECOVERY_ENCLOSURE_ENV = "LUNGFISH_SPARKLE_RECOVERY_ENCLOSURE_URL"
RELEASE_PYTHON_ENV = "LUNGFISH_RELEASE_PYTHON"
PROFILE_FIELDS = frozenset(
    {"schemaVersion", "repository", "signingIdentity", "teamId", "notaryProfile"}
)


_METRICS_PATH: Path | None = None


def _record_timing(phase: str, seconds: float, exit_status: int | None) -> None:
    if _METRICS_PATH is None:
        return
    record = {"schemaVersion": 1, "phase": phase, "wallSeconds": round(seconds, 3),
              "exitStatus": exit_status, "recordedAt": datetime.now(timezone.utc).isoformat()}
    with _METRICS_PATH.open("a") as stream:
        stream.write(json.dumps(record, sort_keys=True) + "\n")


def _stop_process_group(process: Any, grace: float = 30.0) -> None:
    """Stop a child and everything it started: its process group, and every
    descendant in another session too (full-suite-gate.sh runs `swift test`
    in its own session). SIGTERM first, then SIGKILL after grace."""
    if process.poll() is not None:
        return
    descendants = _descendant_pids(process.pid)

    def signal_all(sig: int) -> None:
        try:
            os.killpg(process.pid, sig)
        except (ProcessLookupError, PermissionError):
            pass  # Already gone, or an exited leader macOS answers with EPERM.
        for pid in descendants:
            try:
                os.kill(pid, sig)
            except (ProcessLookupError, PermissionError):
                pass

    signal_all(signal.SIGTERM)
    try:
        process.wait(timeout=grace)
    except subprocess.TimeoutExpired:
        signal_all(signal.SIGKILL)
        process.wait()
    for pid in descendants:  # A descendant in its own session outlives its parent.
        try:
            os.kill(pid, 0)
        except (ProcessLookupError, PermissionError):
            continue
        try:
            os.kill(pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass


class ReleaseError(RuntimeError):
    pass


class UnitTierRed(ReleaseError):
    """The newest canonical unit-tier run on the candidate's code failed."""


class SigningSelectionError(ReleaseError):
    """The release profile does not pick exactly one usable Developer ID identity."""


def load_release_profile(path: Path) -> ReleaseProfile:
    try:
        return _load_profile(path)
    except ProfileError as error:
        raise ReleaseError(str(error)) from error


@dataclass(frozen=True)
class GateEvidence:
    manifest: Path
    sha256: str


@dataclass
class PackageBuild:
    """A candidate build that runs while the gates do. The builder waits on
    the pipe's read end before writing a receipt; only a PASS handoff after
    every gate passed lets it continue (docs/contracts/VERIFICATION-ORDER.md)."""
    process: Any
    handoff: int | None
    started: float
    source: dict[str, Any] | None = None


@dataclass(frozen=True)
class ReleaseRequest:
    root: Path
    channel: str
    mode: str
    receipt: Path
    remote: str
    main_branch: str
    signing_identity: str
    team_id: str
    notary_profile: str
    sparkle_generate_appcast: Path
    sparkle_ed_key_file: Path | None
    dependency_receipt: Path
    release_dir: Path
    prune_prereleases: bool
    prune_prereleases_keep: int
    sparkle_public_ed_key: str = PUBLIC_SPARKLE_KEY
    github_repository: str = ""
    gate_evidence: GateEvidence | None = None
    signing_keychain: Path | None = None
    certificate_sha1: str | None = None
    notary_keychain: Path | None = None
    sparkle_account: str = "ed25519"
    setup_receipt: Path | None = None
    credential_probe_mode: str = "unattended"
    certificate_policy: str | None = None


@dataclass(frozen=True)
class CandidateIdentity:
    receipt: Path
    tag: str
    commit: str
    version: str
    scratch_path: Path


class ReleaseOperations(Protocol):
    def verify_package_source(self, request: ReleaseRequest) -> None:
        ...

    def verify_source_history(self, request: ReleaseRequest) -> None:
        ...

    def doctor_credentials(self, request: ReleaseRequest) -> None:
        ...

    def doctor_package(self, request: ReleaseRequest) -> None:
        ...

    def start_package_build(self, request: ReleaseRequest) -> PackageBuild:
        ...

    def finish_package_build(self, build: PackageBuild, request: ReleaseRequest) -> Path:
        ...

    def abort_package_build(self, build: PackageBuild) -> None:
        ...

    def run_local_gates(self, request: ReleaseRequest) -> GateEvidence:
        ...

    def validate_sparkle_build_number(
        self, request: ReleaseRequest, identity: CandidateIdentity | None = None
    ) -> None:
        ...

    def verify_candidate_receipt(self, request: ReleaseRequest) -> CandidateIdentity:
        ...

    def ensure_annotated_tag(
        self, request: ReleaseRequest, identity: CandidateIdentity
    ) -> None:
        ...

    def resume_publish(
        self, request: ReleaseRequest, identity: CandidateIdentity
    ) -> None:
        ...

    def independent_verify(
        self, request: ReleaseRequest, identity: CandidateIdentity
    ) -> None:
        ...


class ReleaseCoordinator:
    def __init__(self, operations: ReleaseOperations):
        self.operations = operations

    def package(self, request: ReleaseRequest) -> CandidateIdentity:
        self.operations.verify_package_source(request)
        self.operations.doctor_package(request)
        # Compile, assemble and smoke-test while the gates run; the builder
        # writes no receipt until the gates hand over their evidence.
        build = self.operations.start_package_build(request)
        try:
            gates = self.operations.run_local_gates(request)
            if not isinstance(gates, GateEvidence):
                raise ReleaseError("local release gates did not return immutable evidence")
        except BaseException:
            self.operations.abort_package_build(build)
            raise
        request = replace(request, gate_evidence=gates)
        receipt = self.operations.finish_package_build(build, request)
        active = replace(request, receipt=receipt)
        return self.operations.verify_candidate_receipt(active)

    def preflight_publish_candidate(
        self, request: ReleaseRequest
    ) -> CandidateIdentity:
        self.operations.verify_source_history(request)
        return self.operations.verify_candidate_receipt(request)

    def publish_verified(
        self, request: ReleaseRequest, identity: CandidateIdentity
    ) -> CandidateIdentity:
        self.operations.doctor_credentials(request)
        self.operations.validate_sparkle_build_number(request, identity)
        self.operations.ensure_annotated_tag(request, identity)
        self.operations.doctor_credentials(request)
        self.operations.validate_sparkle_build_number(request, identity)
        self.operations.resume_publish(request, identity)
        self.operations.independent_verify(request, identity)
        return identity

def _read_bounded_json(path: Path, label: str) -> dict[str, Any]:
    try:
        metadata = path.lstat()
    except OSError as error:
        raise ReleaseError(f"{label} is unavailable: {path}") from error
    if stat.S_ISLNK(metadata.st_mode) or not stat.S_ISREG(metadata.st_mode):
        raise ReleaseError(f"{label} must be a regular non-symlink file")
    if metadata.st_size <= 0 or metadata.st_size > MAX_JSON_BYTES:
        raise ReleaseError(f"{label} has an invalid size")
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise ReleaseError(f"{label} is not valid JSON") from error
    if not isinstance(value, dict):
        raise ReleaseError(f"{label} must contain a JSON object")
    return value


def _swift_manifest_hash(manifest: dict[str, Any]) -> str:
    encoded = json.dumps(
        manifest, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).replace("/", "\\/")
    return hashlib.sha256(encoded.encode("utf-8")).hexdigest()


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


# release.py must refuse to package unless a green unit-tier result covers the
# EXACT release commit, reusing gate_evidence.py's fail-closed evidence model
# rather than the narrow "release" profile (186 of ~14.2K tests) that
# previously authorized 11 releases over a red unit tier. A result on an
# ancestor covers the commit when every path changed since then is
# release-neutral (gates.releaseNeutralPaths), so committing release notes
# never forces a second unit-tier run (docs/contracts/VERIFICATION-ORDER.md).
# The unit tier's own budget is 45 minutes (gate_evidence.DEFAULT_TIER_TIMEOUT_SECONDS).
UNIT_GATE_WAIT_SECONDS = 60 * 60


def verify_unit_gate_precondition(
    root: Path, source: dict, neutral_paths: tuple[str, ...] = ()
) -> dict[str, Any]:
    """Return the record of the unit-tier evidence that covers the clean
    candidate, or refuse. Every retained result goes through
    gate_evidence.validate_result, the same validator full-suite-gate.sh's
    own evidence uses, so this cannot drift from what "green" means there."""
    if source.get("clean") is not True or not source.get("commit"):
        raise ReleaseError("unit-tier gate evidence requires a clean candidate tree")
    try:
        record = find_unit_evidence(root, source["commit"], neutral_paths)
    except (EvidenceError, OSError, ValueError) as error:
        raise ReleaseError(f"unit-tier gate evidence could not be read ({error})") from error
    if record is None:
        raise ReleaseError(
            "no unit-tier gate evidence covers this exact commit or a "
            "release-neutral ancestor; run `scripts/full-suite-gate.sh --tier unit` "
            "at HEAD on a clean tree and retry"
        )
    if record["kind"] == "red":
        # docs/contracts/VERIFICATION-ORDER.md: a red unit tier is diagnosed
        # and fixed in a new commit, never retried on the same code.
        raise UnitTierRed(
            f"the unit tier failed on {record['gatedCommit'][:12]} ({record['resultPath']}); "
            "diagnose the failure, fix it in a new commit and package that one"
        )
    return record


def verify_dependency_receipt_file(root: Path, receipt_path: Path) -> None:
    manifest_path = (
        root
        / "Sources/LungfishWorkflow/Resources/ManagedTools/third-party-tools-lock.json"
    )
    manifest = _read_bounded_json(manifest_path, "managed dependency manifest")
    receipt = _read_bounded_json(receipt_path, "dependency receipt")
    expected_set = manifest.get("dependencySet")
    expected_hash = _swift_manifest_hash(manifest)
    if receipt.get("schemaVersion") != 1:
        raise ReleaseError("dependency receipt schema is unsupported")
    if not isinstance(expected_set, str) or not expected_set:
        raise ReleaseError("managed dependency manifest has no dependency set")
    if receipt.get("dependencySet") != expected_set:
        raise ReleaseError("dependency receipt set does not match the manifest")
    if receipt.get("manifestHash") != expected_hash:
        raise ReleaseError(
            "dependency receipt hash does not match the canonical manifest"
        )
    if receipt.get("synthesized") is not False:
        raise ReleaseError("dependency receipt must be reconciled, not synthesized")

    required_environments = {
        entry.get("environment")
        for entry in manifest.get("tools", [])
        if isinstance(entry, dict) and isinstance(entry.get("environment"), str)
    }
    environments = receipt.get("environments")
    if not isinstance(environments, dict):
        raise ReleaseError("dependency receipt environments are malformed")
    incomplete = sorted(
        name
        for name in required_environments
        if not isinstance(environments.get(name), dict)
        or environments[name].get("state") != "installed"
    )
    if incomplete:
        raise ReleaseError(
            f"dependency receipt has {len(incomplete)} incomplete environments"
        )


def sanitized_package_environment(environment: dict[str, str]) -> dict[str, str]:
    """Return a child environment with credential and release capabilities removed."""
    exact = {
        "AC_PASSWORD",
        "APPLE_ID",
        "GH_ENTERPRISE_TOKEN",
        "GH_REPO",
        "GH_TOKEN",
        "GITHUB_TOKEN",
        "GIT_ASKPASS",
        "GOOGLE_APPLICATION_CREDENTIALS",
        "SSH_ASKPASS",
        "SSH_ASKPASS_REQUIRE",
        "SSH_AUTH_SOCK",
        COORDINATOR_CAPABILITY_ENV,
    }
    fragments = (
        "PASSWORD",
        "SECRET",
        "CREDENTIAL",
        "API_KEY",
        "ACCESS_KEY",
        "SIGNING_IDENTITY",
        "TEAM_ID",
        "NOTARY_PROFILE",
        "SPARKLE_ED_KEY",
    )
    sanitized = {
        key: value
        for key, value in environment.items()
        if key not in exact
        and not any(fragment in key.upper() for fragment in fragments)
    }
    sanitized[RELEASE_PYTHON_ENV] = sys.executable
    return sanitized


def sanitized_publish_environment(environment: dict[str, str]) -> dict[str, str]:
    """Keep authentication state while removing ambient release configuration."""
    forbidden = {
        "GH_REPO",
        "NOTARY_PROFILE",
        "SIGNING_IDENTITY",
        "SPARKLE_ED_KEY_FILE",
        "SPARKLE_GENERATE_APPCAST",
        "TEAM_ID",
        COORDINATOR_CAPABILITY_ENV,
    }
    sanitized = {
        key: value
        for key, value in environment.items()
        if key not in forbidden
        and not key.startswith(
            (
                "LUNGFISH_SIGNING_IDENTITY",
                "LUNGFISH_TEAM_ID",
                "LUNGFISH_NOTARY_PROFILE",
                "LUNGFISH_SPARKLE_ED_KEY_FILE",
            )
        )
    }
    sanitized[RELEASE_PYTHON_ENV] = sys.executable
    return sanitized


def candidate_release_dir(root: Path, channel: str, commit: str) -> Path:
    if channel not in ("preview", "stable"):
        raise ReleaseError(f"unknown release channel: {channel}")
    if HEX_COMMIT.fullmatch(commit) is None:
        raise ReleaseError("candidate commit must be a full Git commit")
    return root / "build" / "Release" / channel / commit


def candidate_receipt_path(root: Path, channel: str, commit: str) -> Path:
    return (
        candidate_release_dir(root, channel, commit)
        / "unsigned-candidate-receipt.json"
    )


def debug_plan(
    root: Path, *, portable: bool = False, jobs: int | None = None, linux_executor: bool = True
) -> tuple[list[list[str]], Path]:
    profile = load_contract(root / "config/release-contract.json").profile("debug")
    app = root / "build" / "Debug" / profile.appBundleFilename
    command = ["/bin/bash", str(root / "scripts/build-app.sh"), "--debug"]
    if not linux_executor:
        command.append("--without-linux-executor")
    if portable:
        command.append("--portable")
    if jobs is not None:
        if jobs < 1:
            raise ReleaseError("jobs must be positive")
        command.extend(["--jobs", str(jobs)])
    return [command], app


def _head_commit(root: Path, environment: dict[str, str]) -> str:
    result = subprocess.run(
        ["git", "rev-parse", "HEAD"],
        cwd=root,
        env=environment,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    commit = result.stdout.strip()
    if result.returncode != 0 or HEX_COMMIT.fullmatch(commit) is None:
        raise ReleaseError("current HEAD is unavailable")
    return commit


def _default_profile_path(repository: str | None = None) -> Path:
    return default_profile_path(repository)


def _profile_request(request: ReleaseRequest, profile: ReleaseProfile, path: Path) -> ReleaseRequest:
    return replace(request, signing_identity=profile.signing_identity, team_id=profile.team_id,
                   notary_profile=profile.notary_profile, signing_keychain=profile.signing_keychain,
                   certificate_sha1=profile.certificate_sha1, notary_keychain=profile.notary_keychain,
                   sparkle_account=profile.sparkle_account, setup_receipt=path.with_suffix(".setup.json"),
                   github_repository=profile.repository, certificate_policy=profile.certificate_policy)


def _credential_arguments(request: ReleaseRequest) -> list[str]:
    result = ["--sparkle-account", request.sparkle_account,
              "--sparkle-public-ed-key", request.sparkle_public_ed_key]
    for flag, value in (("--signing-keychain", request.signing_keychain),
                        ("--certificate-sha1", request.certificate_sha1),
                        ("--notary-keychain", request.notary_keychain),
                        ("--setup-receipt", request.setup_receipt)):
        if value is not None:
            result += [flag, str(value)]
    return result



def _base_request(
    root: Path,
    channel: str,
    commit: str,
    *,
    github_repository: str = "",
) -> ReleaseRequest:
    release_dir = candidate_release_dir(root, channel, commit)
    contract = load_contract(root / "config/release-contract.json")
    dependency = (root / "Sources/LungfishWorkflow/Resources/ManagedTools/third-party-tools-lock.json"
                  if contract.gates.dependencyPolicy == "manifest" else Path.home() / ".lungfish-verify/dependency-receipt.json")
    return ReleaseRequest(
        root=root,
        channel=channel,
        mode="package",
        receipt=candidate_receipt_path(root, channel, commit),
        remote="origin",
        main_branch="main",
        signing_identity="",
        team_id="",
        notary_profile="",
        sparkle_generate_appcast=Path("/unresolved/generate_appcast"),
        sparkle_ed_key_file=None,
        dependency_receipt=dependency,
        release_dir=release_dir,
        prune_prereleases=False,
        prune_prereleases_keep=10,
        sparkle_public_ed_key=contract.identity.sparklePublicEdKey,
        github_repository=github_repository,
    )


def _resolve_sparkle_generate_appcast(
    root: Path, environment: dict[str, str]
) -> Path:
    result = subprocess.run(
        ["/bin/bash", str(SCRIPT_DIR / "resolve-sparkle-tools.sh")],
        cwd=root,
        env=environment,
        text=True,
        stdout=subprocess.PIPE,
        stderr=None,
        check=False,
    )
    if result.returncode != 0:
        raise ReleaseError("pinned Sparkle tools could not be resolved")
    assignments: dict[str, str] = {}
    for line in result.stdout.splitlines():
        try:
            fields = shlex.split(line)
        except ValueError as error:
            raise ReleaseError("Sparkle resolver returned malformed output") from error
        if len(fields) != 1 or "=" not in fields[0]:
            raise ReleaseError("Sparkle resolver returned malformed output")
        key, value = fields[0].split("=", 1)
        assignments[key] = value
    value = assignments.get("SPARKLE_GENERATE_APPCAST", "")
    path = Path(value)
    if not path.is_absolute() or not path.is_file() or not os.access(path, os.X_OK):
        raise ReleaseError("pinned Sparkle generate_appcast is unavailable")
    return path


# scripts/build-app.sh places the stage of this folder, so no option of either script names another Mac's executor.
DEBUG_LINUX_EXECUTOR_STAGE = Path("build/linux-executor/debug-stage")


def build_linux_executor_at(root: Path, stage: Path, commit: str, environment: dict[str, str]) -> dict[str, Any]:
    """Build the executor into a new stage folder with scripts/release/linux_executor.py and scan the stripped file.

    package and debug both build through this function, so a Debug app's executor has the package's prefix maps and
    strip, built at the Debug checkout. A failed build or a stripped file with any label of the release scan stops the
    caller before anything else compiles.
    """
    if stage.is_symlink():
        raise ReleaseError("the Linux executor stage folder is a symlink")
    if stage.exists():
        shutil.rmtree(stage)
    try:
        version = release_version(root)
        manifest = build_linux_executor_stage(
            root, stage, lge_version=version, lge_commit=commit, environment=environment,
        )
        findings = linux_executor_findings(stage / "LinuxExecutor/x86_64/lungfish-executor")
    except (ExecutorBuildError, ReleaseVersionError, OSError, KeyError) as error:
        raise ReleaseError(f"Linux executor build failed: {error}") from error
    if findings:
        named = ", ".join(f"{label} {count}" for label, count in findings)
        raise ReleaseError(f"Linux executor holds build-machine paths ({named})")
    print(f"Linux executor {manifest['targetTriple']} sha256 {manifest['sha256']} size {manifest['size']}")
    return manifest


def run_debug(root: Path, *, portable: bool = False, jobs: int | None = None, linux_executor: bool = True) -> int:
    """Build the Debug app with the Linux executor this run builds, or with no LinuxExecutor folder (QA-parity-4).

    The default needs the pinned toolchain and Static Linux SDK and stops before any build command when either is
    missing. --without-linux-executor gives an app that writes no plan, and debug_artifact.py checks the folder absent.
    """
    try:
        developer_dir = resolve_developer_dir(os.environ)
    except XcodeSelectionError as error:
        raise ReleaseError(str(error)) from error
    environment = sanitized_package_environment(os.environ.copy())
    environment["DEVELOPER_DIR"] = str(developer_dir)
    runner = SubprocessRunner(root, environment)
    runner.environment = sanitized_package_environment(runner.environment)
    commands, app = debug_plan(root, portable=portable, jobs=jobs, linux_executor=linux_executor)
    manifest = None
    if linux_executor:
        try:
            missing = missing_linux_executor_pins(root, environment=runner.environment)
        except (OSError, KeyError, ValueError) as error:
            raise ReleaseError(f"the Linux toolchain pins could not be read: {error}") from error
        if missing:
            raise ReleaseError(
                "Debug builds the Linux executor with the pinned Linux toolchain and Static Linux SDK, and this Mac "
                f"lacks {' and '.join(missing)}. Install them with: bash scripts/linux/portable-tier.sh --install. "
                "Or pass --without-linux-executor for a Debug app that writes no plan."
            )
        # The executor is compiled from the working tree, so its manifest may name HEAD only when the tree is HEAD.
        pinned = source_identity(root)
        if pinned.get("clean") is not True or not pinned.get("commit"):
            raise ReleaseError(
                "Debug builds the Linux executor from the commit HEAD names, and this checkout has uncommitted "
                "changes, so a plan would name a commit whose source differs from the executor. Commit them, or "
                "pass --without-linux-executor for a Debug app that writes no plan."
            )
        manifest = build_linux_executor_at(
            root, root / DEBUG_LINUX_EXECUTOR_STAGE, pinned["commit"], runner.environment,
        )
    for command in commands:
        runner.run(command)
    if manifest is None:
        print("This Debug app holds no Linux executor (--without-linux-executor), so it writes no plan.")
    else:
        try:
            placed = linux_executor_record(app)
        except (ExecutorBuildError, OSError) as error:
            raise ReleaseError(f"the Debug app's Linux executor is unreadable: {error}") from error
        if placed is None or placed["manifest"] != manifest:
            raise ReleaseError("the Debug app's Linux executor is not the one this run built")
        print(f"Debug Linux executor: {app / placed['path']} sha256 {manifest['sha256']} size {manifest['size']}")
    print(f"Debug app: {app}")
    return 0


MAIN_HOLD_ENV = "LUNGFISH_MAIN_HOLD"
MAIN_HOLD_DEFAULT = Path("/Users/Shared/lungfish-release/MAIN-HOLD")
# The hold file this run of main() writes and removes. A direct call of run_package or run_publish, as
# the unit tests make, leaves it None and holds nothing, so no test can write the Mac's real hold.
_MAIN_HOLD: Path | None = None


def main_hold_path(environment: Any = None) -> Path:
    """Where the main hold lives: LUNGFISH_MAIN_HOLD when set, else the one file every session on the
    Mac shares, which the pre-push hook of scripts/install-git-hooks.sh reads."""
    configured = (os.environ if environment is None else environment).get(MAIN_HOLD_ENV, "")
    return Path(configured) if configured else MAIN_HOLD_DEFAULT


def read_main_hold(path: Path) -> dict[str, str] | None:
    """The hold's key=value lines, or None when no hold stands."""
    try:
        text = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        return None
    fields: dict[str, str] = {}
    for line in text.splitlines():
        key, separator, value = line.partition("=")
        if separator:
            fields.setdefault(key.strip(), value.strip())
    return fields


def write_main_hold(path: Path, commit: str, channel: str) -> None:
    """Hold origin main at a packaged candidate until its publish or void (E-RUN-57).

    A push that moves main after the package voids the candidate, since publish needs origin main to be
    an ancestor of it. The shared pre-push hook refuses such a push while this file stands. The file is
    written whole by a rename, so the hook never reads half of it."""
    path.parent.mkdir(parents=True, exist_ok=True)
    previous = read_main_hold(path)
    if previous is not None and previous.get("commit") != commit:
        print(f"Main hold: replaces the hold for {previous.get('commit') or 'no commit'}.")
    since = datetime.now().astimezone().isoformat(timespec="seconds")
    text = (f"commit={commit}\nchannel={channel}\nsince={since}\n"
            f"writer=release.py package, pid {os.getpid()} on {os.uname().nodename}\n")
    descriptor, temporary = tempfile.mkstemp(prefix=".MAIN-HOLD-", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(temporary, 0o644)
        os.replace(temporary, path)
    except BaseException:
        Path(temporary).unlink(missing_ok=True)
        raise
    print(f"Main hold: {path} holds main at {commit} until its publish or void.")


def clear_main_hold(path: Path, commit: str) -> bool:
    """Remove the hold when it names commit, and say whether one was removed. Another commit's hold stays."""
    hold = read_main_hold(path)
    if hold is None or hold.get("commit") != commit:
        return False
    path.unlink(missing_ok=True)
    return True


def run_void(commit: str) -> int:
    """Remove the main hold of a candidate that will not be published, so pushes to main pass again."""
    path = _MAIN_HOLD or main_hold_path()
    hold = read_main_hold(path)
    if hold is None:
        print(f"No main hold stands at {path}, so pushes to main pass.")
        return 0
    held = hold.get("commit", "")
    if held != commit:
        raise ReleaseError(
            f"the main hold {path} names {held or 'no commit'}, not {commit}. Run void with the commit it names, "
            "or remove the file by hand when it names none."
        )
    path.unlink(missing_ok=True)
    print(f"Voided {commit}: removed the main hold {path}. Push to main, then package again from origin/main's head.")
    return 0


def _package_candidate(operations: Any, request: ReleaseRequest) -> CandidateIdentity:
    if request.receipt.is_file():
        operations.verify_package_source(request)
        identity = operations.verify_candidate_receipt(request)
        print(f"Reused verified exact candidate: {identity.receipt}")
        return identity

    def stop(signum: int, _frame: Any) -> None:
        raise SystemExit(128 + signum)

    # A signal the caller ignores (nohup ignores SIGHUP) stays ignored.
    previous = {sig: signal.signal(sig, stop) for sig in (signal.SIGTERM, signal.SIGHUP)
                if signal.getsignal(sig) is not signal.SIG_IGN}
    try:
        # The executor ships inside the app (QC18), so a new candidate builds it first and the builder places it.
        operations.build_linux_executor(request)
        return ReleaseCoordinator(operations).package(request)
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)


def run_package(root: Path, channel: str) -> int:
    environment = sanitized_package_environment(os.environ.copy())
    commit = _head_commit(root, environment)
    try:
        repository = resolve_repository_identity(root, "origin")
    except RepositoryIdentityError as error:
        raise ReleaseError(str(error)) from error
    _verify_public_repository(root, repository.github_repository)
    request = _base_request(
        root,
        channel,
        commit,
        github_repository=repository.github_repository,
    )
    operations = LocalReleaseOperations(
        root,
        repository.github_repository,
        environment,
        credentialless=True,
    )
    hold = _MAIN_HOLD
    if hold is not None:
        # Only publish needs main, so a reviewable branch candidate holds no push.
        branch = operations.runner.text(["git", "branch", "--show-current"]).strip()
        if branch != request.main_branch:
            hold = None
    if hold is None:
        identity = _package_candidate(operations, request)
        print(f"Package candidate: {identity.receipt}")
        return 0
    # Hold first, then make publish's check of origin main, so a push that reached main before the
    # hold ends the package now instead of at the publish.
    write_main_hold(hold, commit, channel)
    try:
        operations.verify_source_history(request)
        identity = _package_candidate(operations, request)
    except BaseException:
        if clear_main_hold(hold, commit):
            print(f"Main hold: removed {hold}, since the package of {commit} did not end well.", file=sys.stderr)
        raise
    print(f"Package candidate: {identity.receipt}")
    return 0


EVIDENCE_READ_MAX_BYTES = 1_000_000
EVIDENCE_READ_HEAD_LINES = 20
EVIDENCE_READ_HOW = (
    "The QA expert writes the file as SCR/reviews/CANDIDATE-<commit>-QA.md after reading the candidate's evidence, "
    "and docs/contracts/VERIFICATION-ORDER.md (row Evidence read) says how to get one."
)
EVIDENCE_READ_ARGUMENT_WORDS = (
    "publish needs --evidence-read PATH, the QA expert's PASS file for this exact candidate. "
    "One of its first 20 lines must read EVIDENCE-READ: PASS <channel> <full 40-character commit>. " + EVIDENCE_READ_HOW
)


def _evidence_read_mismatch(number: int, words: list[str], channel: str, commit: str) -> str:
    """What is wrong with a PASS line that is not the exact line this publish needs."""
    problems = []
    if len(words) == 4:
        if words[2] != channel:
            problems.append(f"names channel {words[2]} when this publish is {channel}")
        if words[3] != commit:
            if re.fullmatch(r"[0-9a-f]{4,39}", words[3]):
                problems.append(f"names the short commit {words[3]}, and the full 40-character commit {commit} is needed")
            else:
                problems.append(f"names commit {words[3]} when this publish is commit {commit}")
    if not problems:
        return f"Line {number} is not in the form of the expected line."
    return f"Line {number} " + " and ".join(problems) + "."


def verify_evidence_read(path: Path, channel: str, commit: str) -> None:
    """Refuse a publish that has no PASS from a QA expert's read of this exact candidate (row QA-READ-GATE).

    The file passes when one of its first 20 lines reads exactly
    ``EVIDENCE-READ: PASS <channel> <full commit>`` for this publish. It touches no credential
    and no network, so a refusal costs nothing."""
    if HEX_COMMIT.fullmatch(commit) is None:
        raise ReleaseError("the evidence read cannot be checked because HEAD is not a full 40-character commit")
    expected = f"EVIDENCE-READ: PASS {channel} {commit}"
    shown = str(path)
    not_regular = (
        f"evidence read {shown} is not a regular file. Pass the QA expert's CANDIDATE-<commit>-QA.md file, "
        "not a folder or a device."
    )
    try:
        status = os.lstat(path)
    except FileNotFoundError:
        raise ReleaseError(
            f"evidence read file {shown} does not exist. publish needs the QA expert's PASS file for {channel} commit {commit}, "
            f"which holds the line {expected}. Ask the QA expert for it and run publish again with --evidence-read set to "
            f"that file. {EVIDENCE_READ_HOW}"
        ) from None
    except OSError as error:
        raise ReleaseError(
            f"evidence read file {shown} cannot be examined ({error.strerror}). Check the path and run publish again."
        ) from error
    if stat.S_ISLNK(status.st_mode):
        raise ReleaseError(
            f"evidence read file {shown} is a symlink. publish reads only a plain file, so that no link can stand in for "
            "the QA expert's file. Copy the file to a plain path and run publish again with that path."
        )
    if not stat.S_ISREG(status.st_mode):
        raise ReleaseError(not_regular)
    try:
        descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError as error:
        raise ReleaseError(
            f"evidence read file {shown} cannot be opened ({error.strerror}). Check the path and its permissions, "
            "then run publish again."
        ) from error
    with os.fdopen(descriptor, "rb") as handle:
        if not stat.S_ISREG(os.fstat(handle.fileno()).st_mode):
            raise ReleaseError(not_regular)
        data = handle.read(EVIDENCE_READ_MAX_BYTES + 1)
    if len(data) > EVIDENCE_READ_MAX_BYTES:
        raise ReleaseError(
            f"evidence read file {shown} is larger than 1 MB, which no QA read is. Pass the QA expert's CANDIDATE-<commit>-QA.md file."
        )
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        raise ReleaseError(
            f"evidence read file {shown} is not UTF-8 text, so it cannot be read. Ask the QA expert to save it as UTF-8 text."
        ) from None
    exact: list[int] = []
    passes: list[int] = []
    fails: list[int] = []
    mismatches: list[str] = []
    for number, raw in enumerate(text.split("\n", EVIDENCE_READ_HEAD_LINES)[:EVIDENCE_READ_HEAD_LINES], start=1):
        line = raw.rstrip("\r")
        words = line.split(" ")
        if words[0] != "EVIDENCE-READ:" or len(words) < 2:
            continue
        if words[1] == "FAIL":
            fails.append(number)
        elif words[1] == "PASS":
            passes.append(number)
            if line == expected:
                exact.append(number)
            else:
                mismatches.append(_evidence_read_mismatch(number, words, channel, commit))
    if fails and passes:
        raise ReleaseError(
            f"evidence read file {shown} holds both a PASS line (line {passes[0]}) and a FAIL line (line {fails[0]}), "
            f"so it passes nothing. Ask the QA expert for one file with one verdict on {channel} commit {commit}. "
            f"{EVIDENCE_READ_HOW}"
        )
    if fails:
        raise ReleaseError(
            f"evidence read file {shown} holds a FAIL line (line {fails[0]}), so the QA expert did not pass this candidate. "
            "Fix what its findings name, package the candidate again and ask for a new read."
        )
    if not exact:
        raise ReleaseError(
            f"evidence read file {shown} does not pass {channel} commit {commit}. {' '.join(mismatches)} "
            f"A line that reads exactly {expected} must be in its first {EVIDENCE_READ_HEAD_LINES} lines. "
            f"Ask the QA expert to read this candidate and write that line. {EVIDENCE_READ_HOW}"
        )
    print(f"Evidence read passed: {shown} says PASS for {channel} commit {commit}.")


def run_publish(root: Path, channel: str, profile_path: Path | None, evidence_read_path: Path) -> int:
    credentialless_environment = sanitized_package_environment(os.environ.copy())
    commit = _head_commit(root, credentialless_environment)
    # Row QA-READ-GATE. The check needs only HEAD, so a refusal comes before the repository check,
    # any credential, any network contact and the candidate preflight.
    verify_evidence_read(evidence_read_path, channel, commit)
    try:
        repository = resolve_repository_identity(root, "origin")
    except RepositoryIdentityError as error:
        raise ReleaseError(str(error)) from error
    _verify_public_repository(root, repository.github_repository)
    request = replace(
        _base_request(
            root,
            channel,
            commit,
            github_repository=repository.github_repository,
        ),
        mode="publish",
    )
    preflight_operations = LocalReleaseOperations(
        root,
        repository.github_repository,
        credentialless_environment,
        credentialless=True,
    )
    identity = ReleaseCoordinator(preflight_operations).preflight_publish_candidate(
        request
    )

    selected_profile_path = (
        profile_path.expanduser().absolute()
        if profile_path is not None
        else _default_profile_path(repository.github_repository)
    )
    profile = load_release_profile(selected_profile_path)
    if profile.repository != repository.github_repository:
        raise ReleaseError("release profile repository does not match selected origin")
    developer_dir = preflight_operations.runner.environment["DEVELOPER_DIR"]
    credential_environment = sanitized_publish_environment(os.environ.copy())
    credential_environment["DEVELOPER_DIR"] = developer_dir
    sparkle = _resolve_sparkle_generate_appcast(root, credential_environment)
    operations = LocalReleaseOperations(
        root,
        profile.repository,
        credential_environment,
    )
    active = replace(operations.select_signing_certificate(_profile_request(request, profile, selected_profile_path)),
                     sparkle_generate_appcast=sparkle)
    result = ReleaseCoordinator(operations).publish_verified(active, identity)
    print(
        f"Release complete: channel={channel} tag={result.tag} commit={result.commit}"
    )
    # The package's hold ends with its publish, so the record push to main that follows passes (E-RUN-57).
    if _MAIN_HOLD is not None and clear_main_hold(_MAIN_HOLD, commit):
        print(f"Main hold: removed {_MAIN_HOLD}, so pushes to main pass again.")
    return 0


def run_doctor(root: Path, profile_path: Path | None) -> int:
    environment = sanitized_package_environment(os.environ.copy())
    commit = _head_commit(root, environment)
    try:
        repository = resolve_repository_identity(root, "origin")
    except RepositoryIdentityError as error:
        raise ReleaseError(str(error)) from error
    _verify_public_repository(root, repository.github_repository)
    request = _base_request(
        root,
        "preview",
        commit,
        github_repository=repository.github_repository,
    )
    package_operations = LocalReleaseOperations(
        root,
        repository.github_repository,
        environment,
        credentialless=True,
    )
    package_operations.doctor_package(request)
    print("Package readiness: READY")

    selected_profile_path = (
        profile_path.expanduser().absolute()
        if profile_path is not None
        else _default_profile_path(repository.github_repository)
    )
    if profile_path is None and not selected_profile_path.exists():
        print("Publish readiness: NOT READY (create the private default release profile)")
        return 0
    try:
        profile = load_release_profile(selected_profile_path)
    except ReleaseError:
        print("Publish readiness: NOT READY (release profile is missing or unsafe)")
        return 1
    if profile.repository != repository.github_repository:
        print("Publish readiness: NOT READY (release profile repository mismatch)")
        return 1
    developer_dir = package_operations.runner.environment["DEVELOPER_DIR"]
    credential_environment = sanitized_publish_environment(os.environ.copy())
    credential_environment["DEVELOPER_DIR"] = developer_dir
    try:
        _resolve_sparkle_generate_appcast(root, credential_environment)
        credential_operations = LocalReleaseOperations(
            root,
            profile.repository,
            credential_environment,
        )
        credential_operations.doctor_credentials(
            credential_operations.select_signing_certificate(
                _profile_request(request, profile, selected_profile_path)
            )
        )
    except SigningSelectionError as error:
        print(f"Publish readiness: NOT READY ({error})")
        return 1
    except ReleaseError:
        print("Publish readiness: NOT READY (credential readiness checks failed)")
        return 1
    print("Publish readiness: READY")
    return 0


def run_yank(
    root: Path,
    channel_name: str,
    version: str,
    *,
    restore_appcast_path: Path | None = None,
    execute: bool = False,
    force: bool = False,
    reason: str = "withdrawn by the release owner",
    runner=None,
    prompt=input,
) -> int:
    """Withdraw a release from a Sparkle channel feed.

    Plan-only unless ``execute``. Executing requires typing the exact
    version. See sparkle_yank.py for the behaviour and safety rules.
    ``runner`` is injectable so tests never touch GitHub.
    """
    if not CALVER.fullmatch(version):
        raise ReleaseError(f"version must be YYYY.M.PATCH without a leading v: {version}")
    contract = load_contract(root / "config/release-contract.json")
    channel = contract.channel(channel_name)
    if runner is None:
        command_runner = SubprocessRunner(root, {"GH_REPO": contract.identity.repository})
        runner = GitHubYankRunner(contract.identity.repository, command_runner)

    targets = [FeedTarget(channel.sparkleRelease, channel.appcastFilename, primary=True)]
    if channel.legacyBridgeRelease and channel.legacyBridgeAppcastFilename:
        targets.append(
            FeedTarget(channel.legacyBridgeRelease, channel.legacyBridgeAppcastFilename, primary=False)
        )

    try:
        live_feeds = {target: runner.fetch_appcast(target.release, target.filename) for target in targets}
        restore_xml = None
        restore_info = None
        if restore_appcast_path is not None:
            restore_xml = load_appcast_bytes(restore_appcast_path)
            restore_items = parse_appcast_items(restore_xml)
            if len(restore_items) == 1 and restore_items[0].short_version:
                restore_info = runner.release_info(f"v{restore_items[0].short_version}")
        plan = plan_yank(
            channel=channel_name,
            version=version,
            targets=targets,
            live_feeds=live_feeds,
            release_info=runner.release_info(f"v{version}"),
            latest_full_release_tag=runner.latest_full_release_tag(),
            restore_appcast_xml=restore_xml,
            restore_release_info=restore_info,
            reason=reason,
            force=force,
        )
    except YankError as error:
        raise ReleaseError(str(error)) from error

    print(plan.render())
    if not execute:
        for change in plan.feeds:
            if change.after is not None:
                print(f"\n--- {change.target.release}/{change.target.filename} after the yank ---")
                print(change.after.decode("utf-8"))
        print("\nDry run: nothing was changed. Re-run with --execute to apply this plan.")
        return 0

    try:
        confirm_version(version, prompt)
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        evidence_dir = root / "build/Release" / channel_name / f"yank-{version}" / stamp
        execute_yank(plan, runner, evidence_dir)
    except YankError as error:
        raise ReleaseError(str(error)) from error
    print(f"\nYank of v{version} applied. Evidence: {evidence_dir}")
    return 0


def _verify_public_repository(root: Path, repository: str) -> None:
    if load_contract(root / "config/release-contract.json").identity.repository != repository.lower():
        raise ReleaseError("origin differs from public product identity; configure this fork before packaging or publishing")


def run_configure_fork(root: Path, args) -> int:
    repository = resolve_repository_identity(root, "origin").github_repository
    if repository.lower() != args.repository.lower():
        raise ReleaseError("requested repository does not match origin")
    path = root / "config/release-contract.json"
    original = path.read_bytes()
    payload = fork_contract(json.loads(original), {
        "repository": repository, "sparklePublicEdKey": args.sparkle_public_key,
        "runtimeNamespace": args.namespace, "websiteURL": args.website,
        "documentationURL": args.documentation,
        "releaseHistoryURL": f"https://github.com/{repository.lower()}/releases",
    }, args.product_name)
    # Validate the entire replacement before atomically replacing public configuration.
    fd, name = tempfile.mkstemp(prefix=".release-contract-", suffix=".json", dir=path.parent)
    temporary = Path(name)
    try:
        with os.fdopen(fd, "w") as stream:
            json.dump(payload, stream, indent=2); stream.write("\n")
            stream.flush(); os.fsync(stream.fileno())
        load_contract(temporary)
        if path.is_symlink() or path.read_bytes() != original:
            raise ReleaseError("public contract changed during configuration")
        temporary.chmod(0o644)
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)
    print(f"Public fork identity configured: {path}. Review and commit this file.")
    return 0


def run_configure_machine(root: Path, args) -> int:
    repository = resolve_repository_identity(root, "origin").github_repository
    _verify_public_repository(root, repository)
    key = hashlib.sha256(repository.lower().encode()).hexdigest()[:24]
    path = (args.profile.expanduser().absolute() if args.profile else
            Path.home() / ".config/lungfish/releases" / f"{key}.json")
    profile = ReleaseProfile(repository, args.signing_identity, args.team_id, args.notary_profile,
                             str(args.signing_keychain) if args.signing_keychain else None,
                             args.certificate_sha1,
                             str(args.notary_keychain) if args.notary_keychain else None,
                             args.sparkle_account, 2, getattr(args, "certificate_policy", None))
    replacing = bool(getattr(args, "replace", False))
    write_release_profile(path, profile, replace=replacing)
    print(f"Private machine selectors {'replaced' if replacing else 'created'}: {path}. "
          "No credentials were imported or probed.")
    if replacing:
        print("Run release.py setup again before the next publish, because the setup proof binds these selectors.")
    return 0


def run_setup(root: Path, profile_path: Path | None) -> int:
    repository = resolve_repository_identity(root, "origin").github_repository
    _verify_public_repository(root, repository)
    path = profile_path.expanduser().absolute() if profile_path else _default_profile_path(repository)
    profile = load_release_profile(path)
    if profile.repository != repository:
        raise ReleaseError("release profile repository does not match origin")
    environment = sanitized_publish_environment(os.environ.copy())
    request = _profile_request(_base_request(root, "preview", _head_commit(root, environment),
                                             github_repository=repository), profile, path)
    operations = LocalReleaseOperations(root, repository, environment)
    request = operations.select_signing_certificate(request)
    operations.doctor_credentials(replace(request, credential_probe_mode="setup"))
    print(f"Credential setup proof created: {request.setup_receipt}")
    return 0


# Limits of the independent verify, in seconds (RELEASE-SMOKE-NO-WHOLE-CALL-TIMEOUT). The three Apple tools take the 180 seconds
# that signing_pipeline.py (command_timeout) and the builder (bounded_credential_command) give the same tools. The tool smoke
# bounds its own steps (five staging steps at 120 seconds and four checks at 60 seconds, 840 seconds together), so its whole call
# takes that sum and a margin of 60 seconds, and the smoke's own words come out before this limit ends it.
VERIFY_TOOL_TIMEOUT_SECONDS = 180
VERIFY_SMOKE_TIMEOUT_SECONDS = 900


def _step_name(command: list[str]) -> str:
    """The command and the words after it up to the first path, as the name of the step in the words of a timeout."""
    words = [Path(command[0]).name]
    for argument in command[1:]:
        if argument.startswith("/"):
            break
        words.append(argument)
    return " ".join(words)


class SubprocessRunner:
    def __init__(self, root: Path, environment: dict[str, str] | None = None):
        self.root = root
        self.environment = os.environ.copy()
        self.github_repository = ""
        if environment:
            self.environment.update(environment)
            configured_repository = environment.get("GH_REPO", "")
            if configured_repository:
                self.github_repository = (
                    configured_repository
                    if configured_repository.startswith("github.com/")
                    else f"github.com/{configured_repository}"
                )
                self.environment["GH_REPO"] = self.github_repository
                self.environment.pop("GH_HOST", None)
        self.environment.pop(COORDINATOR_CAPABILITY_ENV, None)
        # Only the coordinator may name a recovery candidate, never the operator's shell.
        self.environment.pop(SPARKLE_RECOVERY_VERSION_ENV, None)
        self.environment.pop(SPARKLE_RECOVERY_ENCLOSURE_ENV, None)
        self.environment.update(GIT_TERMINAL_PROMPT="0", GH_PROMPT_DISABLED="1", GIT_SSH_COMMAND="ssh -oBatchMode=yes -oConnectTimeout=20")

    def run(
        self,
        command: list[str],
        *,
        capture: bool = False,
        env: dict[str, str] | None = None,
        check: bool = True,
        timeout: float | None = None,
    ) -> subprocess.CompletedProcess[str]:
        effective_command = command
        if command and command[0] == "gh" and self.github_repository:
            effective_command = [
                "gh",
                "--repo",
                self.github_repository,
                *command[1:],
            ]
        command_environment = self.environment.copy()
        if env:
            command_environment.update(env)
        started = time.monotonic()
        if (command and command[0] in {"git", "gh"}) or timeout is not None:
            result = run_bounded(effective_command, cwd=self.root, env=command_environment, timeout=timeout or 180)
            if not capture:
                sys.stdout.write(result.stdout or "")
                sys.stderr.write(result.stderr or "")
        else:
            result = subprocess.run(
                effective_command, cwd=self.root, env=command_environment,
                stdin=subprocess.DEVNULL, text=True,
                stdout=subprocess.PIPE if capture else None,
                stderr=subprocess.PIPE if capture else None, check=False,
            )
        phase = Path(command[0]).name
        for argument in command[1:3]:
            if Path(argument).suffix in {".py", ".sh"}:
                phase = Path(argument).name
                break
        _record_timing(phase, time.monotonic() - started, result.returncode)
        if timeout is not None and getattr(result, "timed_out", False):
            # A command that never returns ends here with the step named and the privacy prompt as the likely cause, since
            # these commands read the release folder (RELEASE-SMOKE-NO-WHOLE-CALL-TIMEOUT).
            raise ReleaseError(timeout_words(_step_name(command), timeout, local_files=True))
        if capture and len((result.stdout or "").encode()) > MAX_JSON_BYTES:
            raise ReleaseError(f"command output exceeded bound: {command[0]}")
        if check and result.returncode != 0:
            raise ReleaseError(
                f"command failed with exit {result.returncode}: {command[0]}"
                f"{_signing_exit_note(command, result.returncode)}"
            )
        return result

    def text(self, command: list[str]) -> str:
        return self.run(command, capture=True).stdout or ""

    def json(self, command: list[str]) -> Any:
        raw = self.text(command)
        try:
            return json.loads(raw)
        except json.JSONDecodeError as error:
            raise ReleaseError(
                f"command returned invalid JSON: {command[0]}"
            ) from error


def _repository_identity(
    runner: SubprocessRunner,
    remote: str,
    expected_repository: str | None = None,
) -> RepositoryIdentity:
    fetch = runner.run(
        ["git", "remote", "get-url", "--all", remote],
        capture=True,
        check=False,
    )
    push = runner.run(
        ["git", "remote", "get-url", "--all", "--push", remote],
        capture=True,
        check=False,
    )
    if fetch.returncode != 0 or push.returncode != 0:
        raise ReleaseError("selected Git remote is unavailable")
    try:
        return repository_identity_from_endpoints(
            remote,
            [line for line in (fetch.stdout or "").splitlines() if line.strip()],
            [line for line in (push.stdout or "").splitlines() if line.strip()],
            expected_repository,
        )
    except RepositoryIdentityError as error:
        raise ReleaseError(str(error)) from error


def _candidate_receipt_identity(
    root: Path, receipt_path: Path, channel: str
) -> CandidateIdentity:
    receipt = _read_bounded_json(receipt_path, "unsigned candidate receipt")
    try:
        commit = receipt["source"]["commit"]
        release = receipt["release"]
        receipt_channel = release["channel"]
        version = release["version"]
        scratch = receipt["build"]["scratchPath"]
    except (KeyError, TypeError) as error:
        raise ReleaseError(
            "unsigned candidate receipt identity is incomplete"
        ) from error
    if not isinstance(commit, str) or HEX_COMMIT.fullmatch(commit) is None:
        raise ReleaseError("unsigned candidate receipt commit is invalid")
    if receipt_channel != channel:
        raise ReleaseError("unsigned candidate receipt channel does not match")
    if not isinstance(version, str) or CALVER.fullmatch(version) is None:
        raise ReleaseError("unsigned candidate receipt version is not canonical CalVer")
    if not isinstance(scratch, str) or not scratch.startswith("/"):
        raise ReleaseError("unsigned candidate receipt scratch path is invalid")
    return CandidateIdentity(
        receipt=receipt_path,
        tag=f"v{version}",
        commit=commit,
        version=version,
        scratch_path=Path(scratch),
    )


def verify_candidate_receipt_exact(
    root: Path,
    receipt_path: Path,
    channel_name: str,
    runner: SubprocessRunner,
    *,
    expected_commit: str | None = None,
    remote: str = "origin",
    github_repository: str | None = None,
) -> CandidateIdentity:
    """Run the canonical receipt verifier and return its trusted identity."""
    identity = _candidate_receipt_identity(root, receipt_path, channel_name)
    current_commit = runner.text(["git", "rev-parse", "HEAD"]).strip()
    selected_commit = current_commit if expected_commit is None else expected_commit
    if HEX_COMMIT.fullmatch(selected_commit) is None:
        raise ReleaseError("expected candidate commit is invalid")
    if selected_commit != identity.commit:
        raise ReleaseError("candidate receipt commit does not match expected commit")
    channel = load_contract(root / "config/release-contract.json").channel(channel_name)
    app = identity.receipt.parent / channel.appBundleFilename
    arguments = [
        "verify",
        "--app",
        str(app),
        "--receipt",
        str(identity.receipt),
        "--channel",
        channel_name,
        "--cache-root",
        runner.environment.get(
            "LUNGFISH_RELEASE_CACHE_ROOT",
            "/private/var/tmp/lungfish-release-cache",
        ),
        "--remote",
        remote,
    ]
    if github_repository:
        arguments.extend(["--github-repository", github_repository])
    if current_commit == selected_commit:
        runner.run(
            [str(root / "scripts/release/release-candidate-receipt.py"), *arguments],
            capture=True,
            env={"PYTHONDONTWRITEBYTECODE": "1"},
        )
    else:
        with tempfile.TemporaryDirectory(prefix="lungfish-receipt-verify-") as temporary:
            checkout = Path(temporary) / "source"
            runner.run(
                ["git", "worktree", "add", "--detach", str(checkout), selected_commit],
                capture=True,
            )
            try:
                SubprocessRunner(checkout, runner.environment).run(
                    [
                        str(checkout / "scripts/release/release-candidate-receipt.py"),
                        *arguments,
                    ],
                    capture=True,
                    env={"PYTHONDONTWRITEBYTECODE": "1"},
                )
            finally:
                runner.run(
                    ["git", "worktree", "remove", "--force", str(checkout)],
                    capture=True,
                )
    return identity


def _remote_tag_commit(raw: str, tag: str) -> tuple[str, str]:
    direct = ""
    peeled = ""
    for line in raw.splitlines():
        fields = line.split()
        if len(fields) != 2:
            raise ReleaseError("remote tag response is malformed")
        commit, ref = fields
        if HEX_COMMIT.fullmatch(commit) is None:
            raise ReleaseError("remote tag response commit is malformed")
        if ref == f"refs/tags/{tag}":
            if direct:
                raise ReleaseError("remote tag response is ambiguous")
            direct = fields[0]
        elif ref == f"refs/tags/{tag}^{{}}":
            if peeled:
                raise ReleaseError("remote tag response is ambiguous")
            peeled = fields[0]
        else:
            raise ReleaseError("remote tag response is out of scope")
    return direct, peeled


def _remote_release_payload(
    runner: SubprocessRunner, tag: str, label: str
) -> dict[str, Any] | None:
    result = runner.run(
        [
            "gh",
            "release",
            "view",
            tag,
            "--json",
            "targetCommitish,isPrerelease,isDraft,assets,url",
        ],
        capture=True,
        check=False,
    )
    if result.returncode == 1:
        return None
    if result.returncode != 0:
        raise ReleaseError(f"could not inspect {label}")
    try:
        payload = json.loads(result.stdout or "")
    except json.JSONDecodeError as error:
        raise ReleaseError(f"{label} response is malformed") from error
    if not isinstance(payload, dict):
        raise ReleaseError(f"{label} response is malformed")
    return payload


def _publication_asset_state(
    payload: dict[str, Any],
    expected_name: str,
    label: str,
    local_identity: tuple[str, int] | None = None,
    *,
    require_local_identity: bool = False,
) -> str:
    assets = payload.get("assets")
    if not isinstance(assets, list):
        raise ReleaseError(f"{label} assets are malformed")
    matches = [
        asset
        for asset in assets
        if isinstance(asset, dict) and asset.get("name") == expected_name
    ]
    if not matches:
        return "incomplete"
    if len(matches) != 1:
        raise ReleaseError(f"{label} asset is ambiguous")
    asset = matches[0]
    digest = asset.get("digest")
    size = asset.get("size")
    if (
        not isinstance(digest, str)
        or not digest.startswith("sha256:")
        or HEX_SHA256.fullmatch(digest.removeprefix("sha256:")) is None
        or type(size) is not int
        or size <= 0
    ):
        raise ReleaseError(f"{label} asset digest or size is malformed")
    if require_local_identity:
        if local_identity is None:
            return "incomplete"
        local_digest, local_size = local_identity
        if digest != f"sha256:{local_digest}" or size != local_size:
            return "incomplete"
    return "complete"


def _publication_release_state(
    payload: dict[str, Any] | None,
    *,
    identity: CandidateIdentity,
    prerelease: bool,
    asset_name: str,
    label: str,
    local_identity: tuple[str, int] | None = None,
    require_local_identity: bool = False,
) -> str:
    if payload is None:
        return "incomplete"
    if payload.get("targetCommitish") != identity.commit:
        raise ReleaseError(f"{label} target is not the candidate commit")
    if payload.get("isDraft") is not False:
        raise ReleaseError(f"{label} is a draft")
    if payload.get("isPrerelease") is not prerelease:
        raise ReleaseError(f"{label} channel state is wrong")
    return _publication_asset_state(
        payload,
        asset_name,
        label,
        local_identity,
        require_local_identity=require_local_identity,
    )


def _optional_local_mutable_identities(
    root: Path,
    channel_name: str,
    identity: CandidateIdentity,
    *,
    primary_filename: str,
    bridge_filename: str | None,
) -> tuple[tuple[str, int] | None, tuple[str, int] | None]:
    receipt_path = identity.receipt
    metadata_path = receipt_path.parent / "release-metadata.txt"
    if not metadata_path.exists() and not metadata_path.is_symlink():
        return None, None
    metadata = _metadata(metadata_path)
    if metadata.get("version") != identity.version:
        raise ReleaseError("local completion metadata version conflicts with candidate")
    if metadata.get("channel") != channel_name:
        raise ReleaseError("local completion metadata channel conflicts with candidate")
    if metadata.get("git_commit") != identity.commit:
        raise ReleaseError("local completion metadata commit conflicts with candidate")

    release_dir = receipt_path.parent.resolve(strict=True)

    def local_identity_for(
        path_key: str,
        digest_key: str,
        size_key: str,
        expected_filename: str,
        label: str,
    ) -> tuple[str, int] | None:
        value = metadata.get(path_key, "")
        digest = metadata.get(digest_key, "")
        size_value = metadata.get(size_key, "")
        if not value and not digest and not size_value:
            return None
        if not value or not digest or not size_value:
            raise ReleaseError(f"{label} local completion identity is incomplete")
        if HEX_SHA256.fullmatch(digest) is None or not size_value.isdigit():
            raise ReleaseError(f"{label} local completion identity is malformed")
        size = int(size_value)
        if size <= 0:
            raise ReleaseError(f"{label} local completion size is malformed")
        raw_path = Path(value)
        path = raw_path if raw_path.is_absolute() else root / raw_path
        expected_path = release_dir / "sparkle-appcast" / expected_filename
        if path != expected_path:
            raise ReleaseError(
                f"{label} local completion path is not the contract artifact"
            )
        current = release_dir
        for part in ("sparkle-appcast", expected_filename):
            current /= part
            try:
                component = current.lstat()
            except FileNotFoundError:
                return None
            except OSError as error:
                raise ReleaseError(
                    f"{label} local completion path is unavailable"
                ) from error
            if stat.S_ISLNK(component.st_mode):
                raise ReleaseError(f"{label} local completion path contains a symlink")
        if path.resolve(strict=True) != expected_path:
            raise ReleaseError(f"{label} local completion path is not canonical")
        info = path.lstat()
        if not stat.S_ISREG(info.st_mode) or stat.S_ISLNK(info.st_mode):
            raise ReleaseError(f"{label} local completion artifact is unsafe")
        if info.st_size != size or _sha256_file(path) != digest:
            raise ReleaseError(
                f"{label} local completion identity conflicts with bytes"
            )
        return digest, size

    primary = local_identity_for(
        "sparkle_appcast_path",
        "sparkle_appcast_sha256",
        "sparkle_appcast_size",
        primary_filename,
        "primary appcast",
    )
    bridge = None
    if bridge_filename:
        bridge = local_identity_for(
            "sparkle_bridge_appcast_path",
            "sparkle_bridge_appcast_sha256",
            "sparkle_bridge_appcast_size",
            bridge_filename,
            "legacy bridge appcast",
        )
    return primary, bridge


def tagged_publication_state(
    root: Path,
    remote: str,
    channel_name: str,
    identity: CandidateIdentity,
    expected_repository: str | None = None,
) -> str:
    """Classify an exact tagged transaction as incomplete or complete.

    Existing conflicting release state fails closed. The selected Git remote is
    the sole source of repository identity for both Git and GitHub inspection.
    """

    try:
        repository = resolve_repository_identity(root, remote, expected_repository)
    except RepositoryIdentityError as error:
        raise ReleaseError(str(error)) from error
    environment = {"GH_REPO": repository.github_repository}
    try:
        environment["DEVELOPER_DIR"] = str(resolve_developer_dir(os.environ))
    except XcodeSelectionError as error:
        raise ReleaseError(str(error)) from error
    runner = SubprocessRunner(root, environment)
    raw = runner.text(
        [
            "git",
            "ls-remote",
            "--tags",
            remote,
            f"refs/tags/{identity.tag}",
            f"refs/tags/{identity.tag}^{{}}",
        ]
    )
    direct, peeled = _remote_tag_commit(raw, identity.tag)
    if not direct and not peeled:
        return "untagged"
    if not direct or not peeled or peeled != identity.commit:
        raise ReleaseError("current release tag is not exact for the candidate commit")

    exact_receipt = candidate_receipt_path(root, channel_name, identity.commit)
    verified_identity = verify_candidate_receipt_exact(
        root,
        exact_receipt,
        channel_name,
        runner,
        expected_commit=identity.commit,
        remote=remote,
        github_repository=repository.github_repository,
    )
    if (
        verified_identity.commit != identity.commit
        or verified_identity.version != identity.version
        or verified_identity.tag != identity.tag
    ):
        raise ReleaseError("verified candidate receipt conflicts with tagged identity")
    identity = verified_identity

    contract = load_contract(root / "config/release-contract.json")
    channel = contract.channel(channel_name)
    local_primary, local_bridge = _optional_local_mutable_identities(
        root,
        channel_name,
        identity,
        primary_filename=channel.appcastFilename,
        bridge_filename=(
            channel.legacyBridgeAppcastFilename if channel.legacyBridgeRelease else None
        ),
    )
    checks = [
        _publication_release_state(
            _remote_release_payload(runner, identity.tag, "immutable release"),
            identity=identity,
            prerelease=channel.githubPrerelease,
            asset_name=f"Lungfish-{identity.version}-arm64.dmg",
            label="immutable release",
        ),
        _publication_release_state(
            _remote_release_payload(
                runner, channel.sparkleRelease, "mutable Sparkle feed"
            ),
            identity=identity,
            prerelease=True,
            asset_name=channel.appcastFilename,
            label="mutable Sparkle feed",
            local_identity=local_primary,
            require_local_identity=True,
        ),
    ]
    if channel.legacyBridgeRelease:
        if not channel.legacyBridgeAppcastFilename:
            raise ReleaseError("legacy Sparkle bridge filename is unavailable")
        checks.append(
            _publication_release_state(
                _remote_release_payload(
                    runner, channel.legacyBridgeRelease, "legacy Sparkle bridge"
                ),
                identity=identity,
                prerelease=True,
                asset_name=channel.legacyBridgeAppcastFilename,
                label="legacy Sparkle bridge",
                local_identity=local_bridge,
                require_local_identity=True,
            )
        )
    return "complete" if all(state == "complete" for state in checks) else "incomplete"


_SIGNING_EXIT_NOTES = {
    75: (
        " (Apple has not finished notarizing, status In Progress. Run the same"
        " publish command again, which polls the same submission)"
    ),
    76: (
        " (the signing pipeline stopped and retained its signing transaction."
        " The Signing transaction retained line above says why, or the status"
        " line above when it reads AmbiguousUpload. Keep signing-transaction"
        " and read Durable signing recovery in the releasing-lungfish skill"
        " before any rerun)"
    ),
}


def _signing_exit_note(command: list[str], status: int) -> str:
    """Name exit 75 and 76 of the builder, which ends with the signing pipeline's status."""
    if status in _SIGNING_EXIT_NOTES and any(
        Path(part).name == "build-notarized-dmg.sh" for part in command
    ):
        return _SIGNING_EXIT_NOTES[status]
    return ""


def _draft_release_refusal(tag: str) -> str:
    return (
        f"GitHub release {tag} is a draft, which publish cannot resume. The manual step"
        f" is to run `gh release view {tag} --json isDraft,assets`. If its DMG asset digest"
        f" equals the candidate's DMG, publish it with `gh release edit {tag} --draft=false`."
        f" If it has no asset or a wrong one, delete it with `gh release delete {tag}` and"
        " never add --cleanup-tag, so the tag stays. Then run the same publish command again."
    )


def _receipt_build(receipt_path: Path) -> str:
    """The receipt's planned Sparkle build, or an empty string when it is not a positive integer."""
    release = _read_bounded_json(receipt_path, "unsigned candidate receipt").get("release")
    build = release.get("build") if isinstance(release, dict) else None
    if isinstance(build, str) and build.isdigit() and int(build) > 0:
        return build
    return ""


def _recovery_floor_environment(
    request: ReleaseRequest, identity: CandidateIdentity
) -> dict[str, str]:
    """The candidate's version and the enclosure URL its appcast item carries."""
    repository = request.github_repository.removeprefix("github.com/")
    return {
        SPARKLE_RECOVERY_VERSION_ENV: identity.version,
        SPARKLE_RECOVERY_ENCLOSURE_ENV: (
            f"https://github.com/{repository}/releases/download/{identity.tag}/"
            f"Lungfish-{identity.version}-arm64.dmg"
        ),
    }


def _metadata(path: Path) -> dict[str, str]:
    try:
        info = path.lstat()
    except OSError as error:
        raise ReleaseError("release metadata is unavailable") from error
    if not stat.S_ISREG(info.st_mode) or stat.S_ISLNK(info.st_mode):
        raise ReleaseError("release metadata must be a regular file")
    if info.st_size <= 0 or info.st_size > MAX_METADATA_BYTES:
        raise ReleaseError("release metadata size is invalid")
    values: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        key, separator, value = line.partition("=")
        if not separator or not re.fullmatch(r"[A-Za-z0-9_]+", key):
            raise ReleaseError("release metadata has a malformed record")
        if key in values:
            raise ReleaseError("release metadata contains a duplicate key")
        values[key] = value
    return values


def _contained_artifact(
    root: Path, release_dir: Path, value: str, label: str
) -> Path:
    if not value:
        raise ReleaseError(f"release metadata is missing {label}")
    path = Path(value)
    if not path.is_absolute():
        path = root / path
    resolved = path.resolve(strict=True)
    try:
        resolved.relative_to(release_dir.resolve(strict=True))
    except ValueError as error:
        raise ReleaseError(
            f"{label} is outside the verified release directory"
        ) from error
    return resolved


def _verify_exact_remote_asset(
    payload: dict[str, Any], local_path: Path, expected_name: str, label: str
) -> None:
    try:
        info = local_path.lstat()
    except OSError as error:
        raise ReleaseError(f"{label} local artifact is unavailable") from error
    if not stat.S_ISREG(info.st_mode) or stat.S_ISLNK(info.st_mode):
        raise ReleaseError(f"{label} local artifact must be a regular file")
    assets = payload.get("assets")
    if not isinstance(assets, list):
        raise ReleaseError(f"{label} assets are malformed")
    matches = [
        asset
        for asset in assets
        if isinstance(asset, dict) and asset.get("name") == expected_name
    ]
    if len(matches) != 1:
        qualifier = "missing" if not matches else "ambiguous"
        raise ReleaseError(f"{label} asset is {qualifier}: {expected_name}")
    asset = matches[0]
    digest = _sha256_file(local_path)
    if asset.get("digest") != f"sha256:{digest}":
        raise ReleaseError(f"{label} digest is wrong or unavailable")
    remote_size = asset.get("size")
    if type(remote_size) is not int or remote_size != info.st_size:
        raise ReleaseError(f"{label} size is wrong or unavailable")


def _verify_mutable_release_identity(
    payload: Any, identity: CandidateIdentity, label: str
) -> dict[str, Any]:
    if not isinstance(payload, dict):
        raise ReleaseError(f"{label} response is malformed")
    if payload.get("targetCommitish") != identity.commit:
        raise ReleaseError(f"{label} target is not the candidate commit")
    if payload.get("isDraft") is not False:
        raise ReleaseError(f"{label} is a draft")
    if payload.get("isPrerelease") is not True:
        raise ReleaseError(f"{label} channel state is wrong")
    return payload


# A patch release (docs/contracts/VERIFICATION-ORDER.md, row A stable release). package stable and publish stable
# take a branch other than main whose HEAD holds the newest Stable tag and no later release tag. The package stamps
# origin main's commit count less one as the build, and the publish checks it again.
PATCH_BUILD_ENV = "LUNGFISH_BUILD_NUMBER"


@dataclass(frozen=True)
class PatchSource:
    """A branch cut from the newest Stable tag, which package stable and publish stable release as a patch."""

    branch: str
    stable_tag: str
    version: str
    newest_tag: str


def _calver_key(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split("."))


def _release_tags(listing: str) -> list[str]:
    """The v<YYYY.M.PATCH> tags of a listing with one name a line."""
    return [name for name in (line.strip() for line in listing.splitlines())
            if name.startswith("v") and CALVER.fullmatch(name[1:])]


def patch_notes_lines(stable_tag: str) -> tuple[str, str, str]:
    """The whole lines a patch release's notes hold beside those of every stable release. The last one stands first
    under `## Included preview releases`, since a patch carries no Preview."""
    return (
        f"Previous versioned release: {stable_tag}",
        f"Stable baseline: {stable_tag}",
        f"Includes no Preview. It patches {stable_tag}.",
    )


class LocalReleaseOperations:
    # The clean commit and the build of the package run in progress, if any.
    _package_source: dict[str, Any] | None = None
    _active_build: PackageBuild | None = None
    # The patch a stable package on a branch cut from the newest Stable tag makes, and the build it stamps, if any.
    _patch: PatchSource | None = None
    _patch_build: str | None = None

    def __init__(
        self,
        root: Path,
        github_repository: str = "",
        environment: dict[str, str] | None = None,
        *,
        credentialless: bool = False,
    ):
        self.root = root.resolve(strict=True)
        selected_environment = os.environ.copy()
        if environment:
            selected_environment.update(environment)
        try:
            developer_dir = resolve_developer_dir(selected_environment)
        except XcodeSelectionError as error:
            raise ReleaseError(str(error)) from error
        selected_environment["DEVELOPER_DIR"] = str(developer_dir)
        for build_variable in ("CC", "CXX", "SDKROOT", "SWIFT_EXEC", "TOOLCHAINS"):
            selected_environment.pop(build_variable, None)
        if github_repository:
            selected_environment["GH_REPO"] = github_repository
        if credentialless:
            selected_environment = sanitized_package_environment(selected_environment)
        self.runner = SubprocessRunner(self.root, selected_environment)
        if credentialless:
            self.runner.environment = sanitized_package_environment(
                self.runner.environment
            )
        self.contract = load_contract(self.root / "config/release-contract.json")

    def _cache_paths(self, request: ReleaseRequest) -> CachePaths:
        identity = _repository_identity(
            self.runner, request.remote, request.github_repository or None
        )
        cache_root = Path(
            self.runner.environment.get(
                "LUNGFISH_RELEASE_CACHE_ROOT",
                "/private/var/tmp/lungfish-release-cache",
            )
        )
        try:
            document = collect_fingerprint_document(
                project_root=self.root,
                repository=f"github.com/{identity.github_repository}",
                repository_key=identity.repository_key,
                deployment_target=self.contract.toolchain.deploymentTarget,
                command_output=self.runner.text,
                cli_info_plist=prepare_identity_plist(self.root, self.contract, request.channel),
            )
            return cache_paths(cache_root, identity.repository_key, document)
        except CacheFingerprintError as error:
            raise ReleaseError(str(error)) from error

    def _paths(self, request: ReleaseRequest) -> tuple[Path, Path, Path]:
        release_dir = request.release_dir.resolve()
        derived_data = self._cache_paths(request).derived_data
        return (
            release_dir / "Lungfish.xcarchive",
            derived_data,
            release_dir,
        )

    def build_linux_executor(self, request: ReleaseRequest) -> Path:
        """Build the app's Linux executor at the clean package commit (QC18 item 1) and return its stage folder.

        scripts/release/linux_executor.py holds the whole build command, so the Linux tier builds the same bytes. A
        failed build or a stripped file with any label of the release scan stops the package before anything else
        compiles, so a package never yields an app without the folder. The builder places the stage in the app.
        """
        pinned = source_identity(self.root)
        if pinned.get("clean") is not True or not pinned.get("commit"):
            raise ReleaseError("package requires a clean checkout")
        if HEX_COMMIT.fullmatch(request.release_dir.name) and pinned["commit"] != request.release_dir.name:
            raise ReleaseError("HEAD moved after package started; start it again")
        stage = self.root / "build/linux-executor/stage"
        build_linux_executor_at(self.root, stage, pinned["commit"], self.runner.environment)
        self._linux_executor_stage = stage
        return stage

    def _validate_release_notes(
        self, request: ReleaseRequest, identity: CandidateIdentity | None = None
    ) -> None:
        self.validate_notes(self.root, request.channel, identity)

    @staticmethod
    def validate_notes(root: Path, channel: str, identity: CandidateIdentity | None = None) -> None:
        """Apply the signer's notes contract before building or pushing a tag.
        The newest docs/release-notes/<YYYY.M.PATCH>.md names the release."""
        try:
            version = release_version(root)
        except ReleaseVersionError as error:
            raise ReleaseError(f"release version is unavailable: {error}") from error
        if CALVER.fullmatch(version) is None:
            raise ReleaseError("release notes source version must be YYYY.M.PATCH")
        if identity is not None and (identity.version != version or identity.tag != f"v{version}"):
            raise ReleaseError("release notes source version does not match the candidate")
        notes_path = root / "docs/release-notes" / f"{version}.md"
        try:
            if notes_path.is_symlink() or not notes_path.is_file():
                raise ReleaseError(f"release notes must be a regular non-symlink file: {notes_path}")
            notes = notes_path.read_text(encoding="utf-8")
        except (OSError, UnicodeError) as error:
            raise ReleaseError(f"release notes are unavailable: {notes_path}") from error
        manifest_path = root / "Sources/LungfishWorkflow/Resources/ManagedTools/third-party-tools-lock.json"
        manifest = _read_bounded_json(manifest_path, "release notes dependency manifest")
        dependency_set = manifest.get("dependencySet")
        if not isinstance(dependency_set, str) or not dependency_set.strip():
            raise ReleaseError("release notes dependency manifest has no dependencySet")
        channel_label = {"preview": "Preview", "stable": "Stable"}.get(channel)
        if channel_label is None:
            raise ReleaseError("release notes require a preview or stable channel")
        required = [
            (f"Channel: {channel_label}", re.escape(f"Channel: {channel_label}")),
            ("Previous versioned release: v<version>", r"Previous versioned release: v\S+"),
            ("Stable baseline: <baseline>", r"Stable baseline: \S.*"),
            (f"Dependency set: {dependency_set}", re.escape(f"Dependency set: {dependency_set}")),
            ("## Dependency versions", re.escape("## Dependency versions")),
        ]
        if channel == "stable":
            required.append(("## Included preview releases", re.escape("## Included preview releases")))
        for label, pattern in required:
            if not any(re.fullmatch(pattern, line) for line in notes.splitlines()):
                raise ReleaseError(f"release notes are missing required audit field: {label} ({notes_path})")

    def verify_package_source(self, request: ReleaseRequest) -> None:
        self._validate_release_notes(request)
        shallow = self.runner.text(
            ["git", "rev-parse", "--is-shallow-repository"]
        ).strip()
        if shallow != "false":
            raise ReleaseError("package source history is shallow")
        branch = self.runner.text(["git", "branch", "--show-current"]).strip()
        if branch == request.main_branch:
            return
        if branch:
            patch = self._patch_source(request, branch)
            if patch is not None:
                self._require_patch(patch)
                self._require_remote_tags_known(request)
                if self.runner.environment.get(PATCH_BUILD_ENV):
                    raise ReleaseError(
                        f"a patch package stamps its own build number, so unset {PATCH_BUILD_ENV} and package again"
                    )
                self._patch = patch
                print(f"Patch release {patch.version}: {branch} holds {patch.stable_tag} and no later release tag.")
            # Unsigned branch candidates are reviewable; publish separately enforces main ancestry.
            return
        head = self.runner.text(["git", "rev-parse", "HEAD"]).strip()
        remote_main = self.runner.run(
            [
                "git",
                "rev-parse",
                "--verify",
                f"refs/remotes/{request.remote}/{request.main_branch}",
            ],
            capture=True,
            check=False,
        )
        if remote_main.returncode == 0 and (remote_main.stdout or "").strip() == head:
            return
        tags = [
            line.strip()
            for line in self.runner.text(
                ["git", "tag", "--points-at", "HEAD"]
            ).splitlines()
            if line.strip()
        ]
        versioned = [
            tag
            for tag in tags
            if tag.startswith("v") and CALVER.fullmatch(tag[1:])
        ]
        if len(versioned) != 1:
            raise ReleaseError("detached package source is not an exact release tag")
        notes = self.root / "docs/release-notes" / f"{versioned[0][1:]}.md"
        try:
            text = notes.read_text(encoding="utf-8")
        except OSError as error:
            raise ReleaseError("detached release tag has no committed release notes") from error
        expected = "Preview" if request.channel == "preview" else "Stable"
        if not re.search(rf"(?m)^Channel: {expected}$", text):
            raise ReleaseError(
                "detached release tag channel does not match package channel"
            )

    def verify_source_history(self, request: ReleaseRequest) -> None:
        shallow = self.runner.text(
            ["git", "rev-parse", "--is-shallow-repository"]
        ).strip()
        if shallow != "false":
            raise ReleaseError("release source history is shallow")
        branch = self.runner.text(["git", "branch", "--show-current"]).strip()
        if branch != request.main_branch:
            patch = self._patch_source(request, branch)
            if patch is None:
                raise ReleaseError(
                    f"release source must be on {request.main_branch}, not {branch or 'detached HEAD'}"
                )
            self._verify_patch_history(request, patch)
            return
        head = self.runner.text(["git", "rev-parse", "HEAD"]).strip()
        remote_main = self.runner.text(
            [
                "git",
                "ls-remote",
                "--heads",
                request.remote,
                f"refs/heads/{request.main_branch}",
            ]
        )
        records = [line.split() for line in remote_main.splitlines() if line.strip()]
        expected_ref = f"refs/heads/{request.main_branch}"
        if len(records) != 1 or len(records[0]) != 2 or records[0][1] != expected_ref:
            raise ReleaseError("current remote main identity is unavailable")
        remote_commit = records[0][0]
        if HEX_COMMIT.fullmatch(remote_commit) is None:
            raise ReleaseError("current remote main identity is malformed")
        ancestor = self.runner.run(
            ["git", "merge-base", "--is-ancestor", remote_commit, head],
            capture=True,
            check=False,
        )
        if ancestor.returncode != 0:
            raise ReleaseError("release checkout is not current with remote main")

    def _patch_source(self, request: ReleaseRequest, branch: str) -> PatchSource | None:
        """The patch this stable package or publish makes, or None (docs/contracts/VERIFICATION-ORDER.md, row A
        stable release).

        A patch runs on a branch other than main whose HEAD holds the newest Stable tag, a v<YYYY.M.PATCH> tag whose
        notes at the tag read `Channel: Stable`, and no later release tag. The release's own tag on HEAD, which a
        publish rerun finds, counts as neither. Every other source keeps the checks and words of a release from main.
        """
        if request.channel != "stable" or not branch or branch == request.main_branch:
            return None
        try:
            version = release_version(self.root)
        except ReleaseVersionError:
            return None
        tags = _release_tags(self.runner.text(["git", "tag", "--list", "v*"]))
        own = f"v{version}"
        if own in tags:
            head = self.runner.text(["git", "rev-parse", "HEAD"]).strip()
            if self.runner.text(["git", "rev-parse", f"refs/tags/{own}^{{commit}}"]).strip() == head:
                tags.remove(own)
        stable = None
        for tag in sorted(tags, key=lambda name: _calver_key(name[1:]), reverse=True):
            notes = self.runner.run(
                ["git", "show", f"refs/tags/{tag}:docs/release-notes/{tag[1:]}.md"], capture=True, check=False
            )
            if notes.returncode == 0 and re.search(r"(?m)^Channel: Stable$", notes.stdout or ""):
                stable = tag
                break
        if stable is None:
            return None
        held = [name for name in _release_tags(self.runner.text(["git", "tag", "--merged", "HEAD", "--list", "v*"]))
                if name in tags]
        if stable not in held or any(_calver_key(name[1:]) > _calver_key(stable[1:]) for name in held):
            return None
        newest = max(tags, key=lambda name: _calver_key(name[1:]))
        return PatchSource(branch=branch, stable_tag=stable, version=version, newest_tag=newest)

    def _require_patch(self, patch: PatchSource) -> None:
        """A patch's version is newer than every release tag, and its notes hold the lines of patch_notes_lines."""
        if _calver_key(patch.version) <= _calver_key(patch.newest_tag[1:]):
            raise ReleaseError(
                f"patch version {patch.version} is not newer than every release tag, since {patch.newest_tag} is "
                "the newest. Commit docs/release-notes/<version>.md with a newer version agreed with the next "
                "Preview, then run the command again"
            )
        notes_path = self.root / "docs/release-notes" / f"{patch.version}.md"
        try:
            lines = notes_path.read_text(encoding="utf-8").splitlines()
        except (OSError, UnicodeError) as error:
            raise ReleaseError(f"release notes are unavailable: {notes_path}") from error
        previous, baseline, included = patch_notes_lines(patch.stable_tag)
        for line in (previous, baseline):
            if line not in lines:
                raise ReleaseError(f"patch release notes need the line {line} ({notes_path})")
        heading = "## Included preview releases"
        below = lines[lines.index(heading) + 1:] if heading in lines else []
        if next((line for line in below if line.strip()), "") != included:
            raise ReleaseError(
                f"patch release notes need the line {included} first under {heading} ({notes_path})"
            )

    def _remote_main_count(self, request: ReleaseRequest) -> int:
        """The commit count of origin main's head. Every main-line release from now on counts at least this many,
        since publish takes only a descendant of origin main's head and main moves only by fast-forward."""
        raw = self.runner.text(["git", "ls-remote", "--heads", request.remote, f"refs/heads/{request.main_branch}"])
        records = [line.split() for line in raw.splitlines() if line.strip()]
        if (len(records) != 1 or len(records[0]) != 2 or records[0][1] != f"refs/heads/{request.main_branch}"
                or HEX_COMMIT.fullmatch(records[0][0]) is None):
            raise ReleaseError("current remote main identity is unavailable")
        counted = self.runner.run(["git", "rev-list", "--count", records[0][0]], capture=True, check=False)
        count = (counted.stdout or "").strip()
        if counted.returncode != 0 or not count.isdigit():
            raise ReleaseError(
                f"a patch build number needs origin {request.main_branch}'s head {records[0][0][:12]} in this "
                f"checkout. Run git fetch {request.remote} {request.main_branch}, then run the command again"
            )
        return int(count)

    def _select_patch_build(self, request: ReleaseRequest) -> str:
        """The build of a patch package, origin main's count less one, checked above every feed a stable publish
        reads. No main-line release can make it, since each counts at least origin main's count."""
        count = self._remote_main_count(request)
        planned = str(count - 1)
        try:
            self.validate_sparkle_build_number(request, planned=planned)
        except ReleaseError as error:
            raise ReleaseError(
                f"patch build {planned} (origin {request.main_branch}'s count {count} less one) is not above every "
                f"build in the feeds a stable publish reads ({error}). Package the patch once origin "
                f"{request.main_branch} is two commits or more past the newest published build"
            ) from error
        print(f"Patch build {planned}: origin {request.main_branch}'s count {count} less one, above every feed.")
        self._patch_build = planned
        return planned

    def _verify_patch_receipt(self, receipt: Path) -> None:
        build = _receipt_build(receipt)
        if build != self._patch_build:
            raise ReleaseError(
                f"patch candidate receipt build {build or 'missing'} is not the stamped build {self._patch_build}"
            )

    def _require_remote_tags_known(self, request: ReleaseRequest) -> None:
        """Origin holds no release tag this checkout lacks, so that the newest Stable tag read here is the true one.
        A patch package and a patch publish both ask."""
        raw = self.runner.text(["git", "ls-remote", "--tags", request.remote, "refs/tags/v*"])
        remote = {fields[1].removeprefix("refs/tags/").removesuffix("^{}")
                  for fields in (line.split() for line in raw.splitlines()) if len(fields) == 2}
        local = set(_release_tags(self.runner.text(["git", "tag", "--list", "v*"])))
        missing = sorted((name for name in _release_tags("\n".join(remote)) if name not in local),
                         key=lambda name: _calver_key(name[1:]))
        if missing:
            raise ReleaseError(
                f"{request.remote} holds release tags this checkout lacks ({', '.join(missing)}), so the newest "
                f"Stable tag is not known here. Run git fetch --tags {request.remote}, then run the command again"
            )

    def _verify_patch_history(self, request: ReleaseRequest, patch: PatchSource) -> None:
        """A patch publish checks the version and notes again, that this checkout holds every release tag of origin,
        so that the newest Stable tag is the one it names, and that the receipt's build is below origin main's
        count, so that no main-line release can make it."""
        self._require_patch(patch)
        self._require_remote_tags_known(request)
        count = self._remote_main_count(request)
        build = _receipt_build(request.receipt)
        if not build:
            raise ReleaseError("patch publish needs the build of the candidate receipt")
        if int(build) >= count:
            raise ReleaseError(
                f"patch build {build} is not below origin {request.main_branch}'s count {count}, so a main-line "
                "release could make it. Package the patch again"
            )

    def select_signing_certificate(self, request: ReleaseRequest) -> ReleaseRequest:
        """Turn the profile's certificate choice into one SHA-1 before any doctor or builder runs.

        Signing by SHA-1 stays unambiguous while an old and a G2 certificate share one name, and the
        doctor, the setup proof and the builder all check and use the same certificate. Read-only.
        """
        try:
            selection = select_from_keychain(
                lambda argv: self.runner.run(argv, capture=True, check=False),
                name=request.signing_identity,
                certificate_sha1=request.certificate_sha1,
                policy=request.certificate_policy,
                keychain=str(request.signing_keychain) if request.signing_keychain else None,
            )
        except SigningIdentityError as error:
            raise SigningSelectionError(str(error)) from error
        return replace(request, certificate_sha1=selection.identity.sha1)

    def doctor_credentials(self, request: ReleaseRequest) -> None:
        command = [
            sys.executable,
            str(SCRIPT_DIR / "release-doctor.py"),
            "--mode",
            "credentials",
            "--channel",
            request.channel,
            "--signing-identity",
            request.signing_identity,
            "--team-id",
            request.team_id,
            "--notary-profile",
            request.notary_profile,
            "--remote",
            request.remote,
            "--github-repository",
            request.github_repository,
        ]
        command.extend(_credential_arguments(request))
        command.extend(["--credential-probe-mode", request.credential_probe_mode])
        if request.sparkle_ed_key_file is not None:
            command.extend(["--sparkle-ed-key-file", str(request.sparkle_ed_key_file)])
        self.runner.run(command)

    def doctor_package(self, request: ReleaseRequest) -> None:
        # This is the coordinator's request-level gate. The builder repeats the
        # Doctor at its destructive mutation boundary as defense for direct use.
        self._preflight_app_smoke(request)
        archive, derived, release_dir = self._paths(request)
        selected_cache = self._cache_paths(request)
        scratch = selected_cache.swiftpm
        self.runner.run(
            [
                sys.executable,
                str(SCRIPT_DIR / "release-doctor.py"),
                "--mode",
                "package",
                "--channel",
                request.channel,
                "--scratch-path",
                str(scratch),
                "--release-dir",
                str(release_dir),
                "--archive-path",
                str(archive),
                "--derived-data-path",
                str(derived),
                "--cache-root",
                str(selected_cache.namespace.parents[2]),
                "--cache-fingerprint",
                selected_cache.fingerprint,
                "--remote",
                request.remote,
                "--github-repository",
                request.github_repository,
            ]
        )
        if self.contract.gates.dependencyPolicy == "installed":
            verify_dependency_receipt_file(self.root, request.dependency_receipt)
            self._managed_gate_python(request)

    def _preflight_app_smoke(self, request: ReleaseRequest) -> None:
        """RELSMOKE item E (ruling QA-RELEASE-SMOKE-GATE item 6). The builder runs
        the real-app smoke near its end, so a Stable package that needs it runs
        the gate's session and running-app checks before the app build starts,
        after the Linux executor compile, and refuses there instead of after the
        archive and the gates."""
        if request.channel != "stable" or not self.contract.gates.appSmokeRequired:
            return
        # Imported here, since only this route needs the gate, and fixtures that
        # copy release.py for other routes need not carry it.
        from app_smoke_gate import package_preflight
        try:
            package_preflight()
        except EvidenceError as error:
            raise ReleaseError(
                "package stable stopped before the build, since gates.appSmokeRequired "
                "runs the real-app smoke and its check refused. "
                + str(error).rstrip(".") + ". Fix that, then run package stable again."
            ) from error

    def _managed_gate_python(self, request: ReleaseRequest) -> Path:
        candidate = request.dependency_receipt.parent / "parity-python" / "bin" / "python3"
        probe = "import numpy, Bio, scipy, pandas"
        if candidate.is_file() and os.access(candidate, os.X_OK):
            result = self.runner.run(
                [str(candidate), "-c", probe], capture=True, check=False
            )
            if result.returncode == 0:
                return candidate
        raise ReleaseError(
            "isolated release-test Python is unavailable; run the pinned "
            "dependency verification before packaging"
        )

    # The detection of gate runs already going lives in gate_evidence.py, which
    # the pre-push hook's `unit-evidence --wait` shares. These pass this run's
    # budget and its ps listing, which tests replace.
    def _live_unit_gates(self) -> list[tuple[Path, str]]:
        return live_gate_runs(self.root, UNIT_GATE_WAIT_SECONDS, self._process_command_lines)

    def _related_live_gates(self, commit: str) -> list[tuple[Path, str]]:
        return related_live_gates(self.root, commit, self.contract.gates.releaseNeutralPaths,
                                  UNIT_GATE_WAIT_SECONDS, self._process_command_lines)

    def _deciding_unit_gate(self, commit: str) -> str | None:
        return deciding_unit_gate(self.root, commit, self.contract.gates.releaseNeutralPaths,
                                  UNIT_GATE_WAIT_SECONDS, self._process_command_lines)

    def _running_local_unit_gate(self) -> str | None:
        return local_gate_run(self.root, UNIT_GATE_WAIT_SECONDS, self._process_command_lines)

    def _wait_for_unit_gate(self, running, describe: str, deadline: float) -> None:
        while running() is not None:
            if time.monotonic() > deadline:
                raise ReleaseError(
                    f"{describe} has not finished after "
                    f"{UNIT_GATE_WAIT_SECONDS // 60} minutes; check its gate-logs folder"
                )
            if self._active_build is not None and self._active_build.process.poll() is not None:
                raise ReleaseError(
                    f"the candidate build stopped early (exit {self._active_build.process.returncode})"
                )
            time.sleep(30)

    @staticmethod
    def _process_command_lines() -> str:
        return process_command_lines()

    def _pinned_source(self) -> dict[str, Any]:
        """The clean commit this package run started compiling, or the
        checkout's current identity when no build is running."""
        return self._package_source or source_identity(self.root)

    def _require_pinned_source(self, pinned: dict[str, Any]) -> None:
        if source_identity(self.root) != pinned:
            raise ReleaseError(
                "the checkout changed while packaging; package compiled and gated "
                f"{str(pinned.get('commit', ''))[:12]}, so start again on the new commit"
            )

    def _run_gate(self, command: list[str], environment: dict[str, str]) -> int:
        """Run one gate command. While a candidate build runs, poll it and
        stop the gate as soon as the build stops, so a compile failure
        surfaces in seconds rather than after the whole unit tier."""
        build = self._active_build
        if build is None:
            return self.runner.run(command, env=environment, check=False).returncode
        started = time.monotonic()
        process = subprocess.Popen(
            command, cwd=self.root, env={**self.runner.environment, **environment},
            stdin=subprocess.DEVNULL, start_new_session=True,
        )
        try:
            while True:
                try:
                    status = process.wait(timeout=5)
                    break
                except subprocess.TimeoutExpired:
                    pass
                if build.process.poll() is not None:
                    raise ReleaseError(
                        f"the candidate build stopped early (exit {build.process.returncode}); "
                        "its gates were stopped"
                    )
        except BaseException:
            _stop_process_group(process)
            raise
        phase = Path(command[0]).name
        for argument in command[1:3]:
            if Path(argument).suffix in {".py", ".sh"}:
                phase = Path(argument).name
                break
        _record_timing(phase, time.monotonic() - started, status)
        return status

    def _ensure_unit_evidence(self, gate_environment: dict[str, str]) -> dict[str, Any]:
        """Reuse unit-tier evidence that covers the pinned commit, wait for a
        unit-tier run already going whose result decides it, or run the unit
        tier now while the candidate compiles, after any other gate run using
        this checkout's build folder ends. Never two unit-tier runs on one
        tree, and never a second run on code whose newest run failed."""
        source = self._pinned_source()
        neutral = self.contract.gates.releaseNeutralPaths

        def covering() -> dict[str, Any] | None:
            try:
                return verify_unit_gate_precondition(self.root, source, neutral)
            except UnitTierRed:
                raise
            except ReleaseError:
                return None

        record = covering()
        if record is not None:
            return record
        # One budget covers both waits, so package never waits longer than
        # a whole unit tier for other runs.
        deadline = None
        deciding = self._deciding_unit_gate(source["commit"])
        if deciding is not None:
            print(f"A unit-tier run on {deciding} decides this commit and is in progress; "
                  "waiting for its evidence.")
            deadline = time.monotonic() + UNIT_GATE_WAIT_SECONDS
            self._wait_for_unit_gate(lambda: self._deciding_unit_gate(source["commit"]),
                                     f"the unit-tier run on {deciding}", deadline)
            record = covering()
            if record is not None:
                return record
        holding = self._running_local_unit_gate()
        if holding is not None:
            print(f"A gate run on {holding} is using this checkout's build folder; "
                  "waiting for it to finish before running the unit tier.")
            if deadline is None:
                deadline = time.monotonic() + UNIT_GATE_WAIT_SECONDS
            self._wait_for_unit_gate(self._running_local_unit_gate,
                                     f"the gate run on {holding} in this checkout", deadline)
        # Asked again last, so a run that finished since the first look is
        # reused rather than repeated.
        record = covering()
        if record is not None:
            return record
        print("No unit-tier evidence covers this commit; running the unit tier now "
              "while the candidate compiles (about 25 minutes).")
        self._run_gate(
            ["/bin/bash", str(self.root / "scripts/full-suite-gate.sh"), "--tier", "unit", "--quiet"],
            gate_environment,
        )
        return verify_unit_gate_precondition(self.root, source, neutral)

    def _ensure_full_evidence(self) -> dict[str, Any]:
        """A Stable package needs a green full-tier record that covers the pinned commit, exactly, through
        release-neutral paths, or through green reruns of the bundles whose test folders changed or ran red
        (docs/contracts/VERIFICATION-ORDER.md, row "Stable keeps the full tier"). Package never runs the full
        tier itself, since it runs after each Preview, off the release path."""
        source = self._pinned_source()
        ask = "python3 scripts/release/gate_evidence.py full-evidence --root . --commit HEAD"
        if source.get("clean") is not True or not source.get("commit"):
            raise ReleaseError("full-tier evidence requires a clean candidate tree")
        try:
            record = find_full_evidence(self.root, source["commit"], self.contract.gates.releaseNeutralPaths,
                                        package_test_folders(self.root))
        except (EvidenceError, OSError, ValueError) as error:
            raise ReleaseError(f"full-tier evidence could not be read ({error}); ask `{ask}`") from error
        if record is None:
            raise ReleaseError(
                f"no green full-tier record covers {source['commit'][:12]}, so package stable refuses it. Run "
                "`bash scripts/full-suite-gate.sh --tier full` on the published Preview's commit, or rerun the "
                "bundles a test fix touched with --bundles and --rerun-of, then ask "
                f"`{ask}` before packaging again")
        if record["kind"] == "red":
            raise ReleaseError(
                f"the full tier failed on {record['gatedCommit'][:12]} ({record['resultPath']}), so package "
                f"stable refuses this commit. Diagnose the failure, fix it in a new commit, and ask `{ask}`")
        return record

    @staticmethod
    def _retain_full_evidence(directory: Path, record: dict[str, Any]) -> None:
        """Keep the full-tier record and a copy of every result it cites in the gate folder, bound into the
        manifest and so the receipt, as the unit-tier evidence is."""
        (directory / "full-precondition.json").write_text(
            json.dumps(record, sort_keys=True, indent=2) + "\n", encoding="utf-8")
        for index, (path, digest) in enumerate(full_evidence_results(record)):
            try:
                cited = Path(path).read_bytes()
            except OSError as error:
                raise ReleaseError(f"full-tier evidence could not be retained ({error})") from error
            if hashlib.sha256(cited).hexdigest() != digest:
                raise ReleaseError("full-tier evidence changed after it was checked")
            (directory / f"full-precondition-{index}.result.json").write_bytes(cited)

    def _reviewed_repair(self, channel: str, source: dict) -> dict | None:
        """A reviewed test-only repair applies to Preview alone. Preserve the normal gate on all other paths."""
        if channel != "preview" or source.get("clean") is not True:
            return None
        review = self.root / ".build/gate-logs/preview-reviews" / (source["commit"] + ".md")
        if not review.is_file():
            return None
        record = preview_unit_evidence(self.root, source["commit"], self.contract.gates.releaseNeutralPaths)
        if record and record["kind"] == "red":
            raise UnitTierRed(f"failed unit evidence for {record['gatedCommit']} ({record['resultPath']})")
        return record if record and record["kind"] == "reviewed-repair" else None

    @staticmethod
    def _retain_repair(directory: Path, record: dict) -> None:
        for item in record.get("supplements", []):
            data = Path(item["path"]).read_bytes()
            if hashlib.sha256(data).hexdigest() != item["sha256"]:
                raise ReleaseError("reviewed repair evidence changed after it was checked")
            filename = {"review": "unit-repair-review.md", "target": "unit-target.result.json"}[item["type"]]
            (directory / filename).write_bytes(data)

    def run_local_gates(self, request: ReleaseRequest) -> GateEvidence:
        # A Stable commit no green full tier covers is refused first, before any gate runs.
        full_evidence = self._ensure_full_evidence() if request.channel == "stable" else None
        if full_evidence is not None:
            print(f"Full-tier evidence ({full_evidence['kind']}): {full_evidence_results(full_evidence)[0][0]}")
        if self.contract.gates.dependencyPolicy == "installed":
            verify_dependency_receipt_file(self.root, request.dependency_receipt)
            gate_python = self._managed_gate_python(request)
        else:
            gate_python = Path(sys.executable)
        gate_environment = {
            "PATH": f"{gate_python.parent}:{self.runner.environment.get('PATH', '')}",
            "LUNGFISH_RELEASE_PYTHON": str(gate_python),
        }
        pinned = self._pinned_source()
        unit_evidence = self._reviewed_repair(request.channel, pinned) or self._ensure_unit_evidence(gate_environment)
        print(f"Unit-tier evidence ({unit_evidence['kind']}): {unit_evidence['resultPath']}")
        if unit_evidence.get("candidateCommit") != pinned.get("commit"):
            raise ReleaseError("unit-tier evidence names a different commit than the one packaged")
        # The builder replaces release_dir. Keep immutable staging outside it;
        # receipt creation retains and revalidates the exact bytes below it.
        parent = self.root / ".build/gate-logs"
        parent.mkdir(parents=True, exist_ok=True)
        directory = Path(tempfile.mkdtemp(prefix="release-", dir=parent))
        # Bound into the manifest (and so the receipt) with every other file
        # here, including a copy of the covering result, so the receipt's
        # trail survives the removal of the worktree that ran it.
        (directory / "unit-precondition.json").write_text(
            json.dumps(unit_evidence, sort_keys=True, indent=2) + "\n", encoding="utf-8"
        )
        try:
            covering = Path(unit_evidence["resultPath"]).read_bytes()
            if hashlib.sha256(covering).hexdigest() != unit_evidence["resultSha256"]:
                raise ReleaseError("unit-tier evidence changed after it was checked")
            (directory / "unit-precondition.result.json").write_bytes(covering)
            self._retain_repair(directory, unit_evidence)
        except OSError as error:
            raise ReleaseError(f"unit-tier evidence could not be retained ({error})") from error
        if full_evidence is not None:
            self._retain_full_evidence(directory, full_evidence)
        source = pinned
        dependency_digest = hashlib.sha256(request.dependency_receipt.read_bytes()).hexdigest()
        result_paths = []
        commands = [([
            str(gate_python), "-B", str(self.root / "scripts/release/gate_evidence.py"),
            "python", "--root", str(self.root), "--output", str(directory / "python"),
            *self.contract.gates.focusedReleaseTests,
        ], gate_environment, directory / "python/gate.result.json")]
        gate_script = str(self.root / "scripts/full-suite-gate.sh")
        for index, step in enumerate(self.contract.gates.for_channel(request.channel)):
            output = directory / f"swift-{index}"
            selector = "--profile" if step.tier in {"release", "quick", "headless", "tool-conformance"} else "--tier"
            command = ["/bin/bash", gate_script, selector, step.tier, "--evidence-dir", str(output)]
            if step.requireTools:
                command.append("--require-tools")
            environment = gate_environment.copy()
            if step.requireTools:
                environment["LUNGFISH_STORAGE_ROOT"] = str(request.dependency_receipt.parent)
            commands.append((command, environment, output / "gate.result.json"))
        for command, environment, result_path in commands:
            if self._run_gate(command, environment) != 0:
                raise ReleaseError(f"local release gate failed; retained evidence: {directory}")
            result_paths.append(result_path)
        self._require_pinned_source(pinned)
        try:
            if hashlib.sha256(request.dependency_receipt.read_bytes()).hexdigest() != dependency_digest:
                raise EvidenceError("dependency receipt changed during gates")
            manifest, digest = create_manifest(directory, source, request.channel,
                                               result_paths, request.dependency_receipt, self.contract)
        except (EvidenceError, OSError, ValueError) as error:
            raise ReleaseError(f"local gate evidence is invalid: {error}") from error
        return GateEvidence(manifest=manifest, sha256=digest)

    def _package_command(self, request: ReleaseRequest, gate_arguments: list[str]) -> list[str]:
        archive, derived, release_dir = self._paths(request)
        selected_cache = self._cache_paths(request)
        stage = getattr(self, "_linux_executor_stage", None)
        executor = [] if stage is None else ["--linux-executor-stage", str(stage)]
        return [
            "/bin/bash",
            str(SCRIPT_DIR / "build-notarized-dmg.sh"),
            "--package-only",
            *gate_arguments,
            *executor,
            "--channel",
            request.channel,
            "--release-dir",
            str(release_dir),
            "--archive-path",
            str(archive),
            "--derived-data-path",
            str(derived),
            "--scratch-path",
            str(selected_cache.swiftpm),
            "--sparkle-public-ed-key",
            request.sparkle_public_ed_key,
            "--remote",
            request.remote,
            "--github-repository",
            request.github_repository,
        ]

    def start_package_build(self, request: ReleaseRequest) -> PackageBuild:
        # Pin the clean commit before anything compiles. The gates, the
        # handoff and the builder all check that the checkout still holds it.
        pinned = source_identity(self.root)
        if pinned.get("clean") is not True or not pinned.get("commit"):
            raise ReleaseError("package requires a clean checkout")
        if HEX_COMMIT.fullmatch(request.release_dir.name) and pinned["commit"] != request.release_dir.name:
            raise ReleaseError("HEAD moved after package started; start it again")
        # A patch's build is set here once, and the builder stamps it in the app and so in the receipt.
        patch_build = self._select_patch_build(request) if self._patch is not None else None
        read_end, write_end = os.pipe()
        try:
            command = self._package_command(request, ["--gate-handoff-fd", str(read_end)])
            environment = self.runner.environment.copy()
            if patch_build is not None:
                environment[PATCH_BUILD_ENV] = patch_build
            environment["LUNGFISH_CLI_INFOPLIST_FILE"] = str(
                prepare_identity_plist(self.root, self.contract, request.channel)
            )
            # Own process group: an aborted package stops the compiler too.
            process = subprocess.Popen(
                command, cwd=self.root, env=environment, stdin=subprocess.DEVNULL,
                pass_fds=(read_end,), start_new_session=True,
            )
        except BaseException:
            os.close(write_end)
            raise
        finally:
            os.close(read_end)
        build = PackageBuild(process=process, handoff=write_end, started=time.monotonic(), source=pinned)
        try:
            print(f"Building the candidate while the gates run (builder pid {process.pid}).")
            self._package_source = pinned
            self._active_build = build
        except BaseException:
            self.abort_package_build(build)
            raise
        return build

    def _close_handoff(self, build: PackageBuild) -> None:
        if build.handoff is not None:
            os.close(build.handoff)
            build.handoff = None

    def finish_package_build(self, build: PackageBuild, request: ReleaseRequest) -> Path:
        if request.gate_evidence is None:
            self.abort_package_build(build)
            raise ReleaseError("package requires immutable gate evidence")
        try:
            if build.source is not None:
                self._require_pinned_source(build.source)
            verify_manifest(request.gate_evidence.manifest, request.gate_evidence.sha256,
                            build.source or source_identity(self.root), request.channel, self.contract)
        except (EvidenceError, OSError, ValueError) as error:
            self.abort_package_build(build)
            raise ReleaseError(f"package gate evidence is invalid: {error}") from error
        except BaseException:
            self.abort_package_build(build)
            raise
        handoff = f"PASS\n{request.gate_evidence.sha256}\n{request.gate_evidence.manifest}\n"
        try:
            os.write(build.handoff, handoff.encode("utf-8"))
        except (BrokenPipeError, OSError):
            pass  # The builder already exited; its status below says why.
        finally:
            self._close_handoff(build)
        try:
            status = build.process.wait()
        except BaseException:
            # An interrupt here must not leave the builder holding the
            # compiler-cache lock.
            self.abort_package_build(build)
            raise
        self._active_build = None
        _record_timing("build-notarized-dmg.sh", time.monotonic() - build.started, status)
        if status != 0:
            raise ReleaseError(f"command failed with exit {status}: build-notarized-dmg.sh")
        _, _, release_dir = self._paths(request)
        receipt = release_dir / "unsigned-candidate-receipt.json"
        if not receipt.is_file():
            raise ReleaseError("package phase did not produce a candidate receipt")
        if self._patch_build is not None:
            self._verify_patch_receipt(receipt)
        if getattr(self, "_linux_executor_stage", None) is not None:
            artifacts = _read_bounded_json(receipt, "unsigned candidate receipt").get("artifacts")
            if not isinstance(artifacts, dict) or not isinstance(artifacts.get("linuxExecutor"), dict):
                raise ReleaseError("package candidate holds no Linux executor")
        return receipt

    def abort_package_build(self, build: PackageBuild) -> None:
        self._close_handoff(build)
        _stop_process_group(build.process, grace=60)
        self._active_build = None
        _record_timing("build-notarized-dmg.sh", time.monotonic() - build.started, build.process.returncode)

    def validate_sparkle_build_number(
        self,
        request: ReleaseRequest,
        identity: CandidateIdentity | None = None,
        *,
        recovering: bool | None = None,
        planned: str | None = None,
    ) -> None:
        # A patch package names its build (planned); every other caller reads it as before.
        if planned is not None:
            pass
        elif identity is None:
            planned = self.runner.environment.get("LUNGFISH_BUILD_NUMBER", "")
            if not planned:
                planned = self.runner.text(
                    ["git", "rev-list", "--count", "HEAD"]
                ).strip()
        else:
            receipt = _read_bounded_json(identity.receipt, "unsigned candidate receipt")
            planned = str(receipt.get("release", {}).get("build", ""))
        if not planned.isdigit() or int(planned) < 1:
            raise ReleaseError("planned Sparkle build number is invalid")
        repository = request.github_repository.removeprefix("github.com/")
        if not repository:
            raise ReleaseError("GitHub repository is required for Sparkle validation")
        preview = self.contract.channel("preview")
        selected = self.contract.channel(request.channel)
        is_fork = self.contract.identity.runtimeNamespace is not None
        floors = []
        if not is_fork:
            if not preview.legacyBridgeRelease or not preview.legacyBridgeAppcastFilename:
                raise ReleaseError("release contract omitted the legacy alpha Sparkle floor")
            floors.append((preview.legacyBridgeRelease, preview.legacyBridgeAppcastFilename, False))
        # A fork can publish its first feed without inheriting upstream build history.
        # Existing feeds still enforce their floor; only HTTP 404 is optional.
        if request.channel == "stable":
            floors.extend([
                (preview.sparkleRelease, preview.appcastFilename, is_fork),
                (selected.sparkleRelease, selected.appcastFilename, True),
            ])
        else:
            floors.append((selected.sparkleRelease, selected.appcastFilename, is_fork))
        # Q2. A rerun after the beta feed took this candidate's build finds the
        # versioned release and the feed item already there, and only then do the
        # floors accept an equal build, when that item is the candidate's own.
        if recovering is None:
            recovering = identity is not None and self._recovering(identity.tag)
        floor_environment = (
            _recovery_floor_environment(request, identity)
            if recovering and identity is not None
            else None
        )
        for release, filename, allow_missing in floors:
            command = [
                sys.executable,
                str(SCRIPT_DIR / "check-sparkle-build-number.py"),
                "--planned",
                planned,
                "--appcast-url",
                f"https://github.com/{repository}/releases/download/{release}/{filename}",
            ]
            if allow_missing:
                command.append("--allow-http-not-found")
            if floor_environment:
                self.runner.run(command, env=floor_environment)
            else:
                self.runner.run(command)

    def verify_candidate_receipt(self, request: ReleaseRequest) -> CandidateIdentity:
        return verify_candidate_receipt_exact(
            self.root,
            request.receipt,
            request.channel,
            self.runner,
            remote=request.remote,
            github_repository=request.github_repository,
        )

    def _remote_tag(
        self, request: ReleaseRequest, identity: CandidateIdentity
    ) -> tuple[str, str]:
        raw = self.runner.text(
            [
                "git",
                "ls-remote",
                "--tags",
                request.remote,
                f"refs/tags/{identity.tag}",
                f"refs/tags/{identity.tag}^{{}}",
            ]
        )
        return _remote_tag_commit(raw, identity.tag)

    def ensure_annotated_tag(
        self, request: ReleaseRequest, identity: CandidateIdentity
    ) -> None:
        self._validate_release_notes(request, identity)
        branch = self.runner.text(["git", "branch", "--show-current"]).strip()
        pushed = request.main_branch
        if branch != request.main_branch:
            patch = self._patch_source(request, branch)
            if patch is None:
                raise ReleaseError(
                    f"release source must be on {request.main_branch}, not {branch or 'detached HEAD'}"
                )
            # A patch pushes its own branch with its tag, and main stays where it is.
            self._require_patch(patch)
            pushed = branch
        direct, peeled = self._remote_tag(request, identity)
        if direct or peeled:
            if not direct or peeled != identity.commit:
                raise ReleaseError(
                    "remote release tag does not peel to the candidate commit"
                )
            return

        release_view = self.runner.run(
            ["gh", "release", "view", identity.tag], capture=True, check=False
        )
        if release_view.returncode == 0:
            raise ReleaseError("GitHub release exists before its version tag")
        local_type = self.runner.run(
            ["git", "cat-file", "-t", identity.tag], capture=True, check=False
        )
        if local_type.returncode == 0:
            if (local_type.stdout or "").strip() != "tag":
                raise ReleaseError("local release tag is not annotated")
            local_commit = self.runner.text(
                ["git", "rev-parse", f"{identity.tag}^{{commit}}"]
            ).strip()
            if local_commit != identity.commit:
                raise ReleaseError("local release tag points to another commit")
        else:
            self.runner.run(
                [
                    "git",
                    "tag",
                    "-a",
                    identity.tag,
                    identity.commit,
                    "-m",
                    f"Lungfish {identity.tag}",
                ]
            )
        self.runner.run(
            [
                "git",
                "push",
                "--atomic",
                request.remote,
                pushed,
                identity.tag,
            ]
        )
        direct, peeled = self._remote_tag(request, identity)
        if not direct or peeled != identity.commit:
            raise ReleaseError("pushed annotated tag failed exact commit verification")

    def _versioned_release_state(self, tag: str) -> str:
        """absent, draft or published, from one ``gh release view``."""
        result = self.runner.run(
            ["gh", "release", "view", tag, "--json", "isDraft"],
            capture=True,
            check=False,
        )
        if result.returncode != 0:
            return "absent"
        try:
            draft = json.loads(result.stdout or "").get("isDraft")
        except (ValueError, AttributeError):
            draft = None
        if not isinstance(draft, bool):
            raise ReleaseError(f"GitHub release state is unreadable: {tag}")
        return "draft" if draft else "published"

    def _recovering(self, tag: str) -> bool:
        """True when the public versioned release exists, so a rerun is a recovery.

        A draft stops the publish here, before the builder (Q3). The builder only
        resumes a public release and refuses a draft, and its own draft branch is
        not reachable from release.py, so the operator takes the manual step first.
        """
        state = self._versioned_release_state(tag)
        if state == "draft":
            raise ReleaseError(_draft_release_refusal(tag))
        return state == "published"

    def resume_publish(
        self, request: ReleaseRequest, identity: CandidateIdentity
    ) -> None:
        if not all((request.signing_identity, request.team_id, request.notary_profile)):
            raise ReleaseError(
                "credentialed release requires identity, team, and notary profile"
            )
        if not request.sparkle_generate_appcast.is_file():
            raise ReleaseError("Sparkle generate_appcast is unavailable")
        command = [
            "/bin/bash",
            str(SCRIPT_DIR / "build-notarized-dmg.sh"),
            "--resume-candidate",
            str(identity.receipt),
            "--channel",
            request.channel,
            "--signing-identity",
            request.signing_identity,
            "--team-id",
            request.team_id,
            "--notary-profile",
            request.notary_profile,
            "--github-release-tag",
            identity.tag,
            "--sparkle-public-ed-key",
            request.sparkle_public_ed_key,
            "--sparkle-generate-appcast",
            str(request.sparkle_generate_appcast),
            "--remote",
            request.remote,
            "--github-repository",
            request.github_repository,
        ]
        if request.sparkle_ed_key_file is not None:
            command.extend(["--sparkle-ed-key-file", str(request.sparkle_ed_key_file)])
        # Public key is already in the builder command; remaining values are nonsecret selectors.
        extras = _credential_arguments(request)
        key_index = extras.index("--sparkle-public-ed-key")
        del extras[key_index:key_index + 2]
        command.extend(extras)
        recovering = self._recovering(identity.tag)
        environment = {COORDINATOR_CAPABILITY_ENV: secrets.token_hex(32)}
        if recovering:
            command.append("--recover-existing-release")
            # The builder checks the floor again after its recovery step, and it
            # reads the same candidate context as the floors above (Q2).
            environment.update(_recovery_floor_environment(request, identity))
        self.validate_sparkle_build_number(request, identity, recovering=recovering)
        self.runner.run(command, env=environment)

    def independent_verify(
        self, request: ReleaseRequest, identity: CandidateIdentity
    ) -> None:
        metadata = _metadata(identity.receipt.parent / "release-metadata.txt")
        if metadata.get("version") != identity.version:
            raise ReleaseError("release metadata version does not match the candidate")
        if metadata.get("channel") != request.channel:
            raise ReleaseError("release metadata channel does not match the candidate")
        if metadata.get("git_commit") != identity.commit:
            raise ReleaseError("release metadata commit does not match the candidate")
        # PV6. A candidate published from its receipt used to leave this key empty.
        receipt_build = _receipt_build(identity.receipt)
        if not receipt_build or metadata.get("build_number") != receipt_build:
            raise ReleaseError(
                "release metadata build number does not match the candidate receipt"
            )
        release_dir = identity.receipt.parent
        dmg = _contained_artifact(
            self.root, release_dir, metadata.get("DMG_PATH", ""), "DMG_PATH"
        )
        signed_app = _contained_artifact(
            self.root,
            release_dir,
            metadata.get("app_path", ""),
            "app_path",
        )
        digest = _sha256_file(dmg)
        if HEX_SHA256.fullmatch(digest) is None or metadata.get("dmg_sha256") != digest:
            raise ReleaseError("independent DMG checksum verification failed")
        self.runner.run(
            ["/usr/bin/codesign", "--verify", "--deep", "--strict", str(signed_app)],
            timeout=VERIFY_TOOL_TIMEOUT_SECONDS,
        )
        self.runner.run(
            ["/usr/bin/xcrun", "stapler", "validate", str(signed_app)],
            timeout=VERIFY_TOOL_TIMEOUT_SECONDS,
        )
        self.runner.run(
            ["/usr/bin/xcrun", "stapler", "validate", str(dmg)],
            timeout=VERIFY_TOOL_TIMEOUT_SECONDS,
        )
        self.runner.run(
            [
                "/usr/sbin/spctl",
                "-a",
                "-vv",
                "-t",
                "open",
                "--context",
                "context:primary-signature",
                str(dmg),
            ],
            timeout=VERIFY_TOOL_TIMEOUT_SECONDS,
        )
        self.runner.run(
            [str(self.root / "scripts/smoke-test-release-tools.sh"), str(signed_app)],
            timeout=VERIFY_SMOKE_TIMEOUT_SECONDS,
        )

        release = self.runner.json(
            [
                "gh",
                "release",
                "view",
                identity.tag,
                "--json",
                "targetCommitish,isPrerelease,isDraft,assets,url",
            ]
        )
        channel = self.contract.channel(request.channel)
        if not isinstance(release, dict):
            raise ReleaseError("published GitHub release response is malformed")
        if release.get("targetCommitish") != identity.commit:
            raise ReleaseError(
                "published GitHub release target is not the candidate commit"
            )
        if release.get("isDraft") is not False:
            raise ReleaseError("published GitHub release is a draft")
        if release.get("isPrerelease") is not channel.githubPrerelease:
            raise ReleaseError("published GitHub release channel state is wrong")
        _verify_exact_remote_asset(
            release, dmg, dmg.name, "published GitHub release DMG"
        )

        appcast = _contained_artifact(
            self.root,
            release_dir,
            metadata.get("sparkle_appcast_path", ""),
            "sparkle_appcast_path",
        )

        feed = self.runner.json(
            [
                "gh",
                "release",
                "view",
                channel.sparkleRelease,
                "--json",
                "targetCommitish,isPrerelease,isDraft,assets,url",
            ]
        )
        feed = _verify_mutable_release_identity(feed, identity, "mutable Sparkle feed")
        _verify_exact_remote_asset(
            feed, appcast, channel.appcastFilename, "mutable Sparkle feed appcast"
        )
        if channel.legacyBridgeRelease:
            if not channel.legacyBridgeAppcastFilename:
                raise ReleaseError("legacy Sparkle bridge filename is unavailable")
            bridge_appcast = _contained_artifact(
                self.root,
                release_dir,
                str(appcast.parent / channel.legacyBridgeAppcastFilename),
                "legacy Sparkle bridge appcast",
            )
            bridge = self.runner.json(
                [
                    "gh",
                    "release",
                    "view",
                    channel.legacyBridgeRelease,
                    "--json",
                    "targetCommitish,isPrerelease,isDraft,assets,url",
                ]
            )
            bridge = _verify_mutable_release_identity(
                bridge, identity, "legacy Sparkle bridge"
            )
            _verify_exact_remote_asset(
                bridge,
                bridge_appcast,
                channel.legacyBridgeAppcastFilename,
                "legacy Sparkle bridge appcast",
            )


class _ReleaseArgumentParser(argparse.ArgumentParser):
    """argparse alone names a missing --evidence-read and nothing more, so its usage error
    gains the words that say what the file is and where the contract says how to get one."""

    def error(self, message: str):
        if "--evidence-read" in message:
            message = f"{message}\n{EVIDENCE_READ_ARGUMENT_WORDS}"
        super().error(message)


def _parser() -> argparse.ArgumentParser:
    parser = _ReleaseArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)

    debug = commands.add_parser("debug", help="build a Debug app with cheap headless artifact checks")
    debug.add_argument("--repo", type=Path, default=PROJECT_ROOT)
    debug.add_argument("--portable", action="store_true", help="also run full relocation checks")
    debug.add_argument("--jobs", type=int, help="positive compiler job budget; defaults to available CPUs")
    debug.add_argument(
        "--without-linux-executor", action="store_true",
        help="build on a Mac without the pinned Linux toolchain and SDK; the app holds no Linux executor and writes no plan",
    )

    package = commands.add_parser(
        "package",
        help="run local release gates and create a verified unsigned candidate",
    )
    package.add_argument("channel", choices=("preview", "stable"))
    package.add_argument("--repo", type=Path, default=PROJECT_ROOT)

    publish = commands.add_parser(
        "publish", help="sign, notarize, and publish the verified candidate"
    )
    publish.add_argument("channel", choices=("preview", "stable"))
    publish.add_argument("--profile", type=Path)
    publish.add_argument("--repo", type=Path, default=PROJECT_ROOT)
    publish.add_argument(
        "--evidence-read", type=Path, required=True, metavar="PATH",
        help="the QA expert's PASS file for this exact candidate, SCR/reviews/CANDIDATE-<commit>-QA.md, "
             "whose first 20 lines hold EVIDENCE-READ: PASS <channel> <full commit> "
             "(docs/contracts/VERIFICATION-ORDER.md, row Evidence read)",
    )

    void = commands.add_parser(
        "void",
        help="remove the main hold of a packaged candidate that will not be published, so pushes to main pass",
    )
    void.add_argument("commit", help="the full commit the hold names (the pre-push hook's refusal prints it)")
    void.add_argument("--repo", type=Path, default=PROJECT_ROOT)

    doctor = commands.add_parser(
        "doctor", help="report package and optional publish readiness"
    )
    doctor.add_argument("--profile", type=Path)
    doctor.add_argument("--repo", type=Path, default=PROJECT_ROOT)
    yank = commands.add_parser(
        "yank",
        help="withdraw a release from its Sparkle feed (plan only unless --execute)",
    )
    yank.add_argument("channel", choices=("preview", "stable"))
    yank.add_argument("version", help="version to withdraw, e.g. 2026.9.38")
    yank.add_argument(
        "--restore-appcast",
        type=Path,
        help="retained single-item appcast of the last good release to offer instead (build/Release/<channel>/<commit>/sparkle-appcast/)",
    )
    yank.add_argument("--reason", default="withdrawn by the release owner",
                      help="one sentence recorded in the GitHub release note")
    yank.add_argument("--execute", action="store_true",
                      help="apply the plan after typing the exact version to confirm")
    yank.add_argument("--force", action="store_true",
                      help="allow an empty feed or yanking the current Stable baseline")
    yank.add_argument("--repo", type=Path, default=PROJECT_ROOT)
    setup = commands.add_parser("setup", help="explicit one-time credential probes; macOS may request authorization")
    setup.add_argument("--profile", type=Path)
    setup.add_argument("--repo", type=Path, default=PROJECT_ROOT)
    fork = commands.add_parser("configure-fork", help="write public fork identity without accessing credentials")
    for flag in ("repository", "product-name", "namespace", "sparkle-public-key", "website", "documentation"):
        fork.add_argument("--" + flag, required=True)
    fork.add_argument("--repo", type=Path, default=PROJECT_ROOT)
    machine = commands.add_parser("configure-machine", help="create private credential selectors without importing secrets")
    for flag in ("signing-identity", "team-id", "notary-profile"):
        machine.add_argument("--" + flag, required=True)
    machine.add_argument("--profile", type=Path)
    machine.add_argument("--signing-keychain", type=Path)
    machine.add_argument("--notary-keychain", type=Path)
    certificate = machine.add_mutually_exclusive_group()
    certificate.add_argument("--certificate-sha1", help="sign with this Developer ID certificate")
    certificate.add_argument("--certificate-policy", choices=CERTIFICATE_POLICIES,
                             help="sign with the newest valid G2 identity of the signing identity's name")
    machine.add_argument("--replace", action="store_true",
                         help="replace an existing private profile instead of refusing")
    machine.add_argument("--sparkle-account", default="ed25519")
    machine.add_argument("--repo", type=Path, default=PROJECT_ROOT)
    return parser


def main(argv: list[str] | None = None) -> int:
    global _METRICS_PATH, _MAIN_HOLD
    args = _parser().parse_args(argv)
    started = time.monotonic()
    result_status = None
    try:
        if args.command in ("package", "publish", "void"):
            _MAIN_HOLD = main_hold_path()
        root = args.repo.expanduser().resolve(strict=True)
        metrics_dir = root / ".build/release-metrics"
        metrics_dir.mkdir(parents=True, exist_ok=True)
        descriptor, filename = tempfile.mkstemp(prefix=args.command + "-", suffix=".jsonl", dir=metrics_dir)
        os.close(descriptor)
        _METRICS_PATH = Path(filename)
        if args.command == "debug":
            result_status = run_debug(root, portable=args.portable, jobs=args.jobs,
                                      linux_executor=not args.without_linux_executor)
            return result_status
        if args.command == "configure-fork":
            result_status = run_configure_fork(root, args)
            return result_status
        if args.command == "configure-machine":
            result_status = run_configure_machine(root, args)
            return result_status
        if args.command == "setup":
            result_status = run_setup(root, args.profile)
            return result_status
        if args.command == "package":
            result_status = run_package(root, args.channel)
            return result_status
        if args.command == "publish":
            result_status = run_publish(root, args.channel, args.profile, args.evidence_read)
            return result_status
        if args.command == "void":
            result_status = run_void(args.commit)
            return result_status
        if args.command == "doctor":
            result_status = run_doctor(root, args.profile)
            return result_status
        if args.command == "yank":
            result_status = run_yank(
                root,
                args.channel,
                args.version,
                restore_appcast_path=args.restore_appcast,
                execute=args.execute,
                force=args.force,
                reason=args.reason,
            )
            return result_status
        raise ReleaseError(f"unknown command: {args.command}")
    except (OSError, ReleaseError, ValueError) as error:
        print(f"release failed: {error}", file=sys.stderr)
        result_status = 1
        return 1
    finally:
        _MAIN_HOLD = None
        _record_timing("total:" + args.command, time.monotonic() - started, result_status)
        if _METRICS_PATH:
            print(f"Phase timings: {_METRICS_PATH}")
        _METRICS_PATH = None


if __name__ == "__main__":
    raise SystemExit(main())
