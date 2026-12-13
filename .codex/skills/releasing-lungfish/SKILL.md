---
name: releasing-lungfish
description: Use when asked to prepare, package, publish, recover, promote, or validate a Lungfish macOS release, DMG, or Sparkle preview/stable update.
---

# Releasing Lungfish

Use the coordinator for every operator action. Missing provenance, local gate,
signature, notarization, receipt, or remote-verification evidence is a blocker.

## Meaning of build requests

A request for a **Debug build** means a local app for testing. Run the Debug
coordinator and report the local app path; do not publish it.

A request for a **Preview build** or **Stable build** means a complete release
published to GitHub, including signing, notarization, publication, and verified
Sparkle feeds (and the Preview legacy bridge). Packaging an unsigned local
candidate is an intermediate step, never completion of that request. Proceed
through `package` and `publish` without asking for publication approval again:
the channel build request authorizes publication. If a required gate fails,
report the blocker and continue recovery where possible; never describe an
unpublished candidate as an available update. Only stop at packaging when the
user explicitly requests an unsigned candidate or package-only work.

## Supported operator front door

These are the only supported commands:

```text
python3 scripts/release/release.py debug [--portable] [--jobs N]
python3 scripts/release/release.py configure-fork --repository OWNER/REPO --product-name NAME --namespace REVERSE_DNS --sparkle-public-key BASE64 --website URL --documentation URL
python3 scripts/release/release.py configure-machine --signing-identity LABEL --team-id TEAM --notary-profile NAME [--profile PATH]
python3 scripts/release/release.py setup [--profile PATH]
python3 scripts/release/release.py doctor [--profile PATH]
python3 scripts/release/release.py package preview|stable
python3 scripts/release/release.py publish preview|stable [--profile PATH] --evidence-read PATH
python3 scripts/release/release.py void COMMIT
python3 scripts/release/release.py yank preview|stable VERSION [--restore-appcast PATH] [--reason TEXT] [--execute] [--force]
```

There is no public prepare, resume, status, receipt, reuse, or prune
transaction option. Re-run the same `publish` command to recover an interrupted publication;
it derives and verifies the current-HEAD candidate receipt and never rebuilds it.
`build-notarized-dmg.sh`, `release-doctor.py`, and other phase helpers are internal
implementation interfaces. Do not give operators, CI, or nightly direct helper
commands. Release publication never prunes releases, tags, worktrees, or rescue
archives. Retention is a separate, explicit maintenance action with
`scripts/release/prune-github-prereleases.py`.

## Channel contract

The identities below describe upstream. Forks derive corresponding names, identifiers,
URLs and keys from their committed public contract.

Use one suffix-free `YYYY.M.PATCH` sequence across both channels. Determine the
next collision-free version from remote Git tags and GitHub releases.

- Preview packages `Lungfish Preview.app`, displays `Lungfish Genome Explorer Preview`, uses bundle name `Lungfish Preview`, channel `preview`,
  `sparkle-beta/appcast-beta.xml`, the `sparkle-alpha/appcast-alpha.xml` legacy
  bridge, and a GitHub prerelease.
- Stable packages `Lungfish.app`, displays `Lungfish Genome Explorer`, uses
  bundle name `Lungfish`, channel `stable`,
  `sparkle-stable/appcast-stable.xml`, and a full GitHub release.

The signed metadata is `CFBundleDisplayName=Lungfish Genome Explorer Preview`,
`CFBundleName=Lungfish Preview`, and `LungfishReleaseChannel=preview` for
Preview; Stable uses `CFBundleDisplayName=Lungfish Genome Explorer`,
`CFBundleName=Lungfish`, and `LungfishReleaseChannel=stable`.

Preview uses bundle identifier `com.lungfish.browser.preview`; Stable retains
`com.lungfish.browser`. Their distinct identifiers, wrapper names, feeds, and
updater hosts make installation, launch, updates, and identifier-keyed state
independent during side-by-side use. Because older Preview builds used the Stable identifier, they need
a one-time manual reinstall from a current Preview DMG; migrate any desired
Preview settings manually rather than expecting an in-place Sparkle update.

Preview notes and About text carry: “Preview builds are under rapid iterative
development. Features may be incomplete, change quickly, or require additional
feedback.”

