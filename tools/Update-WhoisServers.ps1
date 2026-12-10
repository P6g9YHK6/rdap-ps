<#
.SYNOPSIS
    Rebuilds Data/WhoisServers.txt from the IANA root zone database.

.DESCRIPTION
    Asks whois.iana.org for the whois server of every TLD in IANA's TLD list and
    writes the ones that have one, plus the overrides below for TLDs where IANA
    lists no server or a broken one. Run by the whois-data workflow every month,
    which opens a pull request when the table changed. Needs PowerShell 7.
#>
[CmdletBinding()]
param (
    [string]$Path = (Join-Path $PSScriptRoot '../Data/WhoisServers.txt'),
    # whois.iana.org resets connections from busy cloud IPs such as GitHub's runners
    [int]$ThrottleLimit = 2
)

$ErrorActionPreference = 'Stop'

# Working servers IANA does not list (cd, ga, kw, sl, za) or lists broken (sb, ws).
# Checked 2026-12-10; re-check them before adding one.
$overrides = [ordered]@{
    cd = 'whois.nic.cd'
    ga = 'whois.nic.ga'
    kw = 'whois.nic.kw'
    sb = 'whois.nic.sb'
    sl = 'whois.nic.sl'
    ws = 'whois.worldsite.ws'
    za = 'whois.nic.za'
}

$tlds = (Invoke-RestMethod -Uri 'https://data.iana.org/TLD/tlds-alpha-by-domain.txt') -split "`n" |
    Where-Object { $_ -and -not $_.StartsWith('#') } |
    ForEach-Object { $_.Trim().ToLowerInvariant() }
Write-Verbose "$($tlds.Count) TLDs in the IANA list"

$results = $tlds | ForEach-Object -ThrottleLimit $ThrottleLimit -Parallel {
    $tld = $_
    $server = $null
    foreach ($attempt in 1..6) {
        try {
            $client = [System.Net.Sockets.TcpClient]::new('whois.iana.org', 43)
            $stream = $client.GetStream()
            $stream.ReadTimeout = 15000
            $request = [System.Text.Encoding]::ASCII.GetBytes("$tld`r`n")
            $stream.Write($request, 0, $request.Length)
            $text = [System.IO.StreamReader]::new($stream).ReadToEnd()
            $client.Dispose()
            # [ \t] and not \s: an empty "whois:" line must not match the next line
            if ($text -match '(?m)^whois:[ \t]+(\S+)') { $server = $Matches[1].ToLowerInvariant() }
            break
        } catch {
            if ($attempt -eq 6) { throw "whois.iana.org failed for '$tld': $($_.Exception.Message)" }
            Start-Sleep -Seconds ([Math]::Min(30, [Math]::Pow(2, $attempt)))
        }
    }
    [pscustomobject]@{ Tld = $tld; Server = $server }
}

$table = @{}
foreach ($result in $results) {
    if ($result.Server) { $table[$result.Tld] = $result.Server }
}
foreach ($tld in $overrides.Keys) { $table[$tld] = $overrides[$tld] }

# A broken IANA answer should not wipe the table
if ($table.Count -lt 700) { throw "Only $($table.Count) whois servers found, not writing $Path" }

$keys = [string[]]$table.Keys
[Array]::Sort($keys, [StringComparer]::Ordinal)
$lines = @(
    '# Whois server per TLD, from the IANA root zone database plus working servers IANA does not list'
    '# Format: <tld> <server>. TLDs missing here are looked up live through whois.iana.org'
) + ($keys | ForEach-Object { "$_ $($table[$_])" })

[System.IO.File]::WriteAllText((Resolve-Path $Path), (($lines -join "`n") + "`n"))
Write-Output "$($table.Count) whois servers written to $Path"
