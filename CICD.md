# CI/CD

Lucerne is a Swift Package Manager app. CI builds and tests it on a macOS runner (the
only place it actually compiles — the package is authored on Linux, which has no
AppKit), and the release workflow assembles an unsigned, ad-hoc-codesigned
`Lucerne.app`, packages it as a `.zip` and `.dmg`, and publishes a GitHub Release.

**Mac jobs.** GitHub has few Mac machines, so the Mac jobs run only for releases and
when started by hand (`gh workflow run ci.yml --ref <branch>`). On pull requests and
pushes to `main` they are skipped.

## Workflows

| Workflow | Trigger | Purpose |
| --- | --- | --- |
| `.github/workflows/ci.yml` | Pushes to `main`/`claude/**` and PRs (without the Mac job), manual | macOS: `swift build` + `swift test`, icon generation, app-bundle assembly. Ubuntu: `swift build` + `swift test` of the portable `LucerneCore` (the `.luce` format-conformance signal) in a `swift:6.0-noble` container. |
| `.github/workflows/linux-qt.yml` | Pushes to `main`/`claude/**`, PRs, manual | Build + headless-test the Qt port (`linux/`) on ubuntu-24.04 (Qt 6.4) and ubuntu-22.04 (Qt 6.2 floor); package and smoke-install a `.deb`; repack it as a Flatpak, which is installed and started (`Scripts/test-flatpak.sh`), and as an `.rpm`, which is installed in clean Fedora and openSUSE containers (`Scripts/test-rpm.sh`); assemble an AppImage, add and check its third-party notices (`Scripts/appimage-notices.py`), and smoke-run it. Its `tst_fixtures` walks the same `Tests/Fixtures` corpus as the Swift job — cross-platform compatibility is a checked property. |
| `.github/workflows/release.yml` | Pushing a `v*` tag (e.g. `v1.2.0`) | Build `Lucerne.app`, package `.zip` + `.dmg`; build and attach `lucerne_<v>_amd64.deb` with its `.rpm` and Flatpak repacks (ubuntu-24.04) and `lucerne-x86_64.AppImage` (ubuntu-22.04 base, with the same notices step and check as CI); publish one GitHub Release with all six artifacts. |

## Continuous integration (`ci.yml`)

Runs **Build & test** on `macos-15` when started by hand: prints the Swift version,
then `swift build -v` and `swift test -v`. It then runs `Scripts/GenerateIcons.swift`
(asserting the two `.icns` files it should produce exist) and assembles the app bundle
with `Scripts/make-app.sh --strict` (which fails on any missing input or bundled
resource and self-verifies after signing), then re-checks the result with
`Scripts/verify-app.sh dist/Lucerne.app` — asserting the bundle's executable,
`Info.plist` values, `Lucerne.sdef` (parsed as XML), icons, SwiftPM resource bundle,
and ad-hoc signature — so bundle breakage surfaces in the CI run, not first at
release time.

> CI assembles the bundle with `Scripts/make-app.sh` — the same assembler
> `release.yml` uses (below); local developers use `Scripts/build.sh`, which wraps it
> and reveals the result in Finder (see [`docs/building.md`](docs/building.md)).

## Releases (`release.yml`)

To cut a release:

```
git tag v1.2.3
git push origin v1.2.3
```

Or use the helper, which bumps the committed `CFBundleShortVersionString`
(`Scripts/Info.plist`) and the README version line so local/dev builds report the same
number, then creates and pushes the matching tag:

```
Scripts/release.sh 1.2.3 --push
```

The version is derived from the tag with the leading `v` stripped (e.g. `v1.2.3` →
`1.2.3`), and the build number is the workflow run number. The job runs on `macos-15`.

Before building, the workflow **verifies the tag matches the committed version** — the
tag-derived version must equal both `Scripts/Info.plist`'s `CFBundleShortVersionString`
and the README version marker, failing with a clear message otherwise (this check runs
before the plist is stamped from the tag, so it sees the committed values) — and then
**runs `swift test`**, so a tag can't publish a release from a commit that never went
green.

It produces:

- An **unsigned** `Lucerne.app` assembled by `Scripts/make-app.sh --strict` (`swift
  build -c release` → `dist/Lucerne.app`), with `CFBundleShortVersionString` **stamped
  from the tag** (so the released app's version always matches the tag, regardless of
  the committed plist).
- The app is **ad-hoc codesigned** (`codesign --force --deep --sign -`, done inside
  `make-app.sh`). This is not a Developer ID signature and the app is not notarized — it
  is only required so the app can launch on Apple Silicon.
- A `Lucerne-<version>-macos-<arch>.zip` (via `ditto`) and a
  `Lucerne-<version>-macos-<arch>.dmg` (via `create-dmg`), where `<arch>` is `arm64`,
  `x86_64`, or `universal` as reported by `lipo` on the built binary. Both are verified
  before upload: the zip via `unzip -tq` plus `verify-app.sh` on the unzipped app, and
  the DMG via `hdiutil verify` plus `verify-app.sh` and an `/Applications` symlink
  check on the mounted image.

Both files are attached to a GitHub Release (named `Lucerne <version>`, with
auto-generated notes) via `softprops/action-gh-release`. The release body explains that,
because the app is **unsigned and un-notarized, macOS Gatekeeper warns on first launch**,
and tells users to right-click → Open or run `xattr -dr com.apple.quarantine
/Applications/Lucerne.app`.

## Secrets

None. Neither workflow uses repository secrets beyond the automatically provided
`GITHUB_TOKEN` (which `action-gh-release` uses to create the release). Releases are
intentionally unsigned, so no Apple certificates or notarization credentials are
required.