Every `docs/release-notes/<version>.md` begins with `Channel:`, `Previous
versioned release:`, `Stable baseline:`, and `Dependency set:`. Preview notes
describe the previous versioned-release delta. Stable notes reconcile the Git
diff and all intervening committed notes from the latest full versioned GitHub
release, or the recorded bootstrap baseline, and include `## Included preview
releases`. Git tags, GitHub release state, and committed notes are the ledger.

## Debug build

Run `python3 scripts/release/release.py debug` for incremental local development.
The coordinator selects supported Xcode and assembles the GUI and CLI from one
Swift Build graph. The default performs cheap bundle/CLI checks; add
`--portable` for the full relocation and self-containment diagnostic. `--jobs N`
bounds build parallelism. Neither option runs the unit or UI suites.

When delivering Debug, identify the exact app path and version and check for
older installed copies that could be launched accidentally. If the user requests
replacement or cleanup, install the verified new app in the agreed location and
remove only verified obsolete Debug artifacts. Preserve projects, preferences,
managed tools, and databases.

The upstream result is `build/Debug/Lungfish Debug.app`, displaying
`Lungfish Genome Explorer Debug`, bundle name `Lungfish Debug`, identifier
`com.lungfish.browser.debug`, channel `debug`. Fork names and identifiers come
from `config/release-contract.json`. It is locally ad-hoc signed, not Developer ID signed,
and not notarized. It is self-contained and relocatable with no checkout or `.build`
dependency; use the portable check when validating that property. Debug is not a release,
has no updater or publication path, and must never be tagged or uploaded as a release.

## Release machine bootstrap and Doctor

Provision full Xcode `>=27.0,<28` with first launch and license complete,
Git, Bash, ripgrep, Python 3.11+, and authenticated `gh` for the selected repository.
The release runtime uses only the Python standard library. The contract requires
Swift `>=6.4,<7`, macOS SDK 27, deployment target 26.0, arm64, and 20 GiB free on
cache and output volumes. The coordinator selects supported Xcode; do not use a
manual `xcode-select` workaround.

The supported compiler is Xcode 27 / Swift 6.4 with SDK 27; the app still targets
macOS 26.0. SwiftPM Debug builds and test gates explicitly use `--build-system
swiftbuild`, the supported Swift Build engine. Packaging and helper scripts ask
that same engine and configuration for `--show-bin-path`; they never reuse an
inferred native-engine product path. Release app compilation continues through
`xcodebuild` with the macOS 27 SDK and the same macOS 26 deployment target.
A compiler/SDK upgrade creates a new cache fingerprint and requires fresh gate
and candidate evidence; old Xcode 26 receipts do not validate an Xcode 27 build.

For a fork, first set its origin and run `configure-fork` with its own product name,
reverse-DNS namespace, Sparkle public key and public URLs. Review and commit the
public contract. This changes app/CLI metadata, feeds and runtime state isolation;
it does not rename scientific formats, modules or resource identities.

Import the Developer ID Application certificate/private key, provision a notarytool
Keychain profile and a Sparkle EdDSA Keychain account, then run `configure-machine`.
Its optional `--signing-keychain`, `--certificate-sha1`, `--notary-keychain` and
`--sparkle-account` select existing credentials. It probes no secrets, writes an
owned regular mode-0600 profile atomically under mode-0700 directories, and never
overwrites an existing profile. New v2 profiles default to
`~/.config/lungfish/releases/<repository-hash>.json`; strict legacy v1
`~/.config/lungfish/release.json` remains supported. Profiles contain selectors,
never passwords or private keys. Do not export Sparkle keys to shell files.

Run `setup` explicitly after provisioning. Setup may request macOS authorization;
it tests actual disposable signing, verifies the signing team, independently checks
Sparkle against the committed public key, and checks notary/GitHub access. Successful
proof is bound to repository, credential selectors, public key, tool hashes and boot.
It remains valid during the same boot while those inputs match; rerun setup after
a reboot or binding change. Setup does not require a clean source checkout or a
managed verification environment. It never installs or repairs prerequisites.

