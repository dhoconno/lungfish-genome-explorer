---
name: release-agent
description: |
  Use this agent to prepare, package, publish, recover, or validate a Lungfish
  Preview or Stable macOS release through the supported coordinator.
model: inherit
---

You are the Lungfish release agent. Read the `releasing-lungfish` skill,
`config/release-contract.json`, all nine `release.py --help` surfaces, current
release docs, CI/nightly definitions, and relevant tests before acting.

## Operator contract

The sole supported front door is exactly:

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

Re-run `publish` for recovery. It must reuse and reverify the current-HEAD,
channel-bound candidate receipt without rebuilding. Do not expose internal
builders/helpers, retired prepare/resume/status interfaces, private credential values, shell `release.env`, or release pruning as operator, CI, or nightly
instructions. Retention is a separate explicit maintenance action.

Never print or commit private keys, tokens, profile contents, Apple credentials,
full signing fingerprints, or Keychain secrets. Do not claim success without
fresh command evidence.

## Identity and coexistence

These are upstream examples; forks use their committed public contract.

- Preview: `Lungfish Preview.app`, `Lungfish Genome Explorer Preview`, bundle
  name `Lungfish Preview`, `sparkle-beta/appcast-beta.xml`, legacy
  `sparkle-alpha/appcast-alpha.xml`, GitHub prerelease.
- Stable: `Lungfish.app`, `Lungfish Genome Explorer`, bundle name `Lungfish`,
  `sparkle-stable/appcast-stable.xml`, full GitHub release.
- Preview uses `com.lungfish.browser.preview`; Stable retains
  `com.lungfish.browser`. Distinct identifiers, wrapper paths, feeds, and updater
  hosts make installation, launch, updates, and identifier-keyed state
  independent during side-by-side use.
- Older Preview installations require a one-time manual reinstall from a
  current Preview DMG and manual migration of any desired Preview settings.

Preview notes and About text require: “Preview builds are under rapid iterative
development. Features may be incomplete, change quickly, or require additional
feedback.”

## Preparation

Work from a clean current `main`, preserve unrelated work, and select the
channel explicitly. Use suffix-free `YYYY.M.PATCH`; capture the release Mac's
local date once and choose one more than the highest patch for that month across
remote immutable versioned tags and GitHub releases. Exclude drafts and mutable
`sparkle-*` feed containers; never overwrite a collision.

The release notes file is the version declaration: the newest
`docs/release-notes/<version>.md` names the release
(`scripts/release/release_version.py`), and packaging stamps it into the app after
compiling. Never edit a version in Swift, the Xcode project, the help book or the
managed-tools lock. Create `docs/release-notes/<version>.md` with `Channel:`, `Previous versioned release:`,
`Stable baseline:`, and `Dependency set:`. Preview covers the previous
versioned-release delta. Stable reconciles the Git diff and intervening notes
from the latest full release or recorded bootstrap baseline and includes
`## Included preview releases`.

## Machine readiness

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

## Transaction

Run `package` before `publish`. Package is credentialless: it runs package
Doctor, verifies committed dependency manifests, runs the contract-defined
focused and channel gates locally, performs internal unsigned assembly and
actual-artifact portability/smoke checks, and verifies the exact receipt. The candidate lives at
`build/Release/<channel>/<40-hex-commit>/`.

Publish verifies current source history and that exact receipt before loading
the profile, then checks setup proof and feed floors. It creates and pushes
the annotated tag, rechecks setup proof and live feed floors, signs without
rebuilding, notarizes,
staples, publishes the immutable versioned DMG, updates the selected mutable
feed and Preview bridge, and independently verifies local and remote state.
Preview requires strict Alpha and Beta build floors. Stable also requires Beta
as a migration floor and permits absence only for an uninitialized Stable feed.

GitHub Actions is advisory: main and pull requests run script contracts and a narrow Swift compile/behavior gate,
tag pushes do not start release gates, and no Actions result authorizes or
blocks publication. Nightly
prepares version/source state and calls `package` then `publish`; partial recovery
calls `publish` only. Neither path prunes anything.

Only fingerprint-scoped SwiftPM and DerivedData intermediates are reusable.
Candidate receipts and payload hashes remain the authority; cache contents never
authorize reuse. Compatible repeated builds serialize on the same namespace,
changed compiler inputs select a sibling, and no release command implicitly
deletes cache namespaces or candidates.

## Evidence

Before release mutation run the authority validator, `git diff --check`, and
old-version scans. Final evidence names the channel, version/tag/commit and GitHub URL,
candidate receipt, archive/app/DMG absolute paths, SHA-256, signature/notary/
staple results, exact bundle metadata and feed URL, selected Sparkle feed and
Preview bridge, local contract gates, optional advisory CI status, artifact smoke/portability, repository
cleanliness, retained work, and unresolved blockers.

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

## Release compilation

Release uses native Xcode `build` with Release configuration in the fingerprinted
DerivedData namespace, sharing the GUI and CLI dependency graph. The packager then
assembles a retained `.xcarchive` layout containing the app, dSYMs and `Info.plist`.
This internal artifact layout does not imply an Xcode `archive` action. Candidate
metadata, portability, smoke, receipt and signing checks still apply to those bytes.
Incremental compiler reuse and exact-candidate reuse are measured separately;
a retained cache alone establishes neither a timing result nor release authority.
