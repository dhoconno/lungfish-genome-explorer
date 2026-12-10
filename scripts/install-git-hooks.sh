#!/bin/bash
# install-git-hooks.sh - Install opt-in local git hooks for the developer iteration loop.
#
# Installs:
#   - a pre-push hook that first refuses a push that moves main while a
#     packaged candidate holds it (the file /Users/Shared/lungfish-release/MAIN-HOLD,
#     or LUNGFISH_MAIN_HOLD, which release.py package writes and publish or
#     void removes), then runs the unchecked-operation-start ratchet
#     (scripts/ratchets/unchecked-operation-start.sh), which fails the push if
#     a new caller passes a bundle target to the deprecated
#     OperationCenter.start(...) instead of begin(...), then checks that every
#     File/Tools/... menu entry point named in docs/user-manual/features.yaml
#     still resolves to a real MainMenu.swift title
#     (scripts/checks/features-yaml-entry-points.py), then py_compiles
#     every bundled Python resource script under Sources/*/Resources
#     (scripts/checks/compile-embedded-python.py), then
#     runs the architecture-program ratchets and checks (file-size,
#     concurrency-hatches, durable-writes, volume-portability, source-text-assertions, cli-parity-gaps, process-spawn, portable-imports,
#     provenance-writers, path-helpers, tool-identity, native-tool-runner-in-app, doc-path-references,
#     module-map-current, features-yaml-sources, duplicate-public-types; docs/plans/2026-10-02-architecture-program.md), then
#     checks that no plan, spec, issue or verification note under docs/ looks finished or
#     stale (scripts/checks/working-memory-staleness.py, finding R5), then
#     checks that no comment in Sources, Tests, scripts, agents, .github or .codex cites an audit finding tag,
#     which would point at a deleted report (scripts/checks/audit-tags.py, finding R5), then
#     checks that docs/plans/BACKLOG.md and docs/plans/backlog-later.tsv hold their caps and
#     rules (scripts/checks/backlog.py, docs/contracts/SCOPE-AND-DELIVERY.md, One backlog), then
#     checks that no contract, AGENTS.md, module guide or agent type is over its byte cap and larger than
#     its baseline (scripts/checks/contract-size.py, docs/contracts/SCOPE-AND-DELIVERY.md, Contracts), then
#     runs the unit tier of the full-suite gate (scripts/full-suite-gate.sh
#     --tier unit) before pushing, so the regression gate runs locally on
#     this fast Apple-Silicon Mac instead of on slow/usage-limited hosted CI.
#     A push of tags alone, on commits already on the remote's branches,
#     skips all of these checks, since those commits were checked when
#     their branch was pushed (release.py pushes its release tag this way).
#     The unit tier is also skipped when retained evidence under
#     .build/gate-logs covers every pushed commit, exactly or through
#     release-neutral paths (scripts/release/gate_evidence.py unit-evidence,
#     docs/contracts/VERIFICATION-ORDER.md); the other checks still run.
#     Before deciding, it waits for a unit-tier run already going whose
#     result decides a pushed commit, and for any other gate run using this
#     checkout's build folder (unit-evidence --wait).
#     Before the unit tier it also checks that published screencasts agree
#     with the Videos page (screencasts/publish.py --check;
#     docs/contracts/SCREENCASTS.md).
#     The full tier (everything, serial) remains the stable-release gate;
#     run it explicitly with scripts/full-suite-gate.sh --tier full.
#   - a pre-commit hook that rejects new or modified files over 500 KB under
#     docs/ (docs/ is meant to stay small; large binaries belong in the
#     manual-media repo per docs/user-manual/media.lock). Override the limit
#     with LUNGFISH_DOCS_SIZE_LIMIT_KB, or bypass a specific commit with
#     `git commit --no-verify`.
#
# Run once per clone.
#
#   scripts/install-git-hooks.sh            # install
#   scripts/install-git-hooks.sh --uninstall
#
# Both hooks honor `git push --no-verify` / `git commit --no-verify` for the
# occasional intentional bypass.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
HOOK_DIR="$(git -C "$PROJECT_ROOT" rev-parse --git-path hooks)"
PRE_PUSH_HOOK="$HOOK_DIR/pre-push"
PRE_COMMIT_HOOK="$HOOK_DIR/pre-commit"

