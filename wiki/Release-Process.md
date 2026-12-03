# Release Process

This page documents how to ship a new version of SPSWeather. The process is centered on a single source of truth — the `ModuleVersion` field of `SPSWeather.Common.psd1` — and a `v*` git tag that triggers the GitHub release workflow.

## Versioning policy

SPSWeather follows [Semantic Versioning 2.0](https://semver.org/spec/v2.0.0.html).

| Bump | When |
|---|---|
| MAJOR (X.0.0) | Breaking change in the `.psd1` config/secrets format, the package layout, or a public module function signature. |
| MINOR (X.Y.0) | New backward-compatible feature (new check, new public function, new optional setting). |
| PATCH (X.Y.Z) | Bug fix or documentation-only change. |

## Release checklist

### 1. Bump the version

Edit **one** value in `src/Modules/SPSWeather.Common/SPSWeather.Common.psd1`:

```powershell
ModuleVersion = '2.0.0'   # was '1.0.3'
```

This single change propagates automatically to:

- The script banner (`$spsWeatherVersion` is read from `(Get-Module SPSWeather.Common).Version`)
- The `SPSWeather` Event Log header (`SPSWeather Version: 2.0.0`)
- The `Get-Module SPSWeather.Common` version surfaced to users

### 2. Promote `[Unreleased]` in `CHANGELOG.md`

Move the `[Unreleased]` block to a dated section for the version being released and add a fresh empty `[Unreleased]` heading on top:

```markdown
## [Unreleased]

## [2.0.0] - 2026-MM-DD

### Added
...
```

### 3. Replace `RELEASE-NOTES.md`

`RELEASE-NOTES.md` is used **verbatim** as the body of the GitHub Release. It must contain **only** the section of the version being released (no `[Unreleased]` header).

Since **3.8.0** the notes are **light**: the `CHANGELOG.md` keeps the full paragraph of each change, and the notes do not repeat it. They must still be **readable on their own**, since they are the page that people read before they update, so they are never replaced by a bare link. The template:

| Block | What it holds |
|---|---|
| Summary | Two to four sentences: what the release does, and what a farm will notice at its first run. |
| `### Added`, `### Changed`, `### Fixed` | **One bullet for each change, three or four lines at most**: what it does, whether it is on by default, what changes at the first run, the optional block and the `ExclusionRules` value, a link to its wiki page, and the issue numbers. The detail stays in the change log. |
| `### Upgrade notes` | Kept in full: what to change (usually nothing), what to expect at the first run, how to accept or turn off a new line. |
| `### What has been tested` | Kept in full: what was tried on a farm, and **what was not** (a statement that no test supports does not go in). |
| `### Known issues` | Kept in full, with the issue numbers. |
| `### Not in this release` | Kept in full: what is planned for the next versions, with the issue numbers. |

End the notes with a link to the change log **of the tag** (`https://github.com/luigilink/SPSWeather/blob/vX.Y.Z/CHANGELOG.md`): a relative link does not resolve in the body of a release. Links to the wiki use its full address for the same reason. `release.yml` publishes the file as it is and needs no change.

### 4. Validate locally

```powershell
Import-Module .\src\Modules\SPSWeather.Common\SPSWeather.Common.psd1 -Force
(Get-Module SPSWeather.Common).Version    # should match the bumped version
Invoke-Pester -Path .\tests
Invoke-ScriptAnalyzer -Path .\src\Modules\SPSWeather.Common -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
```

### 5. Commit on a release branch

```bash
git checkout -b release/2.0.0
git add -A
git commit -m "release: v2.0.0"
git push -u origin release/2.0.0
```

Open a Pull Request, review, merge to `main`.

### 6. Tag from `main`

```bash
git checkout main
git pull
git tag v2.0.0
git push origin v2.0.0
```

The `.github/workflows/release.yml` workflow runs automatically. It:

1. Builds the **offline documentation** from `wiki/` into `src/` (`README.html` and `docs\`) and checks it (see [Offline documentation](#offline-documentation)).
2. Packages the **contents** of `src/` into `SPSWeather-v2.0.0.zip` (the archive extracts straight to `README.html`, `docs\`, `SPSWeather.ps1`, `Config\` and `Modules\`, with no `src/` wrapper).
3. Publishes a GitHub Release using `RELEASE-NOTES.md` as the body.
4. Attaches the ZIP and `LICENSE` to the release.

### 7. Verify

- **Releases**: <https://github.com/luigilink/SPSWeather/releases> — the new release is listed with the expected body and ZIP, and the ZIP holds `README.html` and `docs\index.html`.
- **Actions**: <https://github.com/luigilink/SPSWeather/actions> — `release.yml` and `pester.yml` ran green.
- **Wiki**: <https://github.com/luigilink/SPSWeather/wiki> — `wiki.yml` synced any `wiki/` changes pushed in the same release.

## Offline documentation

The servers that run SPSWeather often have no Internet access and cannot reach this wiki, so the release package carries an HTML copy of it. The wiki stays the **only source**: the copy is generated at release time, is git-ignored (`src/docs/` and `src/README.html`) and is never edited by hand.

| In the package | What it is |
|---|---|
| `README.html` | Next to `SPSWeather.ps1`: gives the version of the release and opens `docs\index.html`. A `README.md` would not open with a double click on a Windows server. |
| `docs\` | One standalone page per wiki page (`Home` becomes `index.html`), with `_Sidebar.md` as the menu of every page and the version in the footer. |

The pages need no network: the CSS is inlined and there is no script, web font or CDN. The links that start with `https://` (issues, releases) only work when the reader has a connection.

### How it is built

- `.github/scripts/build-offline-docs.sh [package-dir] [version-label]` converts the pages with [pandoc](https://pandoc.org/) (installed from apt on the runner), the filter `.github/offline-docs/rewrite-links.lua` (turns `Page` and `Page#anchor` into `Page.html`, and stops the build on a link to an unknown page), the template `template.html` and the style `style.css` of the same folder.
- `.github/scripts/check-offline-docs.py <package-dir> <wiki-dir>` fails, with a message of its own, on a missing page or `README.html`, a broken internal link, a broken anchor, and a resource that needs the network (`<script>`, `<link>`, `src`, CSS `url()` or `@import`; an embedded `data:` URL is fine).
- `release.yml` runs both before it zips `src/`. `docs.yml` runs both on the pull requests that touch `wiki/` or the generator, then builds the ZIP like `release.yml` without publishing it, and checks that `README.html`, `docs/index.html` and `SPSWeather.ps1` are inside: a broken link fails the pull request instead of a release.

### Build it by hand

Needs `pandoc` and `python3`, on Linux or macOS (or WSL):

```bash
.github/scripts/build-offline-docs.sh src v2.0.0
python3 .github/scripts/check-offline-docs.py src wiki
```

Open `src/README.html` in a browser. To try it in a copy of the package, give another folder as the first argument.

## Undoing a release

If you tagged too early:

```bash
git tag -d v2.0.0
git push origin --delete v2.0.0
```

Then delete the auto-created Release on GitHub, fix what needs fixing, commit, and re-tag from the new HEAD.

> ⚠️ **Don't move a published tag** that has been live for more than a few minutes. Prefer publishing a `vX.Y.(Z+1)` patch release instead of rewriting `vX.Y.Z`.

## See also

- [Keep a Changelog](https://keepachangelog.com/en/1.0.0/)
- [Semantic Versioning 2.0](https://semver.org/spec/v2.0.0.html)
- [Configuration reference](Configuration)
- [Usage](Usage)
