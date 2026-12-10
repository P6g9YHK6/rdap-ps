# Contributing

Bug reports, ideas and pull requests are welcome. For anything bigger than a small fix, open an issue first so we can agree on the approach.

## Running it

```powershell
Import-Module ./RDAP.psd1 -Force
whois example.com
```

## Before opening a pull request

```powershell
./build.ps1    # PSScriptAnalyzer and the offline Pester tests, must pass
```

CI runs the same on Linux and Windows with PowerShell 7 and on Windows PowerShell 5.1, plus actionlint. If you touch a lookup path, also run `./build.ps1 -Task Live`.

The module has to keep working on Windows PowerShell 5.1: no PowerShell 7 only syntax in `Functions/` or `Private/`. Scripts in `tools/` only run in CI and may use PowerShell 7.

To change the whois table, edit the overrides in `tools/Update-WhoisServers.ps1` and run it, don't edit `Data/WhoisServers.txt` by hand.

## Releases

Bump `ModuleVersion` and `ReleaseNotes` in `RDAP.psd1`, then push a matching tag (`v1.2.3`). The release workflow publishes to the PowerShell Gallery and creates the GitHub release.

## Style

- Match the surrounding code; `PSScriptAnalyzerSettings.psd1` covers the basics
- Keep pull requests focused on one thing
- Contributions are under the [MIT license](LICENSE), same as the rest of the project
