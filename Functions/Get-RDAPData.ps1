function Get-RDAPData {
    <#
    .SYNOPSIS
    Queries RDAP (the successor of whois) for a domain, IP address or AS number.

    .DESCRIPTION
    Sends the query to the rdap.org bootstrap service, which redirects to the
    authoritative RDAP server for the registry. The type is detected from the
    query unless -Type is given.

    .PARAMETER Query
    Domain name, IPv4/IPv6 address or CIDR range, or AS number (13335 or AS13335).

    .PARAMETER Type
    Force the query type instead of detecting it: domain, ip or autnum.

    .PARAMETER Server
    Base URL of the RDAP service to query. Defaults to https://rdap.org, except
    for .ch and .li domains which rdap.org cannot route and go to rdap.nic.ch.

    .EXAMPLE
    Get-RDAPData example.com

    .EXAMPLE
    whois 1.1.1.1

    .EXAMPLE
    'AS13335', '2606:4700::/32' | rdap
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param (
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Query,

        [Parameter()]
        [ValidateSet('domain', 'ip', 'autnum')]
        [string]$Type,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$Server = 'https://rdap.org'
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
        }
    }

    process {
        foreach ($item in $Query) {
            $value = $item.Trim()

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
                $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                    [System.ArgumentException]::new($_.Exception.Message),
                    'InvalidQuery',
                    [System.Management.Automation.ErrorCategory]::InvalidArgument,
                    $item))
                continue
            }

            $baseUrl = $Server
            if (-not $PSBoundParameters.ContainsKey('Server') -and $queryType -eq 'domain') {
                $tld = ($value -split '\.')[-1].ToLowerInvariant()
                if ($tldServers.ContainsKey($tld)) {
                    $baseUrl = $tldServers[$tld]
                }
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
                $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new("No RDAP data returned for '$item'."),
                    'EmptyResponse',
                    [System.Management.Automation.ErrorCategory]::InvalidResult,
                    $item))
                continue
            }

            $content | ConvertFrom-Json
        }
    }
}
