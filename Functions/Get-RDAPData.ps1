function Get-RDAPData {
    <#
    .SYNOPSIS
    Queries RDAP (the successor of whois) for a domain, IP address or AS number.

    .DESCRIPTION
    Sends the query to the rdap.org bootstrap service, which redirects to the
    authoritative RDAP server for the registry. The type is detected from the
    query unless -Type is given.

    Domains under a TLD without any RDAP service fall back to classic whois on
    port 43, using a built-in table of whois servers taken from IANA. Those
    results have source 'whois' and the raw text in their whois property. When
    the registry has no reachable whois either, the domain is checked in DNS
    over HTTPS (Cloudflare, then Google) and the nameservers are returned with
    source 'dns'. -Legacy skips RDAP and uses this chain for every query.

    .PARAMETER Query
    Domain name, IPv4/IPv6 address or CIDR range, or AS number (13335 or AS13335).

    .PARAMETER Type
    Force the query type instead of detecting it: domain, ip or autnum.

    .PARAMETER Server
    Base URL of the RDAP service to query. Defaults to https://rdap.org, except
    for a few TLDs that run RDAP but are missing from the IANA bootstrap file
    (.ch, .li, .de, .us, .af, .aw), which go straight to their registry.
    Giving -Server also disables the whois fallback.

    .PARAMETER NoWhoisFallback
    Only use RDAP, never fall back to whois or DNS.

    .PARAMETER Legacy
    Skip RDAP and only use classic port 43 whois, for domains, IPs and AS
    numbers. IP and AS lookups find the right regional registry through
    whois.iana.org.

    .EXAMPLE
    Get-RDAPData example.com

    .EXAMPLE
    whois 1.1.1.1

    .EXAMPLE
    'AS13335', '2606:4700::/32' | rdap

    .EXAMPLE
    whois example.com -Legacy
    #>
    [CmdletBinding(DefaultParameterSetName = 'RDAP')]
    [OutputType([pscustomobject])]
    param (
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Query,

        [Parameter()]
        [ValidateSet('domain', 'ip', 'autnum')]
        [string]$Type,

        [Parameter(ParameterSetName = 'RDAP')]
        [ValidateNotNullOrEmpty()]
        [string]$Server = 'https://rdap.org',

        [Parameter(ParameterSetName = 'RDAP')]
        [switch]$NoWhoisFallback,

        [Parameter(Mandatory = $true, ParameterSetName = 'Legacy')]
        [switch]$Legacy
    )

    begin {
        # Windows PowerShell 5.1 does not enable TLS 1.2 by default
        if ($PSVersionTable.PSEdition -ne 'Core') {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        }
        $idn = [System.Globalization.IdnMapping]::new()

        # TLDs missing from the IANA bootstrap file that rdap.org relies on
        $tldServers = @{
            ch = 'https://rdap.nic.ch'
            li = 'https://rdap.nic.ch'
            de = 'https://rdap.denic.de'
            us = 'https://rdap.nic.us'
            af = 'https://rdap.nic.af'
            aw = 'https://rdap.nic.aw'
        }
    }

    process {
        foreach ($item in $Query) {
            $value = $item.Trim()

            # Not a TLD, so no real lookup is lost
            if ($value -eq 'whois' -and -not ($Type -or $Legacy -or $NoWhoisFallback -or $PSBoundParameters.ContainsKey('Server'))) {
                if (Test-FarewellAudience -Invocation $MyInvocation) { Show-WhoisFarewell }
                Get-WhoisObituary
                continue
            }

            $queryType = $Type
            if (-not $queryType) {
                if ($value -match '^(?i:AS)?\d+$') {
                    $queryType = 'autnum'
                } elseif ($value -match '^[\d.]+(/\d{1,2})?$' -or $value -match '^[0-9a-fA-F:.]*:[0-9a-fA-F:.]*(/\d{1,3})?$') {
                    $queryType = 'ip'
                } else {
                    $queryType = 'domain'
                }
            }

            try {
                switch ($queryType) {
                    'autnum' {
                        $value = $value -replace '^(?i:AS)', ''
                        if ($value -notmatch '^\d+$') {
                            throw "'$item' is not a valid AS number."
                        }
                    }
                    'ip' {
                        $address = ($value -split '/')[0]
                        $parsed = $null
                        if (-not [System.Net.IPAddress]::TryParse($address, [ref]$parsed)) {
                            throw "'$item' is not a valid IP address or CIDR range."
                        }
                    }
                    'domain' {
                        # Registries expect internationalized names in punycode
                        $value = $idn.GetAscii($value.TrimEnd('.'))
                    }
                }
            } catch {
                $record = [System.Management.Automation.ErrorRecord]::new(
                    [System.ArgumentException]::new($_.Exception.Message),
                    'InvalidQuery',
                    [System.Management.Automation.ErrorCategory]::InvalidArgument,
                    $item)
                $PSCmdlet.WriteError($record)
                continue
            }

            $useWhois = $Legacy.IsPresent
            $baseUrl = $Server
            if (-not $useWhois -and -not $PSBoundParameters.ContainsKey('Server') -and $queryType -eq 'domain') {
                $tld = ($value -split '\.')[-1].ToLowerInvariant()
                if ($tldServers.ContainsKey($tld)) {
                    $baseUrl = $tldServers[$tld]
                } elseif (-not $NoWhoisFallback -and -not (Test-RdapTld -Tld $tld)) {
                    $useWhois = $true
                }
            }

            if ($useWhois) {
                switch ($queryType) {
                    'domain' { $ianaQuery = ($value -split '\.')[-1].ToLowerInvariant(); $whoisQuery = $value }
                    'ip' { $ianaQuery = ($value -split '/')[0]; $whoisQuery = $value }
                    'autnum' { $ianaQuery = "AS$value"; $whoisQuery = "AS$value" }
                }

                try {
                    $whoisServer = Get-WhoisServer -Query $ianaQuery
                    if (-not $whoisServer) {
                        throw "No whois server is known for '$ianaQuery'."
                    }
                    Write-Verbose "Querying whois at $whoisServer"
                    if ($whoisServer -eq 'whois.jprs.jp') {
                        # JPRS answers in Japanese unless asked for English
                        $whoisQuery = "$whoisQuery/e"
                    }
                    $text = Invoke-WhoisQuery -Server $whoisServer -Query $whoisQuery
                } catch {
                    $whoisError = $_.Exception.GetBaseException().Message
                    if ($queryType -ne 'domain') {
                        $record = [System.Management.Automation.ErrorRecord]::new(
                            $_.Exception,
                            'WhoisFailed',
                            [System.Management.Automation.ErrorCategory]::ConnectionError,
                            $item)
                        $record.ErrorDetails = "Whois lookup for '$item' failed: $whoisError"
                        $PSCmdlet.WriteError($record)
                        continue
                    }

                    # Registry has no reachable whois, at least tell whether the domain exists
                    Write-Verbose "Whois failed ($whoisError), falling back to DNS"
                    try {
                        $dns = Get-DnsDomainInfo -Domain $value
                    } catch {
                        $record = [System.Management.Automation.ErrorRecord]::new(
                            $_.Exception,
                            'LookupFailed',
                            [System.Management.Automation.ErrorCategory]::ConnectionError,
                            $item)
                        $record.ErrorDetails = "Whois lookup for '$item' failed ($whoisError) and so did the DNS fallback: $($_.Exception.Message)"
                        $PSCmdlet.WriteError($record)
                        continue
                    }

                    if (-not $dns) {
                        $record = [System.Management.Automation.ErrorRecord]::new(
                            [System.Management.Automation.ItemNotFoundException]::new("'$item' does not exist in DNS (whois unavailable: $whoisError)."),
                            'DnsNotFound',
                            [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                            $item)
                        $PSCmdlet.WriteError($record)
                        continue
                    }

                    [pscustomobject]@{
                        objectClassName = 'domain'
                        ldhName         = $value
                        source          = 'dns'
                        nameservers     = $dns.nameservers
                        resolver        = $dns.resolver
                        remarks         = "No RDAP or reachable whois for this TLD ($whoisError). Only DNS data is available."
                    }
                    continue
                }

                if ($text -match '(?im)^\W*(no match|not found|nothing found|no entries found|no data found|no object found|status:\s*(free|available))|\bnot found\.?\s*$') {
                    $record = [System.Management.Automation.ErrorRecord]::new(
                        [System.Management.Automation.ItemNotFoundException]::new("No whois record found for '$item' at $whoisServer."),
                        'WhoisNotFound',
                        [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                        $item)
                    $PSCmdlet.WriteError($record)
                    continue
                }

                $result = [ordered]@{
                    objectClassName = @{ domain = 'domain'; ip = 'ip network'; autnum = 'autnum' }[$queryType]
                    source          = 'whois'
                    port43          = $whoisServer
                    whois           = $text.Trim()
                }
                if ($queryType -eq 'domain') {
                    $result.Insert(1, 'ldhName', $value)
                } else {
                    $result.Insert(1, 'handle', $whoisQuery)
                }
                [pscustomobject]$result
                continue
            }

            $url = '{0}/{1}/{2}' -f $baseUrl.TrimEnd('/'), $queryType, $value
            Write-Verbose "GET $url"

            try {
                $response = Invoke-WebRequest -Uri $url -Method Get -UseBasicParsing -ErrorAction Stop -Headers @{
                    Accept = 'application/rdap+json, application/json'
                }
            } catch {
                $err = $_
                $status = $null
                if ($err.Exception.Response) {
                    $status = [int]$err.Exception.Response.StatusCode
                }

                switch ($status) {
                    404 {
                        $message = "No RDAP record found for '$item'."
                        $category = [System.Management.Automation.ErrorCategory]::ObjectNotFound
                    }
                    429 {
                        $message = "RDAP server rate limited the query for '$item', try again later."
                        $category = [System.Management.Automation.ErrorCategory]::LimitsExceeded
                    }
                    { $_ -in 400, 422 } {
                        $message = "RDAP server rejected '$item' as an invalid $queryType query."
                        $category = [System.Management.Automation.ErrorCategory]::InvalidArgument
                    }
                    $null {
                        $message = "Could not reach the RDAP server for '$item': $($err.Exception.Message)"
                        $category = [System.Management.Automation.ErrorCategory]::ConnectionError
                    }
                    default {
                        $message = "RDAP query for '$item' failed with HTTP $status."
                        $category = [System.Management.Automation.ErrorCategory]::InvalidResult
                    }
                }

                $record = [System.Management.Automation.ErrorRecord]::new($err.Exception, 'RDAPRequestFailed', $category, $item)
                $record.ErrorDetails = $message
                $PSCmdlet.WriteError($record)
                continue
            }

            $content = $response.Content
            if ($content -is [byte[]]) {
                $content = [System.Text.Encoding]::UTF8.GetString($content)
            }

            if (-not $content) {
                $record = [System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new("No RDAP data returned for '$item'."),
                    'EmptyResponse',
                    [System.Management.Automation.ErrorCategory]::InvalidResult,
                    $item)
                $PSCmdlet.WriteError($record)
                continue
            }

            $content | ConvertFrom-Json
        }
    }
}