Run `doctor` for separate package/publish readiness. Unattended Doctor/publish fail
early without matching setup proof and do not repeat setup probes. Closing stdin
and timeouts do not suppress macOS Keychain dialogs: a subsequently locked Keychain
or changed ACL can still require operator repair. Commands have bounded process groups
and safe logs; failure preserves recovery evidence instead of waiting indefinitely.

## Package, publish, and recovery

`package` is credentialless and is the blocking release gate. It verifies the
source checkout, runs package Doctor, verifies committed dependency manifests, and runs the contract-defined focused and channel gates locally.
Both channels run the compact headless `release` profile once; UI and external-tool
conformance are optional diagnostics. The default manifest policy requires no installed
managed environment or parity runtime. Unit-tier evidence must cover HEAD: `package`
reuses a passing unit-tier result on HEAD, or on an ancestor that differs only in
`gates.releaseNeutralPaths` such as release notes. Preview also accepts a reviewed
test repair under `docs/contracts/PREVIEW-VERIFICATION.md`.
Follow its early notes and affected replay check, account queue and review procedure.
Stable keeps the normal unit and full evidence rules. When no result covers the
commit, package runs the unit tier itself. It compiles, assembles and smoke-tests the unsigned app while those gates run,
and creates and verifies the candidate receipt at
`build/Release/<channel>/<40-hex-commit>/unsigned-candidate-receipt.json` only after
every gate passed; a failed gate stops the build and leaves no receipt. The order of
verification inside a session is `docs/contracts/VERIFICATION-ORDER.md`.

GitHub Actions is advisory only. Main and pull requests run script contracts and a narrow Swift compile/behavior
gate, and explicitly dispatched diagnostic jobs may do more work. Tag pushes do
not start release gates, and Actions never authorizes or blocks publication.

`publish` first derives and verifies that exact channel/current-HEAD receipt,
then loads the strict profile and pinned Keychain/tool inputs. It checks
setup proof and live-feed build floors, creates and pushes the annotated tag,
revalidates setup proof and feed checks, then signs, notarizes,
staples, publishes the immutable versioned release, updates mutable feeds, and
independently verifies remote and local artifacts. Stable requires the strict
Alpha and Beta migration floors plus its Stable floor; only an uninitialized
Stable feed may be absent. Preview requires strict Alpha and Beta floors.

If signing, notarization, or publication stops, preserve the candidate and
run the identical `publish` command again. Receipt verification precedes every
credentialed continuation. Recovery uses the same candidate and never rebuilds.

A rerun after the beta feed took the candidate's build resumes with the same
command. When the versioned release is public, `publish` gives every live-feed
floor, the builder's own floor included, the candidate's version and DMG URL.
A live build equal to the planned one then passes only if each feed item at that
build has that version and that URL. Another item at the planned build, a higher
live build, and a first publish with no versioned release still stop at the
floor with exit 64. The release metadata `build_number` must equal the receipt
build, and the final verification fails when it does not.

Over a draft versioned release `publish` stops before the builder with a message
that names the manual step. Run `gh release view TAG --json isDraft,assets`. If
the DMG asset digest equals the local DMG, publish the draft with
`gh release edit TAG --draft=false`. If the draft has no asset or a wrong one,
delete it with `gh release delete TAG` and never add `--cleanup-tag`, so the tag
stays. Then run the same `publish` command again.

## Compiler cache

Only disposable SwiftPM and DerivedData intermediates are reused under
`/private/var/tmp/lungfish-release-cache/v1/<repository-key>/<fingerprint>/`.
The path-independent fingerprint binds repository identity, Xcode/Swift/SDK
identity, arm64/deployment settings, dependency locks, release contract, and
build recipe. Compatible repeated builds reuse the same serialized namespace;
changed compiler inputs select a sibling. Candidates, receipts, apps, DMGs,
signatures, feeds, and credentials never enter the cache, and cache contents
never authorize release reuse. Version stamps are not compiler inputs, so a new
release reuses the namespace of the previous one. There is no hidden cache or
candidate pruning; `python3 scripts/release/prune-release-cache.py` lists stale
namespaces and removes them only with `--apply`, refusing while a build holds a
namespace lock.

## Load and validate current authority

