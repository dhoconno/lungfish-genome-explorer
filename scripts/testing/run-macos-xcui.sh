#!/usr/bin/env bash
# DIAGNOSTIC, not a release gate. It needs an unlocked console session. On a Mac whose
# `automationmodetool` reads "This device DOES NOT REQUIRE user authentication to enable
# Automation Mode" (galah), an unlocked console is enough and nobody has to sit at the
# keyboard. A run that ends in "Timed out while enabling automation mode" is not a run.
#
# If a run hangs or times out while xcodebuild is "enabling automation mode",
# a macOS permission prompt is waiting for you (or a prior grant was dropped
# after a rebuild, since macOS ties the UI-automation (TCC) grant to the specific
# signed XCUITests-Runner binary, so any rebuild can re-prompt). The prompt stays
# the owner's to answer. Bring it to the foreground and approve it, or re-grant manually in
# System Settings > Privacy & Security > Automation (and, if needed,
# Accessibility) for the LungfishXCUITests-Runner / Lungfish app, then re-run
# this script.
#
# LUNGFISH_RELEASE_SMOKE_FIXTURES=<absolute path of a folder that holds analyses/> points the runner at a copy
# of the fixtures outside ~/Documents, whose privacy prompt no unattended run can answer.
# Make the copy with cp -Rc of Tests/Fixtures/analyses and Tests/Fixtures/kraken2-mini into
# <copy>/Tests/Fixtures under /private/var/tmp, and run for owner row 20:
#   caffeinate -d -i env LUNGFISH_RELEASE_SMOKE_FIXTURES=<copy>/Tests/Fixtures LUNGFISH_XCUI_DERIVED_DATA_PATH=/private/var/tmp/lungfish-xcui-dd scripts/testing/run-macos-xcui.sh <test id>
#
# Most of the 34 XCUI robots predate the 2026-07-07 workflow-enablement menu
# redesign (commit 69bf2e72) and needed repair; see build/xcui-triage-report.md
# for the full per-test disposition (repair/delete/defer + rationale).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROJECT_PATH="${LUNGFISH_XCODE_PROJECT:-$ROOT_DIR/Lungfish.xcodeproj}"
SCHEME_NAME="${LUNGFISH_XCODE_SCHEME:-Lungfish}"
DESTINATION="${LUNGFISH_XCUI_DESTINATION:-platform=macOS}"
DERIVED_DATA_PATH="${LUNGFISH_XCUI_DERIVED_DATA_PATH:-$ROOT_DIR/.build/xcode-xcui}"

