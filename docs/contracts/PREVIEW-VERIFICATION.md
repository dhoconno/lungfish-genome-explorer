# Faster Preview verification

## Work during Preview and Stable releases

Keep both teams working throughout preparation, packaging and verification. Assign independent fixes, test writing, review or documentation in separate worktrees with exclusive files. Put release blockers first.

Protect the candidate, its checkout, test account, settings, golden data and console. Defer competing steps on this Mac, recording the owner, base, command and prerequisite. Run isolated lightweight checks. Route candidate defects to the release lead. Once the hold clears, check the current base and complete deferred checks and reviews before landing. All gates still apply (E-RUN-70).

## Before spending a unit run

Check the candidate notes with the packager's validator as soon as they exist. Use the previous tag or integration base for `--base`. Name every affected replay class whose source did not change with a repeated `--replay`. The preflight also finds replay declarations and extensions in edited Swift files. Check the printed selection against the change. A renamed, deleted or unusually named suite needs explicit review. A pass here is early feedback only. The release replay, golden and executor requirements still apply.

```sh
python3 scripts/release/preview_checks.py preflight --base v2026.11.28 \
  --replay DatabaseBrowserSRARowParityReplayTests --replay DatabaseBrowserSRARowSigningReplayTests
```

Reserve one console account for the release. Run jobs that share defaults, input events or the golden cache through the same account queue. Other lanes should use a separate host or defer competing local work. The wrapper reports the current holder and seconds spent waiting. It coordinates foreground commands that opt in and does not stop other processes. Keep the existing checks for Finder, an unlocked session, other builds and active jobs. Use one wrapper per step, without nesting or background flags. For example, run the following when the unit tier is due.

```sh
python3 scripts/release/preview_checks.py exclusive -- bash scripts/full-suite-gate.sh --tier unit --quiet
```

## Reviewed test repairs

A Preview may reuse a clean green unit result for the unaffected code in a **single** repair commit. Its sole parent must have exact or release-neutral green unit evidence. No chaining, no merge commits and no repairing over a red parent with this shortcut. A verdict on the current commit takes priority. Stable still requires the normal unit and full evidence.

1. Change only existing regular Swift test files in one test target, plus optional release-neutral documentation. No source, build, packaging, tool, fixture, shared support, replay, gate or selection changes. No added, deleted or moved tests. Preserve assertions, selected cases and time limits. A code or harness change outside these bounds needs the whole unit tier.
2. For a SwiftPM unit test repair run the entire affected target's unit selection on that clean commit. For example, use `bash scripts/full-suite-gate.sh --tier unit --unit-target LungfishAppTests --quiet` through the account queue. The target run alone never authorizes release. It must preserve the exact set of selected tests, execute each affected suite and introduce no skips. Mixed replay files require the broad run. A failed target blocks the reviewed route. For a change solely to the LungfishXCUITests driver, rebuild the runner, then run all packaged smoke cases on the new package before publishing. No skipped UI case can count.
3. An independent QA reviewer checks the changed files, confirms the original assertions and coverage, verifies each edited unit case actually ran (including previously skipped cases), reads the target result or UI runner build and records the reason and evidence. On approval write `.build/gate-logs/preview-reviews/<commit>.md` in the releasing checkout. Its first line must be `PREVIEW-REPAIR: PASS <parent> <commit> <target>` with both full Git hashes. On the second line write `Evidence <unit-sha256> <target-sha256>` using the reviewed gate.result.json files in that order. Omit the second hash for the UI driver. Calculate hashes with `shasum -a 256`. Follow with the review. An absent, invalid or stale review grants nothing.
4. Check `unit-evidence` before pushing. Only `reviewed-repair` confirms this shortcut. The hook and Preview package use the same decision. The receipt retains the broad result, review and any target result. A new commit needs its own decision. Keep candidate-bound packaging, real-app smoke, QA evidence read, signing, notarization and public feed checks. Record wait time, repeated runs, and product, fixture and infrastructure findings in the next three Preview reports before widening eligibility.