if [ "${1:-}" = "--uninstall" ]; then
    if [ -f "$PRE_PUSH_HOOK" ] && grep -q "full-suite-gate.sh" "$PRE_PUSH_HOOK" 2>/dev/null; then
        rm -f "$PRE_PUSH_HOOK"
        echo "Removed pre-push hook."
    else
        echo "No Lungfish pre-push hook to remove."
    fi
    if [ -f "$PRE_COMMIT_HOOK" ] && grep -q "LUNGFISH_DOCS_SIZE_LIMIT_KB" "$PRE_COMMIT_HOOK" 2>/dev/null; then
        rm -f "$PRE_COMMIT_HOOK"
        echo "Removed pre-commit hook."
    else
        echo "No Lungfish pre-commit hook to remove."
    fi
    exit 0
fi

mkdir -p "$HOOK_DIR"
cat > "$PRE_PUSH_HOOK" << 'HOOK_EOF'
#!/bin/bash
# Lungfish pre-push hook: run the local ratchets, then the full-suite gate,
# before pushing. Bypass intentionally with: git push --no-verify
REPO_ROOT="$(git rev-parse --show-toplevel)"

# A push of tags alone, each on a commit already on one of this remote's
# branches, adds no code the checks have not seen: that commit went through
# this hook when its branch was pushed. release.py pushes its release tag this
# way, and its time-limited push cannot wait for the unit gate. Tag deletions
# also skip. Any branch in the push, or a tag on an unpushed commit, runs
# everything.
REMOTE="$1"
TAGS_ONLY=1
SAW_REF=0
# Commits this push adds that the checks have not seen; the unit tier is
# skipped only when retained evidence covers every one of them.
PUSHED_COMMITS=()
UNRESOLVED=0
PUSHES_MAIN=0
MAIN_PUSH_SHA=""
while read -r local_ref local_sha remote_ref remote_sha; do
    SAW_REF=1
    if [ "$remote_ref" = "refs/heads/main" ]; then
        PUSHES_MAIN=1
        MAIN_PUSH_SHA="$local_sha"
    fi
    case "$remote_ref" in
        refs/tags/*) ;;
        *)
            TAGS_ONLY=0
            case "$local_sha" in
                *[!0]*) PUSHED_COMMITS+=("$local_sha") ;;
            esac
            continue
            ;;
    esac
    case "$local_sha" in
        *[!0]*) ;;
        *) continue ;;
    esac
    if ! commit="$(git rev-parse --verify --quiet "$local_sha^{commit}")"; then
        TAGS_ONLY=0
        UNRESOLVED=1
        continue
    fi
    if [ -z "$(git for-each-ref --contains "$commit" --format='x' "refs/remotes/$REMOTE/")" ]; then
        TAGS_ONLY=0
        PUSHED_COMMITS+=("$commit")
    fi
done
if [ "$SAW_REF" -eq 1 ] && [ "$TAGS_ONLY" -eq 1 ]; then
    echo "pre-push: only tags on commits already on $REMOTE; skipping checks (they ran when those commits were pushed)."
    exit 0
fi

# A packaged candidate holds main from its package to its publish or void:
# publish needs origin main to be an ancestor of the candidate, so a push
# that moves main voids it. release.py package writes the hold file and
# publish or void removes it. The tag push of publish passed above, and so
# does a push that leaves main at the held candidate, which voids nothing:
# release.py publish makes it as `git push --atomic origin main <tag>` when
# the candidate was packaged ahead of origin main. A delete of main has an
# all-zero local sha, so it is refused.
MAIN_HOLD="${LUNGFISH_MAIN_HOLD:-/Users/Shared/lungfish-release/MAIN-HOLD}"
if [ "$PUSHES_MAIN" -eq 1 ] && [ -e "$MAIN_HOLD" ]; then
    HELD_COMMIT="$(sed -n 's/^commit=//p' "$MAIN_HOLD" | head -n 1)"
    if [ -z "$HELD_COMMIT" ] || [ "$MAIN_PUSH_SHA" != "$HELD_COMMIT" ]; then
        HELD_SINCE="$(sed -n 's/^since=//p' "$MAIN_HOLD" | head -n 1)"
        HELD_BY="$(sed -n 's/^writer=//p' "$MAIN_HOLD" | head -n 1)"
        echo "pre-push: main is held for the packaged candidate ${HELD_COMMIT:-(the file names no commit)}, since ${HELD_SINCE:-an unknown time} by ${HELD_BY:-an unknown writer}, in the file $MAIN_HOLD. A push that moves main now voids that candidate, so this push is refused. release.py publish removes the hold when the candidate is published. To push to main before then, void the candidate with: python3 scripts/release/release.py void ${HELD_COMMIT:-<commit>} (it removes the file), then push and package again from the new head." >&2
        exit 1
    fi
fi

echo "pre-push: checking the unchecked-operation-start ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/unchecked-operation-start.sh"; then
    echo "pre-push: unchecked-operation-start ratchet FAILED — push aborted. Migrate the new caller to OperationCenter.begin(...) or use --no-verify." >&2
    exit 1
fi

echo "pre-push: checking the unrouted-operation-begin ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/unrouted-operation-begin.sh"; then
    echo "pre-push: unrouted-operation-begin ratchet FAILED — push aborted. Pass routeContext: to OperationCenter.begin(...) so the row lists in its own project's Operations panel, or list the file in the script's ALLOWED with a reason, or use --no-verify." >&2
    exit 1
fi

echo "pre-push: checking the shared-slider-control ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/shared-slider-control.sh"; then
    echo "pre-push: shared-slider-control ratchet FAILED — push aborted. Use NumericSliderField (LungfishKit) instead of a raw Slider, or use --no-verify." >&2
    exit 1
fi

echo "pre-push: checking features.yaml menu entry points (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/features-yaml-entry-points.py"; then
    echo "pre-push: features.yaml entry-point check FAILED — push aborted. Fix docs/user-manual/features.yaml or MainMenu.swift, or use --no-verify." >&2
    exit 1
fi

echo "pre-push: compiling bundled Python resource scripts (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/compile-embedded-python.py"; then
    echo "pre-push: a bundled Python resource script FAILED to compile — push aborted. Fix the script or use --no-verify." >&2
    exit 1
fi

echo "pre-push: checking the file-size ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/file-size.sh"; then
    echo "pre-push: file-size ratchet FAILED (a new Swift file over 800 lines, or a baselined file grew; split the file) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the concurrency-hatches ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/concurrency-hatches.sh"; then
    echo "pre-push: concurrency-hatches ratchet FAILED (more assumeIsolated, @unchecked Sendable or nonisolated(unsafe); see docs/contracts/CONCURRENCY-PLAYBOOK.md) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the durable-writes ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/durable-writes.sh"; then
    echo "pre-push: durable-writes ratchet FAILED (a new .atomic file write; write it with DurableReplace or PortableRename, see docs/contracts/EXTERNAL-VOLUMES.md) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the volume-portability ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/volume-portability.sh"; then
    echo "pre-push: volume-portability ratchet FAILED (a new call that fails with ENOTSUP on ExFAT; see docs/contracts/EXTERNAL-VOLUMES.md) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the source-text-assertions ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/source-text-assertions.sh"; then
    echo "pre-push: source-text-assertions ratchet FAILED (test behavior, not source spelling) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the cli-parity-gaps ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/cli-parity-gaps.sh"; then
    echo "pre-push: cli-parity-gaps ratchet FAILED (a new CLI parity gap, an unpinned marker, or a nil command with no marker; see docs/contracts/CLI-EQUIVALENCE.md) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the process-spawn ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/process-spawn.sh"; then
    echo "pre-push: process-spawn ratchet FAILED (a new Process(), .terminate() or posix_spawn outside the shared process primitive; see scripts/ratchets/process-spawn.sh) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the provenance-writers ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/provenance-writers.sh"; then
    echo "pre-push: provenance-writers ratchet FAILED (a new provenance writer, bare run write, embedded legacy run, off-writer envelope encode or provenance file name; see docs/contracts/RECORDING-PROVENANCE.md) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the path-helpers ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/path-helpers.sh"; then
    echo "pre-push: path-helpers ratchet FAILED (a new relative-path helper or directoryChecksum copy; see scripts/ratchets/path-helpers.sh) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the tool-identity ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/tool-identity.sh"; then
    echo "pre-push: tool-identity ratchet FAILED (a new analysis id literal used as a decision, tool(named:) lookup or unknown version fallback; see docs/contracts/ADDING-AN-ANALYSIS-SURFACE.md) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the native-tool-runner-in-app ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/native-tool-runner-in-app.sh"; then
    echo "pre-push: native-tool-runner-in-app ratchet FAILED (a new App file that names NativeToolRunner; see scripts/ratchets/native-tool-runner-in-app.sh) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the portable-imports ratchet (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/ratchets/portable-imports.sh"; then
    echo "pre-push: portable-imports ratchet FAILED (an Apple-only import, a host or scheduler token, or a new user of the Linux executor or its C target; see scripts/ratchets/portable-imports.sh) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking doc path references (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/doc-path-references.py"; then
    echo "pre-push: doc path-reference check FAILED (a doc cites a Swift file that does not exist) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking working-memory docs for finished or stale plans (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/working-memory-staleness.py"; then
    echo "pre-push: working-memory staleness check FAILED (a plan, spec, issue or verification note looks finished or stale; delete it, or list it with a reason in scripts/checks/working-memory-staleness.allowlist) - push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking for audit finding tags in comments (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/audit-tags.py"; then
    echo "pre-push: audit-tags check FAILED (a comment in Sources, Tests, scripts, agents, .github or .codex cites an audit finding tag; rewrite it as a self-contained sentence) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the backlog caps and rules (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/backlog.py"; then
    echo "pre-push: backlog check FAILED (BACKLOG.md over 80 KB or backlog-later.tsv over 450 KB, a row that begins with Done, Fixed, Closed or Landed, a malformed or repeated row, a row in the wrong file, a later row two phases old with keep empty, or a row filed from 2026-11-27 on whose effect lacks Summary:, Fix or leave: and Detail: in that order; see docs/contracts/SCOPE-AND-DELIVERY.md, One backlog) - push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking the byte caps of the contracts and guides (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/contract-size.py"; then
    echo "pre-push: contract-size check FAILED (a contract, AGENTS.md, module guide or agent type is over its byte cap and larger than its line in scripts/checks/contract-size.baseline, has no line there, or has a stale line there. A file over its cap may only shrink, so trim it and run python3 scripts/checks/contract-size.py --update. See docs/contracts/SCOPE-AND-DELIVERY.md, row Contracts) - push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking that MODULES.md is current (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/module-map-current.py"; then
    echo "pre-push: module-map check FAILED (run python3 scripts/index/generate-module-map.py and commit docs/architecture/MODULES.md) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking features.yaml source paths (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/features-yaml-sources.py"; then
    echo "pre-push: features.yaml source check FAILED (a feature cites a missing file or module) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking duplicate public type names (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/duplicate-public-types.py"; then
    echo "pre-push: duplicate-public-types check FAILED (a public type name is declared in two targets) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking Sources for literals the release portability scan forbids (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/scripts/checks/source-portability.py"; then
    echo "pre-push: source-portability check FAILED (a code line in Sources holds a string that scripts/release/scan-release-portability.py forbids in the app, so release.py package would fail 17 minutes in. The label after each path:line is the scanner's label, such as private-tmp. Split or reword the string as lineagePath does) - push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

echo "pre-push: checking that published screencasts agree with the Videos page (use --no-verify to skip)..."
if ! python3 "$REPO_ROOT/screencasts/publish.py" --check; then
    echo "pre-push: screencast publishing check FAILED (see docs/contracts/SCREENCASTS.md, Publishing) — push aborted. Use --no-verify to bypass." >&2
    exit 1
fi

# A passing unit-tier run on a pushed commit, or on an ancestor that differs
# only in release-neutral paths such as release notes, already covers it
# (docs/contracts/VERIFICATION-ORDER.md). Never run the 25-minute tier twice.
# --wait first waits for a unit-tier run already going whose result decides a
# pushed commit, then for any other gate run using this checkout's build
# folder, where a second run would only queue on the SwiftPM lock.
if [ "$UNRESOLVED" -eq 0 ] && [ "${#PUSHED_COMMITS[@]}" -gt 0 ]; then
    EVIDENCE_ARGS=()
    for commit in "${PUSHED_COMMITS[@]}"; do
        EVIDENCE_ARGS+=(--commit "$commit")
    done
    echo "pre-push: looking for retained unit-tier evidence for the pushed commits..."
    python3 "$REPO_ROOT/scripts/release/gate_evidence.py" unit-evidence --root "$REPO_ROOT" --wait "${EVIDENCE_ARGS[@]}"
    EVIDENCE_STATUS=$?
    if [ "$EVIDENCE_STATUS" -eq 0 ]; then
        echo "pre-push: retained unit-tier evidence covers every pushed commit; skipping the unit-tier gate."
        exit 0
    fi
    if [ "$EVIDENCE_STATUS" -eq 3 ]; then
        echo "pre-push: the unit tier already failed on this code — push aborted. Diagnose and fix it in a new commit (docs/contracts/VERIFICATION-ORDER.md), or use --no-verify." >&2
        exit 1
    fi
    if [ "$EVIDENCE_STATUS" -eq 4 ]; then
        echo "pre-push: a gate run it waited for is still running — push aborted. Check its .build/gate-logs folder and push again when it ends." >&2
        exit 1
    fi
fi

# Git runs this hook with GIT_DIR and related variables set. A test that runs
# git in its own temporary repository would inherit them and change this one
# instead: on 2026-10-26 the TaxTriage tests set core.bare and a test user in
# .git/config, which broke every checkout. The gate runs without them.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR \
    GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH

echo "pre-push: running unit-tier gate (use --no-verify to skip)..."
if "$REPO_ROOT/scripts/full-suite-gate.sh" --tier unit; then
    exit 0
else
    echo "pre-push: unit-tier gate FAILED — push aborted. Fix tests or use --no-verify." >&2
    exit 1
fi
HOOK_EOF
chmod +x "$PRE_PUSH_HOOK"
echo "Installed pre-push hook at $PRE_PUSH_HOOK"
echo "It refuses a push to main while a packaged candidate holds it (${LUNGFISH_MAIN_HOLD:-/Users/Shared/lungfish-release/MAIN-HOLD}). It runs the unchecked-operation-start, unrouted-operation-begin, shared-slider-control, file-size, concurrency-hatches, durable-writes, volume-portability, source-text-assertions, cli-parity-gaps, process-spawn, portable-imports, provenance-writers, path-helpers, tool-identity and native-tool-runner-in-app ratchets, the features.yaml entry-point, embedded-Python compile, doc-path-references, working-memory-staleness, audit-tags, module-map-current, features-yaml-sources and duplicate-public-types checks, then scripts/full-suite-gate.sh --tier unit, before each push (bypass with: git push --no-verify)."

cat > "$PRE_COMMIT_HOOK" << 'HOOK_EOF'
#!/bin/bash
# Lungfish pre-commit hook: reject new/modified files over 500 KB under docs/.
# docs/ is meant to stay small (see docs/README.md); large
# binaries belong in the manual-media repo, pinned by docs/user-manual/media.lock.
# Override the limit with LUNGFISH_DOCS_SIZE_LIMIT_KB, or bypass a specific
# commit with: git commit --no-verify
set -eu
REPO_ROOT="$(git rev-parse --show-toplevel)"
LIMIT_KB="${LUNGFISH_DOCS_SIZE_LIMIT_KB:-500}"
LIMIT_BYTES=$((LIMIT_KB * 1024))
FAILED=0

while IFS= read -r -d '' file; do
    case "$file" in
        docs/*) ;;
        *) continue ;;
    esac
    [ -f "$REPO_ROOT/$file" ] || continue
    size=$(wc -c < "$REPO_ROOT/$file" | tr -d ' ')
    if [ "$size" -gt "$LIMIT_BYTES" ]; then
        human=$(( (size + 1023) / 1024 ))
        echo "pre-commit: $file is ${human} KB, over the ${LIMIT_KB} KB docs/ limit." >&2
        FAILED=1
    fi
done < <(git diff --cached --name-only --diff-filter=ACMR -z)

if [ "$FAILED" -ne 0 ]; then
    echo "pre-commit: large file(s) under docs/ blocked. Move media to the manual-media" >&2
    echo "repo (docs/user-manual/media.lock), raise LUNGFISH_DOCS_SIZE_LIMIT_KB for an" >&2
    echo "intentional exception, or bypass with: git commit --no-verify" >&2
    exit 1
fi
exit 0
HOOK_EOF
chmod +x "$PRE_COMMIT_HOOK"
echo "Installed pre-commit hook at $PRE_COMMIT_HOOK"
echo "It rejects new/modified files over ${LUNGFISH_DOCS_SIZE_LIMIT_KB:-500} KB under docs/ (override with LUNGFISH_DOCS_SIZE_LIMIT_KB, bypass with: git commit --no-verify)."
