# Helpers for the fallback used when a TLD has no RDAP service: port 43 whois
# first, then DNS over HTTPS as a last resort

$script:RdapTlds = $null
$script:WhoisServers = @{}

# Built-in TLD to whois server table, so normal use never hits whois.iana.org
foreach ($line in [System.IO.File]::ReadAllLines((Join-Path $PSScriptRoot '../Data/WhoisServers.txt'))) {
    if ($line -and -not $line.StartsWith('#')) {
        $parts = $line.Split(' ')
        $script:WhoisServers[$parts[0]] = $parts[1]
    }
}

function Test-RdapTld {
    param (
        [Parameter(Mandatory = $true)]
        [string]$Tld
    )

    if ($null -eq $script:RdapTlds) {
        try {
            $bootstrap = Invoke-RestMethod -Uri 'https://data.iana.org/rdap/dns.json' -UseBasicParsing -ErrorAction Stop
            $tlds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($service in $bootstrap.services) {
                foreach ($entry in $service[0]) {
                    [void]$tlds.Add($entry)
                }
            }
            $script:RdapTlds = $tlds
        } catch {
            # Without the bootstrap file assume RDAP exists and let rdap.org decide
            Write-Verbose "Could not load the IANA RDAP bootstrap file: $($_.Exception.Message)"
            return $true
        }
    }

    $script:RdapTlds.Contains($Tld)
}

function Invoke-WhoisQuery {
    param (
        [Parameter(Mandatory = $true)]
        [string]$Server,

        [Parameter(Mandatory = $true)]
        [string]$Query,

        [int]$Port = 43,

        [int]$TimeoutMs = 10000,

        [int]$Retries = 2
    )

    for ($attempt = 0; ; $attempt++) {
        $client = [System.Net.Sockets.TcpClient]::new()
        try {
            if (-not $client.ConnectAsync($Server, $Port).Wait($TimeoutMs)) {
                throw [System.TimeoutException]::new("Timed out connecting to $Server.")
            }
            $stream = $client.GetStream()
            $stream.ReadTimeout = $TimeoutMs
            $stream.WriteTimeout = $TimeoutMs

            $bytes = [System.Text.Encoding]::ASCII.GetBytes("$Query`r`n")
            $stream.Write($bytes, 0, $bytes.Length)

            $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::UTF8)
            $text = $reader.ReadToEnd()
            if (-not $text.Trim()) {
                throw [System.IO.IOException]::new("$Server closed the connection without an answer.")
            }
            return $text
        } catch {
            # Busy servers reset connections under load, so wait and try again
            # The socket error sits under the method call and task wrappers
            $socketError = $_.Exception.GetBaseException() -as [System.Net.Sockets.SocketException]
            if (($attempt -ge $Retries) -or ($_.Exception -is [System.TimeoutException]) -or ($socketError -and $socketError.SocketErrorCode -ne 'ConnectionReset')) {
                throw
            }
            Write-Verbose "Whois query to $Server failed, retrying: $($_.Exception.Message)"
            Start-Sleep -Milliseconds (1000 * ($attempt + 1))
        } finally {
            $client.Dispose()
        }
    }
}

function Get-WhoisServer {
    param (
        # A TLD, IP address or AS number, as understood by whois.iana.org
        [Parameter(Mandatory = $true)]
        [string]$Query
    )

    if ($script:WhoisServers.ContainsKey($Query)) {
        return $script:WhoisServers[$Query]
    }

    $server = $null
    try {
        if ((Invoke-WhoisQuery -Server 'whois.iana.org' -Query $Query) -match '(?m)^whois:[ \t]+(\S+)') {
            $server = $Matches[1]
        }
    } catch {
        Write-Verbose "whois.iana.org lookup for '$Query' failed: $($_.Exception.Message)"
    }

    # Community maintained CNAMEs (<tld>.whois-servers.net) cover some TLDs IANA has no entry for
    if (-not $server -and $Query -cmatch '^[a-z0-9-]+$') {
        try {
            # Some of these only alias whois.ripe.net, which has no registry data for the TLD
            $hostName = [System.Net.Dns]::GetHostEntry("$Query.whois-servers.net").HostName
            if ($hostName -notmatch '(^|\.)ripe\.net$') {
                $server = "$Query.whois-servers.net"
            }
        } catch {
            Write-Verbose "No whois server found for '$Query'."
        }
    }

    # Only cache answers for TLDs, IP and AS lookups are one-offs
    if ($Query -cmatch '^[a-z0-9-]+$') {
        $script:WhoisServers[$Query] = $server
    }
    $server
}

function Get-DnsDomainInfo {
    param (
        [Parameter(Mandatory = $true)]
        [string]$Domain
    )

    $resolvers = 'https://cloudflare-dns.com/dns-query', 'https://dns.google/resolve'
    foreach ($resolver in $resolvers) {
        try {
            $answer = Invoke-RestMethod -Uri "$($resolver)?name=$Domain&type=NS" -Headers @{ Accept = 'application/dns-json' } -UseBasicParsing -ErrorAction Stop
        } catch {
            Write-Verbose "DNS over HTTPS query to $resolver failed: $($_.Exception.Message)"
            continue
        }

        # Status 3 is NXDOMAIN: the name does not exist in DNS
        if ($answer.Status -eq 3) {
            return $null
        }
        if ($answer.Status -ne 0) {
            continue
        }

        $nsRecords = @($answer.Answer | Where-Object { $_.type -eq 2 })
        $nameservers = @($nsRecords | ForEach-Object { [pscustomobject]@{ ldhName = $_.data.TrimEnd('.') } })
        return [pscustomobject]@{
            resolver    = $resolver
            nameservers = $nameservers
        }
    }

    throw [System.Net.WebException]::new("No DNS over HTTPS resolver answered for '$Domain'.")
}