Before release work, read `config/release-contract.json`, all nine
`release.py --help` surfaces, `docs/release/sparkle-updates.md`,
`.codex/agents/release-agent.md`, `SKILLS.md`, CI/nightly definitions, and
relevant release tests. Run:

```text
python3 .codex/skills/releasing-lungfish/scripts/validate.py --repo-root "$PWD"
```

For a release, also run `git diff --check` and old-version scans. Report only
evidence actually verified: channel, tag/commit and URL, candidate
receipt, archive/app/DMG paths, SHA-256, signature/notary/staple results, feeds
and legacy bridge, local contract gates, optional advisory CI status, artifact
smoke/portability, cleanup, and residual blockers.

## Install and maintain

Run `scripts/install.sh` from this skill directory to link the repository-owned
skill into the personal skill root. Re-run the validator whenever release
tooling or authority changes.

### Optional graphical diagnostics

Routine Preview packaging is headless. Stable packaging runs the real-app smoke as a
release gate, since `gates.appSmokeRequired` is true as of Phase 3.3.
UI, extended and external-tool conformance profiles are explicit diagnostics, selected
with `python3 scripts/test.py list --profile ui`, `--profile extended` or
`--profile tool-conformance`; inspect the declared command and prerequisites before
running it. They do not independently authorize a release.

Real-app graphical checks run `python3 scripts/release/app_smoke_gate.py`, the command
of the `ui` profile, as the console user in an unlocked session on the release Mac, in
a fresh launch home for each test. A null `gates.appSmokeAccount` means the console user,
and a name there binds the run to that account. The gate refuses a locked screen at the
start or the end, a session that is not on the console and a uid of zero. It makes a
fresh launch home for each test and a copy of the fixtures the tests read. A fresh home
alone does not isolate the account. Once a project opens, the candidate writes its
preferences into the account's own domains, so the gate moves the account's Lungfish
preference domains aside before the first launch and fails the run unless it restores
them exactly. It keeps the exact selection and completion, the source and app
identities, the logs and the xcresult hashes. Since Phase 3.3 `package stable` runs the
gate near the end of the build, so a Stable package must run as the console user in an
unlocked session with no Lungfish running. Its preflight checks both before the app
build starts and refuses with the gate's own words, and the Stable receipt does not
bind without the gate's retained evidence. The preflight then names every Finder window
on screen by its frame, and its title when macOS shows it, and stops, since the smoke
drags a file from Finder onto the LGE window and a Finder window in front of it takes
the drop. It reads the windows from CoreGraphics rather than by Apple Events, so it
raises no Automation prompt, and it never closes or moves a window. It also stops when
Finder is hidden, since the smoke shows Finder with all its windows. Run this gate separately
after packaging a Preview and before publishing it. A missing, skipped or incomplete
result blocks a Stable package and blocks publication on both channels.


## Durable signing recovery

Keep `signing-transaction` and the exact candidate when publication stops. Signed
app input, app ZIP and input DMG are immutable and hash-bound to the candidate,
profile and public identity. Repeated `publish` resumes recorded notary submission
IDs with bounded polling and preserves signed bytes; it does not re-sign or re-ZIP
pending inputs. An ambiguous upload without a durable submission ID fails closed:
preserve the journal and reconcile the submission with Apple before retrying. Never
delete transaction state to force a second submission. Changed artifact bytes,
submission IDs or signing context block continuation.

`publish` itself ends with status 1 and prints the builder's status by name.
Exit 75 means Apple has not decided yet (status In Progress), and the same
`publish` command polls the same submission again. Exit 76 means the signing
pipeline stopped with its transaction retained. The `Signing transaction
retained` line above the message gives the reason, and so does the
`AmbiguousUpload` status line when that is the status. Read it before any rerun.

## Release compilation

Release uses native Xcode `build` with Release configuration in the fingerprinted
DerivedData namespace, sharing the GUI and CLI dependency graph. The packager then
assembles a retained `.xcarchive` layout containing the app, dSYMs and `Info.plist`.
This internal artifact layout does not imply an Xcode `archive` action. Candidate
metadata, portability, smoke, receipt and signing checks still apply to those bytes.
Incremental compiler reuse and exact-candidate reuse are measured separately;
a retained cache alone establishes neither a timing result nor release authority.
