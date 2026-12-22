<p align="center"><img src="logo.png" width="128" alt="rdap-ps logo: a route that starts at a ring, turns and ends at a dot, like a lower case r"></p>

# rdap-ps

[![CI](https://github.com/P6g9YHK6/rdap-ps/actions/workflows/ci.yml/badge.svg)](https://github.com/P6g9YHK6/rdap-ps/actions/workflows/ci.yml)
[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/RDAP)](https://www.powershellgallery.com/packages/RDAP)
[![PowerShell 5.1 and 7](https://img.shields.io/badge/PowerShell-5.1%20%7C%207-0c5a58)](#quick-start)
[![Whois data](https://github.com/P6g9YHK6/rdap-ps/actions/workflows/whois-data.yml/badge.svg)](https://github.com/P6g9YHK6/rdap-ps/actions/workflows/whois-data.yml)
[![License](https://img.shields.io/github/license/P6g9YHK6/rdap-ps)](LICENSE)

_Knock, knock. Whois there? RDAP._

PowerShell module for RDAP lookups, the modern replacement for whois: domains, IP addresses and AS numbers.

**[Try a lookup on the website](https://p6g9yhk6.github.io/rdap-ps/)**

![PowerShell running whois example.com: the domain's name, handle, status, events and nameservers, each as a property of one object](docs/lookup-dark.png)

## Quick start

1. Install it from the [PowerShell Gallery](https://www.powershellgallery.com/packages/RDAP), on Windows PowerShell 5.1 or PowerShell 7 (Windows, Linux, macOS): `Install-Module RDAP -Scope CurrentUser`
2. Look something up: `whois example.com`
3. Read what you need from the answer: `(whois example.com).nameservers.ldhName`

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

![PowerShell printing the events of example.com as a table, then a domain, an IP address and an AS number sent through the pipeline into one table](docs/objects-light.png)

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

![PowerShell looking up nic.it, a TLD without RDAP: the source is whois, the server whois.nic.it, and the record is there as text](docs/fallback-dark.png)

## Good to know

- **The `whois` alias hides the system's whois** on Linux and macOS while the module is loaded. Call that one by its full path (for example `/usr/bin/whois`) or run `Remove-Item Alias:whois`.
- **Port 43 is not encrypted.** Queries go over HTTPS except for TLDs without RDAP and with `-Legacy`. `-NoWhoisFallback` keeps everything on HTTPS.
- **Registries limit how often you can ask.** So does rdap.org. A long list may end in "rate limited" errors: slow down, or ask the registry directly with `-Server`.
- **Dates depend on the PowerShell version.** PowerShell 7 turns them into `DateTime` objects, Windows PowerShell 5.1 leaves them as text.
- **Names and contacts are often missing.** Most registries redact them, over RDAP and whois alike.
- **The website's lookup is a small copy in JavaScript.** A browser can't open port 43, so it goes from RDAP straight to DNS.

## Build

There is nothing to compile: `Import-Module ./RDAP.psd1 -Force` runs the module from a clone. `build.ps1` runs the same checks as CI and installs the pinned Pester and PSScriptAnalyzer versions if they are missing:

```powershell
./build.ps1                      # PSScriptAnalyzer and the offline Pester tests
./build.ps1 -Task Stage, Smoke   # installs a copy as it is published and uses it against local servers
./build.ps1 -Task Live           # real lookups against the registries
```

The offline tests mock every network call, except the whois client tests which talk to a local TCP server. CI runs them and the smoke test on Windows PowerShell 5.1 and on the newest patch of every PowerShell since 6.0 on Windows, and since 7.2 on Linux. The live tests run weekly and check every RDAP server in the override table of `Get-RDAPData`.

`Data/WhoisServers.txt` is rebuilt from the IANA root zone database every month by `tools/Update-WhoisServers.ps1`; the [whois data workflow](.github/workflows/whois-data.yml) opens a pull request when it changed.

The website is in `site/`: `npm ci`, then `npm run site` builds it to `_site/` and `npm run test:site` tests it in headless Chrome. `npm run media` takes the pictures again, from the real module.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request, and [SECURITY.md](SECURITY.md) to report a vulnerability privately. The [code of conduct](CODE_OF_CONDUCT.md) applies everywhere in the project, and [ACCESSIBILITY.md](ACCESSIBILITY.md) says what works on the website and what doesn't yet.

More about RDAP: [ICANN's overview](https://www.icann.org/rdap), [ICANN's reference client](https://github.com/icann/icann-rdap), [SWITCH's RDAP for .ch and .li](https://www.nic.ch/whois/rdap/).

## License

[MPL-2.0](LICENSE). Versions up to 1.0.2 were released under the MIT license.

<p align="center"><i>Knock, knock. Nobody whois anymore.</i></p>
