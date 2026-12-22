# Contributing

Bug reports, ideas and pull requests are welcome. For anything bigger than a small fix, open an issue first so we can agree on the approach. Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Running it

```powershell
Import-Module ./RDAP.psd1 -Force
whois example.com
```

[Build](README.md#build) in the README says how the tests work.

## Before opening a pull request

```powershell
./build.ps1                      # PSScriptAnalyzer and the offline Pester tests, must pass
./build.ps1 -Task Stage, Smoke   # installs the module as it is published and uses it, must pass
./build.ps1 -Task Live           # real lookups, if you touched a lookup path
```

If you touched `site/` or `scripts/` (needs Node.js 22 and Chrome or Chromium, `CHROME=/path/to/chrome` if it isn't found):

```bash
npm ci
npx prettier --check .
npm run site && npm run test:site   # also checks accessibility, see ACCESSIBILITY.md
```

If the module's output looks different afterwards, run `npm run media` and commit the new pictures. It makes real lookups.

CI runs the tests on every PowerShell version since 5.1 (see [Build](README.md#build)), plus shellcheck and actionlint. Each job writes its results in the run's summary.

The module has to keep working on Windows PowerShell 5.1: no PowerShell 7 only syntax in `Functions/` or `Private/`, and ASCII only. `tools/Update-WhoisServers.ps1` only runs in CI and may use PowerShell 7.

To change the whois table, edit the overrides in `tools/Update-WhoisServers.ps1` and run it, don't edit `Data/WhoisServers.txt` by hand. A registry added to `Get-RDAPData` also goes in `site/lookup.js`.

## Commits

A type, then one sentence in sentence case that says what changes, for the user where possible: `feat: Look up .xy domains at their registry`, `fix: ...`, `docs: ...`. Types: feat, fix, docs, build, ci, test, chore, refactor; `feat!:` when someone upgrading has to change something. The release notes and the next version come from them.

## Releases

Done by the maintainer with `scripts/release.sh`: it picks the version from the commit types (git-cliff, [`cliff.toml`](cliff.toml)), sets it and the release notes in `RDAP.psd1`, then tags and pushes. The release workflow checks the tag (`scripts/check-release.sh`), publishes to the PowerShell Gallery and creates the GitHub release; the website follows.

## Style

- Match the surrounding code; `PSScriptAnalyzerSettings.psd1`, `.editorconfig` and `.prettierrc.json` cover the basics
- Keep pull requests focused on one thing
- Contributions are under the [MPL-2.0](LICENSE), same as the rest of the project
