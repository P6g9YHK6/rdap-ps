# Security policy

## Supported versions

Only the latest release on the PowerShell Gallery gets fixes. Update before reporting (`Update-Module RDAP`).

## Reporting a vulnerability

Please don't open a public issue. Use **Report a vulnerability** on the [Security tab](https://github.com/P6g9YHK6/rdap-ps/security/advisories/new) instead, so it stays private until a fix is out.

Include the module version, the PowerShell version and OS, and the query that triggers it. I'll reply within a few days.

## Scope

Things that matter most:

- A registry or whois answer that makes the module run code, write files or send the query somewhere unexpected
- The whois client: a malicious server hanging or flooding it, or a crafted referral sending it to another host
- Queries sent over plain text when HTTPS was available

Out of scope: what registries publish in their answers, and bugs in rdap.org or the registries (report those to them).
