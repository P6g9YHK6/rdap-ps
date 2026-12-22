<p align="center"><img src="logo.png" width="128" alt="rdap-ps logo"></p>

# rdap-ps

[![CI](https://github.com/P6g9YHK6/rdap-ps/actions/workflows/ci.yml/badge.svg)](https://github.com/P6g9YHK6/rdap-ps/actions/workflows/ci.yml)
[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/RDAP)](https://www.powershellgallery.com/packages/RDAP)
[![Whois data](https://github.com/P6g9YHK6/rdap-ps/actions/workflows/whois-data.yml/badge.svg)](https://github.com/P6g9YHK6/rdap-ps/actions/workflows/whois-data.yml)
[![License](https://img.shields.io/github/license/P6g9YHK6/rdap-ps)](LICENSE)

PowerShell module for RDAP lookups. RDAP is the JSON based replacement for whois, run by the same registries (ICANN, RIRs, ccTLDs).

Works on Windows PowerShell 5.1 and PowerShell 7 on Windows, Linux and macOS.

## Install

```powershell
Install-Module RDAP -Scope CurrentUser
```

## Usage

The module exports `Get-RDAPData` and two aliases, `whois` and `rdap`. The query type (domain, IP or AS number) is detected automatically.

```powershell
whois example.com
rdap 1.1.1.1
rdap 2606:4700::/32
rdap AS13335
rdap müller.ch
```

Several queries at once through the pipeline:

```powershell
'google.com', '8.8.8.8', 'AS15169' | rdap | Select-Object objectClassName, handle, name, ldhName
```

Force a type, or use another RDAP server:

```powershell
Get-RDAPData 13335 -Type autnum
Get-RDAPData example.com -Server https://rdap.verisign.com/com/v1
```

Skip RDAP and use classic port 43 whois only (domains, IPs and AS numbers):

```powershell
whois example.com -Legacy
whois 8.8.8.8 -Legacy
```

Stay on RDAP only, with no whois or DNS fallback:

```powershell
rdap google.it -NoWhoisFallback
```

The result is the raw RDAP response as a PowerShell object, so everything in it can be read directly:

```powershell
(rdap example.com).events
(rdap example.com).nameservers.ldhName
```

## How it works

Queries go to https://rdap.org, which redirects to the authoritative server listed in the IANA bootstrap files (https://data.iana.org/rdap/). Internationalized domain names are converted to punycode before the request.

Some registries run RDAP without being listed by IANA. These are queried directly:

- .ch and .li: https://rdap.nic.ch
- .de: https://rdap.denic.de
- .us: https://rdap.nic.us
- .af: https://rdap.nic.af
- .aw: https://rdap.nic.aw

Many ccTLDs (.it, .jp, .es, .be, .eu, .ru and around 200 more) have no RDAP at all. For those the module falls back step by step:

1. Classic whois on port 43, using a built-in table of whois servers taken from the IANA root zone database (Data/WhoisServers.txt). TLDs missing from it are looked up live through whois.iana.org. The result has `source` set to `whois` and the raw text in `whois`.
2. If the registry has no whois server, or it refuses or ignores the connection (some only answer whitelisted IPs, like .es), the domain is checked with DNS over HTTPS (Cloudflare, then Google). The result has `source` set to `dns` and lists the nameservers, so you still learn whether the domain exists and where it is hosted.

RDAP results keep the normal RDAP fields, so `(rdap example.com).nameservers.ldhName` works for RDAP and DNS results alike.

Failed lookups produce normal PowerShell errors (not found, rate limited, invalid query, connection error), so `-ErrorAction` and `try`/`catch` work as expected.

Note: on Linux and macOS the `whois` alias takes priority over the system whois command while the module is loaded. Call it by full path (for example `/usr/bin/whois`) or run `Remove-Item Alias:whois` if you need the original.

## Development

`build.ps1` runs the same checks as CI and installs the pinned Pester and PSScriptAnalyzer versions if they are missing:

```powershell
./build.ps1              # PSScriptAnalyzer and the offline Pester tests
./build.ps1 -Task Lint   # PSScriptAnalyzer only
./build.ps1 -Task Live   # real lookups against the registries
```

The offline tests mock every network call, except the whois client tests which talk to a local TCP server. CI runs them on Linux and Windows with PowerShell 7, and on Windows PowerShell 5.1. The live tests run weekly.

`Data/WhoisServers.txt` is rebuilt from the IANA root zone database every month by `tools/Update-WhoisServers.ps1`; the [whois data workflow](.github/workflows/whois-data.yml) opens a pull request when it changed. The live tests check every RDAP server in the override table of `Get-RDAPData`.

To release, bump `ModuleVersion` and `ReleaseNotes` in `RDAP.psd1`, then push a matching tag (`v1.2.3`). The release workflow runs CI again, publishes to the PowerShell Gallery and creates the GitHub release.

See [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request, and [SECURITY.md](SECURITY.md) to report a vulnerability privately.

## Links

- RDAP overview from ICANN: https://www.icann.org/rdap
- ICANN reference client: https://github.com/icann/icann-rdap
- SWITCH RDAP for .ch and .li: https://www.nic.ch/whois/rdap/

## License

[MPL-2.0](LICENSE). Versions up to 1.0.2 were released under the MIT license.
