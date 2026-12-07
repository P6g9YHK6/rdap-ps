<p align="center"><img src="logo.png" width="128" alt="rdap-ps logo"></p>

# rdap-ps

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

The result is the raw RDAP response as a PowerShell object, so everything in it can be read directly:

```powershell
(rdap example.com).events
(rdap example.com).nameservers.ldhName
```

## How it works

Queries go to https://rdap.org, which redirects to the authoritative server listed in the IANA bootstrap files (https://data.iana.org/rdap/). Some ccTLDs are not in those files; .ch and .li are sent straight to https://rdap.nic.ch. Internationalized domain names are converted to punycode before the request.

Failed lookups produce normal PowerShell errors (not found, rate limited, invalid query, connection error), so `-ErrorAction` and `try`/`catch` work as expected.

Note: on Linux and macOS the `whois` alias takes priority over the system whois command while the module is loaded. Call it by full path (for example `/usr/bin/whois`) or run `Remove-Item Alias:whois` if you need the original.

## Links

- RDAP overview from ICANN: https://www.icann.org/rdap
- ICANN reference client: https://github.com/icann/icann-rdap
- SWITCH RDAP for .ch and .li: https://www.nic.ch/whois/rdap/

## License

MIT, see [LICENSE](LICENSE).
