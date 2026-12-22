<#
.SYNOPSIS
    Smoke test: installs a staged copy of the module and uses it like a person does.

.DESCRIPTION
    Copies the module to a new folder on PSModulePath, imports it by name and runs
    the commands from the README against RDAP and whois servers started here, so no
    registry has to be up. One line per check, "ok" or "FAIL". Works in every
    version the module supports. Run it with ./build.ps1 -Task Stage, Smoke
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPositionalParameters', '', Justification = 'A check reads as one sentence')]
[CmdletBinding()]
param (
    [Parameter(Mandatory = $true)]
    [string]$Path
)

$ErrorActionPreference = 'Stop'
$script:failures = 0

function Test-That {
    param ([string]$What, [scriptblock]$Check, $Expected)
    try { $got = & $Check } catch { $got = "error: $_" }
    if ("$got" -ceq "$Expected") {
        "ok   $What"
    } else {
        "FAIL ${What}: got $got"
        $script:failures++
    }
}

# Answers HTTP requests for RDAP, and anything else as a whois query
$server = {
    param ($Listener, $Answers)
    while (-not $Answers.stop) {
        # Not a blocking accept: before PowerShell 7.1 stopping the listener doesn't end one
        if (-not $Listener.Pending()) {
            Start-Sleep -Milliseconds 10
            continue
        }
        $client = $Listener.AcceptTcpClient()
        try {
            $stream = $client.GetStream()
            $stream.ReadTimeout = 5000
            $reader = [System.IO.StreamReader]::new($stream)
            $line = $reader.ReadLine()
            if ($line -match '^GET (\S+) HTTP') {
                $target = $Matches[1]
                while ($reader.ReadLine()) { continue }
                $body = $Answers[$target]
                $status = '200 OK'
                if ($target -eq '/domain/busy.example') { $status = '429 Too Many Requests' }
                elseif (-not $body) { $status = '404 Not Found' }
                $length = [System.Text.Encoding]::UTF8.GetByteCount("$body")
                $text = "HTTP/1.1 $status`r`nContent-Type: application/rdap+json`r`nContent-Length: $length`r`nConnection: close`r`n`r`n$body"
            } else {
                $text = "Domain: $line`r`nStatus: ok`r`n"
            }
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
            $stream.Write($bytes, 0, $bytes.Length)
        } catch {
            continue
        } finally {
            $client.Dispose()
        }
    }
}
$answers = @{
    '/domain/shop.example' = '{"objectClassName":"domain","ldhName":"SHOP.EXAMPLE","status":["active"],"nameservers":[{"ldhName":"NS1.SHOP.EXAMPLE"},{"ldhName":"NS2.SHOP.EXAMPLE"}]}'
    '/ip/192.0.2.0/24'     = '{"objectClassName":"ip network","handle":"NET-192-0-2-0-1","name":"TEST-NET-1"}'
    '/autnum/64496'        = '{"objectClassName":"autnum","handle":"AS64496","startAutnum":64496}'
}
# read by the server while the test runs, to know when to stop
$answers = [hashtable]::Synchronized($answers)

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
$modules = Join-Path ([System.IO.Path]::GetTempPath()) ('rdap-smoke-' + [guid]::NewGuid().ToString('N'))
$modulePath = $env:PSModulePath
$worker = [powershell]::Create()
try {
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    [void]$worker.AddScript($server.ToString()).AddArgument($listener).AddArgument($answers).BeginInvoke()

    $version = (Import-PowerShellDataFile (Join-Path $Path 'RDAP.psd1')).ModuleVersion
    $target = Join-Path $modules "RDAP/$version"
    New-Item $target -ItemType Directory -Force | Out-Null
    Copy-Item (Join-Path $Path '*') -Destination $target -Recurse
    $env:PSModulePath = $modules + [System.IO.Path]::PathSeparator + $modulePath

    Import-Module RDAP -RequiredVersion $version
    $url = "http://127.0.0.1:$port"
    $rdap = @{ Server = $url }

    Test-That 'the installed copy is the one that loads' { (Get-Module RDAP).ModuleBase -eq (Resolve-Path $target).Path } $true
    Test-That 'a domain comes back as an object' { (whois shop.example @rdap).ldhName } 'SHOP.EXAMPLE'
    Test-That 'its nameservers can be read directly' { (rdap shop.example @rdap).nameservers.ldhName -join ' ' } 'NS1.SHOP.EXAMPLE NS2.SHOP.EXAMPLE'
    Test-That 'an IP range is recognized' { (rdap 192.0.2.0/24 @rdap).name } 'TEST-NET-1'
    Test-That 'an AS number is recognized' { (rdap AS64496 @rdap).startAutnum } '64496'
    Test-That 'several queries go through the pipeline' { @('shop.example', 'AS64496' | rdap @rdap).Count } '2'
    Test-That 'a missing domain is a normal "not found" error' {
        try { whois missing.example @rdap -ErrorAction Stop } catch { $_.CategoryInfo.Category }
    } 'ObjectNotFound'
    Test-That 'a rate limit is reported as one' {
        try { whois busy.example @rdap -ErrorAction Stop } catch { $_.CategoryInfo.Category }
    } 'LimitsExceeded'
    Test-That 'an unreachable server is a connection error' {
        try { whois shop.example -Server 'http://127.0.0.1:1' -ErrorAction Stop } catch { $_.CategoryInfo.Category }
    } 'ConnectionError'

    # The real whois path, pointed at the server above instead of a registry
    & (Get-Module RDAP) {
        param ($whoisPort)
        $script:RdapTlds = [System.Collections.Generic.HashSet[string]]::new()
        $script:WhoisServers['example'] = '127.0.0.1'
        $script:PSDefaultParameterValues = @{ 'Invoke-WhoisQuery:Port' = $whoisPort }
    } $port
    Test-That 'a TLD without RDAP falls back to whois' { (whois shop.example).source } 'whois'
    Test-That 'the fallback keeps the whole answer' { (whois shop.example).whois -replace '\s+', ' ' } 'Domain: shop.example Status: ok'
    Test-That '-Legacy goes straight to whois' { (whois shop.example -Legacy).port43 } '127.0.0.1'
    Test-That 'the shipped whois table is there' { & (Get-Module RDAP) { $script:WhoisServers['it'] } } 'whois.nic.it'
    Test-That 'whois whois answers' { (whois whois).name } 'WHOIS'
    $done = $true
} catch {
    "FAIL the test did not reach its end: $_"
} finally {
    $env:PSModulePath = $modulePath
    Remove-Module RDAP -ErrorAction SilentlyContinue
    $answers.stop = $true
    $worker.Dispose()
    $listener.Stop()
    if (Test-Path $modules) { Remove-Item $modules -Recurse -Force }
}

if ($script:failures -or -not $done) {
    "$script:failures failed"
    exit 1
}
'all passed'
