# Next Release Handoff

## September 6 publication completed

Preview [2026.9.9](https://github.com/dhoconno/lungfish-genome-explorer/releases/tag/v2026.9.9), build 4502, was published from `5ec6c2473aa35af082fcd50bc910af7141d5fafc` after the operator completed explicit setup. Publication reused the retained candidate without rebuilding and completed in 275.150 seconds. App and DMG notarization were Accepted, stapling and signature checks passed, and the GitHub prerelease, Preview feed and legacy Alpha bridge were verified. The historical setup blocker below is resolved.

The DMG is `Lungfish-2026.9.9-arm64.dmg` (166,399,416 bytes), SHA-256 `457922b8325ca62e6217aac217ab9da6b99df4efc45080147c5f8de70671530d`. Retained artifacts and signing journals are under `build/Release/preview/5ec6c2473aa35af082fcd50bc910af7141d5fafc/`. The signed app and both feeds agree on build 4502; the legacy text metadata's `build_number` field is empty and must not be used as build-number authority. Gatekeeper reported the notarized identity but also `override=security disabled` on this host; explicit signature and staple validation passed independently.

## September 5 redesign handoff (historical)

The redesign is integrated into main with the prior app remediation. Version 2026.9.9 is still an unpublished Preview. The archive-action prototype passed at `c8d6b8126fc5f1297d0ef5fffc78a86937f9e53b` in 15 minutes 8 seconds; its exact candidate reuse took 1.474 seconds. That package timing does not measure the subsequent incremental Release build path. The corrected native package passed at `f4f0d78caecb346dd9e02020c85512516384fba7` in 96.224 seconds with retained compiler products: Xcode took 3.358 seconds and compiled zero Swift/C files. Cold native compilation itself took 665.871 seconds; its initial package correctly failed on unstripped debug-map paths, since corrected and validated. No final end-to-end cold-package timing is claimed. Warm Debug measured 17 seconds, or 24 seconds with full portability checks.

This Mac reports Package READY and Publish NOT READY because credential setup proof has not been established. Run explicit `setup` after provisioning trusted Keychain access; it may require one-time operator authorization. No new signed DMG, GitHub release or Sparkle feed was created during the redesign. Use the current-HEAD `package preview` receipt, rather than an older benchmark candidate, for publication. Existing stashes and rescue archives remain preserved; completed implementation branches were removed.

## Current authority

Use only:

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

Re-run `publish` for partial-release recovery. It derives the exact
current-HEAD/channel receipt and continues without rebuilding. Direct builder
commands, public prepare/resume/status modes, shell `release.env`, and implicit
release pruning are retired. Nightly uses the same front door; GitHub Actions
is advisory and never authorizes or blocks publication. Retention is a separate
explicit maintenance task.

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

## Channel and installation ledger

- Preview: `Lungfish Preview.app`, `Lungfish Genome Explorer Preview`,
  `sparkle-beta/appcast-beta.xml`, legacy
  `sparkle-alpha/appcast-alpha.xml`, GitHub prerelease.
- Stable: `Lungfish.app`, `Lungfish Genome Explorer`,
  `sparkle-stable/appcast-stable.xml`, full GitHub release.

Preview uses `com.lungfish.browser.preview`; Stable retains
`com.lungfish.browser`. Distinct identifiers, wrapper paths, names, feeds, and
updater hosts make installation, launch, updates, and identifier-keyed state
independent during side-by-side use. Older Preview builds require a one-time manual reinstall from a
current Preview DMG and manual migration of any desired Preview settings.

## Transaction and cache ledger

Release compilation uses the native Xcode `build` action in the persistent compiler
namespace. The packager assembles the retained `.xcarchive` layout from the app,
dSYMs and `Info.plist`; the layout is not evidence of an Xcode `archive` invocation.

Package is credentialless and authoritative. It checks source and package
Doctor, verifies committed dependency manifests, runs the contract-defined focused and
channel gates locally, assembles and smoke/portability-checks the actual
artifact, then writes and verifies it under
`build/Release/<channel>/<40-hex-commit>/`. Publish verifies that receipt before
loading credentials, checks setup proof and feed floors,
pushes the annotated tag, repeats live readiness, signs without rebuilding,
notarizes, staples, publishes, and
independently verifies. Preview uses strict Alpha/Beta live floors; Stable also
checks Stable and permits absence only before that feed exists.

Only SwiftPM and DerivedData compiler intermediates are cached under the
private fingerprint namespace. The path-independent fingerprint binds the
repository, exact compiler/SDK identities, architecture/deployment, locks,
contract, and recipe. Compatible repeated builds serialize and reuse one
namespace; incompatible inputs select siblings. Candidate receipts, payloads,
DMGs, signatures, feeds, and credentials are never cached, cached bytes are not
release authority, and nothing is implicitly pruned.

## Historical recovery ledger

`v2026.8.4` was the first Stable CalVer release. Its automatic Toolset
conformance job exposed a test-only MEGAHIT path that bypassed the shipped
command builder. The immutable correction shipped as Stable `v2026.8.5`.

Dependency set 2026.2 was completed by the CalVer Preview train. `v2026.8.1`
was withdrawn after a bundled micromamba portability defect; corrected Preview
artifact `v2026.8.3` replaced it, while `v2026.8.2` remained an unpublished
preparation tag. Current release decisions come from remote tags, GitHub
release state, committed per-version notes, the release contract, and the
current coordinator—not these historical events.