# xcodebuild resolves the project's packages while it builds and rewrites the tracked Package.resolved files (it drops a
# pin and changes the originHash), which would leave the tree changed after a run. Both files go back as they were when
# the script ends, however it ends, so an edit that was already there stays (XCUI-RESOLVED-REWRITE).
RESOLVED_FILES=("$ROOT_DIR/Package.resolved" "$PROJECT_PATH/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
RESOLVED_KEPT="$(mktemp -d)"
for index in "${!RESOLVED_FILES[@]}"; do
  if [ -f "${RESOLVED_FILES[$index]}" ]; then cp -p "${RESOLVED_FILES[$index]}" "$RESOLVED_KEPT/$index"; fi
done
restore_resolved_files() {
  for index in "${!RESOLVED_FILES[@]}"; do
    if [ -f "$RESOLVED_KEPT/$index" ]; then cp -p "$RESOLVED_KEPT/$index" "${RESOLVED_FILES[$index]}"; fi
  done
  rm -rf "$RESOLVED_KEPT"
}
trap restore_resolved_files EXIT
UI_TEST_TARGET="${LUNGFISH_XCUI_TARGET_NAME:-LungfishXCUITests}"

# The fixtures folder for the run, from either spelling (xcodebuild forwards TEST_RUNNER_ names to the runner, but the
# pair near the end of this script does not depend on that), checked here so a wrong folder costs seconds and not a build.
LUNGFISH_RELEASE_SMOKE_FIXTURES="${LUNGFISH_RELEASE_SMOKE_FIXTURES:-${TEST_RUNNER_LUNGFISH_RELEASE_SMOKE_FIXTURES:-}}"
if [ -n "$LUNGFISH_RELEASE_SMOKE_FIXTURES" ]; then
  case "$LUNGFISH_RELEASE_SMOKE_FIXTURES" in
    /*) ;;
    *) echo "error: LUNGFISH_RELEASE_SMOKE_FIXTURES must be an absolute path, got: $LUNGFISH_RELEASE_SMOKE_FIXTURES" >&2; exit 1 ;;
  esac
  if [ ! -d "$LUNGFISH_RELEASE_SMOKE_FIXTURES/analyses" ]; then
    echo "error: LUNGFISH_RELEASE_SMOKE_FIXTURES must name a folder that holds analyses/, got: $LUNGFISH_RELEASE_SMOKE_FIXTURES" >&2
    exit 1
  fi
fi

# --smoke: run only the diagnostic tier's core -- the boot/reachability robots
# that were green in the 2026-08-22 triage (build/xcui-final2.log) and do not
# depend on the Tools-menu redesign follow-up work. Keep this list in sync
# with build/xcui-triage-report.md's disposition table; it is meant to answer
# "is the app fundamentally launchable and automatable right now?" quickly,
# not to replace the full 34-test run.
SMOKE_TEST_IDENTIFIERS=(
  "LungfishXCUITests/BundleBrowserXCUITests/testOpeningReferenceBundleShowsBrowserAndPreservesSelection"
  "LungfishXCUITests/DatabaseSearchXCUITests/testDeterministicSearchChangesPrimaryActionToDownloadSelectedAfterSelection"
  "LungfishXCUITests/DatabaseSearchXCUITests/testOpeningNCBISearchThroughToolsMenuShowsUnifiedSearchDialog"
  "LungfishXCUITests/DatabaseSearchXCUITests/testOpeningPathoplexusRequiresConsentBeforeSearchActionsAreEnabled"
  "LungfishXCUITests/DatabaseSearchXCUITests/testSwitchingDestinationsPreservesEnteredQueryText"
  "LungfishXCUITests/MainWindowNavigationXCUITests/testOperationsPanelFailedOperationOpensPrefilledGitHubIssueWithoutNetwork"
  "LungfishXCUITests/MainWindowNavigationXCUITests/testToolbarAndAnalysesGroupAreReachableByPointerAndKeyboard"
  "LungfishXCUITests/PrimerTrimXCUITests/testInspectorExposesPrimerTrimButtonAndOpensDialog"
  "LungfishXCUITests/PrimerTrimXCUITests/testRunButtonProducesNewAlignmentTrack"
  "LungfishXCUITests/ProjectLifecycleXCUITests/testUITestProjectPathLaunchOpensProjectWithoutWelcome"
  "LungfishXCUITests/ProjectLifecycleXCUITests/testWelcomeCreateProjectLogsRequestAndCreatesInjectedProject"
  "LungfishXCUITests/ProjectLifecycleXCUITests/testWelcomeOpenProjectLogsRequestAndOpensInjectedProject"
)

SMOKE_MODE=0
POSITIONAL_ARGS=()
for arg in "$@"; do
  if [ "$arg" = "--smoke" ]; then
    SMOKE_MODE=1
  else
    POSITIONAL_ARGS+=("$arg")
  fi
done

ONLY_TESTING_ARGS=()
if [ "$SMOKE_MODE" = "1" ]; then
  if [ "${#POSITIONAL_ARGS[@]}" -gt 0 ]; then
    echo "warning: --smoke ignores explicit test identifiers; running the smoke tier only" >&2
  fi
  for identifier in "${SMOKE_TEST_IDENTIFIERS[@]}"; do
    ONLY_TESTING_ARGS+=("-only-testing:$identifier")
  done
elif [ "${#POSITIONAL_ARGS[@]}" -gt 0 ]; then
  for identifier in "${POSITIONAL_ARGS[@]}"; do
    ONLY_TESTING_ARGS+=("-only-testing:$identifier")
  done
fi

SWIFTPM_OPTIONS="$(python3 "$ROOT_DIR/scripts/release/swiftpm_build.py")"
SWIFT_BUILD_ARGS=()
while IFS= read -r option; do SWIFT_BUILD_ARGS+=("$option"); done <<< "$SWIFTPM_OPTIONS"

if [ "${LUNGFISH_XCUI_SKIP_CLI_BUILD:-0}" != "1" ]; then
  swift build "${SWIFT_BUILD_ARGS[@]}" --package-path "$ROOT_DIR" --product lungfish-cli
fi

# Resolve the lungfish-cli binary path once, here, from the same SwiftPM
# invocation the build step above just used -- rather than letting the test
# process re-derive it later by shelling out to `swift build --show-bin-path`
# on its own (see LungfishFixtureCatalog.swiftPMBinPath). Shelling out from
# inside the XCUITest host process is fragile: it depends on that process
# inheriting a working PATH/environment under xcodebuild's automation
# session, and can race the `.build/.lock` SwiftPM holds during the build
# step above. Resolving it here and threading it through the xctestrun's
# test-host EnvironmentVariables is the robust fix.
LUNGFISH_CLI_BIN_PATH="$(swift build "${SWIFT_BUILD_ARGS[@]}" --package-path "$ROOT_DIR" --product lungfish-cli --show-bin-path)/lungfish-cli"
if [ ! -x "$LUNGFISH_CLI_BIN_PATH" ]; then
  echo "error: resolved lungfish-cli path is not executable: $LUNGFISH_CLI_BIN_PATH" >&2
  exit 1
fi

BUILD_FOR_TESTING_CMD=(
  xcodebuild
  build-for-testing \
  -project "$PROJECT_PATH" \
  -scheme "$SCHEME_NAME" \
  -destination "$DESTINATION" \
  -derivedDataPath "$DERIVED_DATA_PATH" \
  CODE_SIGN_IDENTITY=- \
  CODE_SIGNING_ALLOWED=YES
)
if [ "${#ONLY_TESTING_ARGS[@]}" -gt 0 ]; then
  BUILD_FOR_TESTING_CMD+=("${ONLY_TESTING_ARGS[@]}")
fi
"${BUILD_FOR_TESTING_CMD[@]}"

find "$DERIVED_DATA_PATH/Build/Products" -maxdepth 1 -name '*.patched*.xctestrun' -delete

XCTESTRUN_FILE="$(find "$DERIVED_DATA_PATH/Build/Products" -maxdepth 1 -name '*.xctestrun' ! -name '*.patched*.xctestrun' -print -quit)"
if [ -z "$XCTESTRUN_FILE" ]; then
  echo "No .xctestrun file was generated in $DERIVED_DATA_PATH/Build/Products" >&2
  exit 1
fi

PATCHED_XCTESTRUN_FILE="${XCTESTRUN_FILE%.xctestrun}.patched.xctestrun"
cp "$XCTESTRUN_FILE" "$PATCHED_XCTESTRUN_FILE"

UI_TARGET_APP_PATH="$(
  /usr/libexec/PlistBuddy \
    -c "Print :$UI_TEST_TARGET:DependentProductPaths:0" \
    "$PATCHED_XCTESTRUN_FILE"
)"

if [[ "$UI_TARGET_APP_PATH" != *.app ]]; then
  echo "Expected the first dependent product for $UI_TEST_TARGET to be an .app bundle, got: $UI_TARGET_APP_PATH" >&2
  exit 1
fi

# xcodebuild currently emits a bare target name for macOS UITargetAppPath in this project.
/usr/libexec/PlistBuddy -c "Delete :$UI_TEST_TARGET:UITargetAppPath" "$PATCHED_XCTESTRUN_FILE" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :$UI_TEST_TARGET:UITargetAppPath string $UI_TARGET_APP_PATH" "$PATCHED_XCTESTRUN_FILE"

# Thread the resolved lungfish-cli path into the LungfishXCUITests host
# process's own environment (distinct from UITargetAppEnvironmentVariables,
# which only affects the app under test). LungfishFixtureCatalog.cliBinaryURL
# reads LUNGFISH_CLI_PATH first and only falls back to shelling out to `swift
# build --show-bin-path` when it is unset, so this makes fixture builders
# (e.g. LungfishProjectFixtureBuilder.makeAlignmentTreeBundleProject, which
# shells out to lungfish-cli directly to author .lungfishmsa/.lungfishtree
# fixtures) resolve the binary deterministically instead of re-deriving it.
/usr/libexec/PlistBuddy -c "Delete :$UI_TEST_TARGET:EnvironmentVariables:LUNGFISH_CLI_PATH" "$PATCHED_XCTESTRUN_FILE" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :$UI_TEST_TARGET:EnvironmentVariables:LUNGFISH_CLI_PATH string $LUNGFISH_CLI_BIN_PATH" "$PATCHED_XCTESTRUN_FILE"

# Thread the fixtures folder into the runner the same way, when the caller names one.
# LungfishFixtureCatalog.fixturesRoot reads LUNGFISH_RELEASE_SMOKE_FIXTURES before it looks in
# the checkout, which sits under ~/Documents on this Mac and raises a privacy prompt that no
# unattended run can answer. The xctestrun's own EnvironmentVariables carry it, the route that
# LUNGFISH_CLI_PATH takes above, so the variable reaches the runner whatever xcodebuild passes on.
# The folder must hold analyses/ (the sidebar twin copies a result out of it), and a folder that
# does not stops the run at the top of this script, before the builds, since the test would otherwise fail on its first fixture.
if [ -n "$LUNGFISH_RELEASE_SMOKE_FIXTURES" ]; then
  /usr/libexec/PlistBuddy -c "Delete :$UI_TEST_TARGET:EnvironmentVariables:LUNGFISH_RELEASE_SMOKE_FIXTURES" "$PATCHED_XCTESTRUN_FILE" >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c "Add :$UI_TEST_TARGET:EnvironmentVariables:LUNGFISH_RELEASE_SMOKE_FIXTURES string $LUNGFISH_RELEASE_SMOKE_FIXTURES" "$PATCHED_XCTESTRUN_FILE"
fi

TEST_WITHOUT_BUILDING_CMD=(
  xcodebuild
  test-without-building \
  -xctestrun "$PATCHED_XCTESTRUN_FILE" \
  -destination "$DESTINATION"
)
if [ "${#ONLY_TESTING_ARGS[@]}" -gt 0 ]; then
  TEST_WITHOUT_BUILDING_CMD+=("${ONLY_TESTING_ARGS[@]}")
fi
"${TEST_WITHOUT_BUILDING_CMD[@]}"
