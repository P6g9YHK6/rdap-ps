# Real lookups against registries, run on a schedule in CI to catch upstream changes
BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'RDAP.psd1') -Force

    # rdap.org and the registries have short outages of their own: only a lookup
    # that keeps failing means something changed
    function Invoke-WithRetry {
        param ([scriptblock]$Lookup, [int]$Attempts = 3, [int]$DelaySeconds = 20)
        for ($attempt = 1; ; $attempt++) {
            try {
                return & $Lookup
            } catch {
                if ($attempt -ge $Attempts) { throw }
                Write-Warning "Attempt $attempt failed, trying again in $DelaySeconds s: $_"
                Start-Sleep -Seconds $DelaySeconds
            }
        }
    }
}

AfterAll {
    Remove-Module RDAP -ErrorAction SilentlyContinue
}

Describe 'Live lookups' -Tag 'Live' {
    It 'finds a .com domain over RDAP' {
        $result = Invoke-WithRetry { Get-RDAPData example.com -ErrorAction Stop }
        $result.objectClassName | Should -Be 'domain'
        $result.ldhName | Should -Be 'EXAMPLE.COM'
        $result.nameservers | Should -Not -BeNullOrEmpty
    }

    It 'finds an IPv4 address over RDAP' {
        $result = Invoke-WithRetry { Get-RDAPData 1.1.1.1 -ErrorAction Stop }
        $result.objectClassName | Should -Be 'ip network'
        $result.startAddress | Should -Not -BeNullOrEmpty
    }

    It 'finds an IPv6 range over RDAP' {
        (Invoke-WithRetry { Get-RDAPData 2606:4700::/32 -ErrorAction Stop }).objectClassName | Should -Be 'ip network'
    }

    It 'finds an AS number over RDAP' {
        $result = Invoke-WithRetry { Get-RDAPData AS13335 -ErrorAction Stop }
        $result.objectClassName | Should -Be 'autnum'
        $result.startAutnum | Should -Be 13335
    }

    # Every TLD in the override table of Get-RDAPData, so a moved server shows up here
    It 'finds a <_> domain on its registry RDAP server' -ForEach 'ch', 'li', 'de', 'us', 'af', 'aw' {
        $name = "nic.$_"
        (Invoke-WithRetry { Get-RDAPData $name -ErrorAction Stop }).objectClassName | Should -Be 'domain'
    }

    It 'reports a domain that does not exist' {
        # Anything but "not found" is an outage, so ask again
        $category = Invoke-WithRetry {
            try {
                Get-RDAPData 'this-domain-does-not-exist-rdap-ps-test.com' -ErrorAction Stop | Out-Null
            } catch {
                if ($_.CategoryInfo.Category -ne 'ObjectNotFound') { throw }
                $_.CategoryInfo.Category
            }
        }
        $category | Should -Be 'ObjectNotFound'
    }

    It 'falls back to whois for a TLD without RDAP' {
        $result = Invoke-WithRetry { Get-RDAPData nic.it -ErrorAction Stop }
        $result.source | Should -BeIn 'whois', 'dns'
    }

    It 'looks up <_> with -Legacy' -ForEach 'example.com', '8.8.8.8', 'AS15169' {
        $query = $_
        $result = Invoke-WithRetry { Get-RDAPData $query -Legacy -ErrorAction Stop }
        $result.source | Should -Be 'whois'
        $result.whois | Should -Not -BeNullOrEmpty
    }

    It 'reads the IANA bootstrap file' {
        # Without the file every TLD counts as having RDAP, so ask about .it first
        Invoke-WithRetry {
            & (Get-Module RDAP) { $script:RdapTlds = $null; if (Test-RdapTld -Tld 'it') { throw 'The bootstrap file did not load' } }
        }
        & (Get-Module RDAP) { Test-RdapTld -Tld 'com' } | Should -BeTrue
        & (Get-Module RDAP) { Test-RdapTld -Tld 'it' } | Should -BeFalse
    }

    It 'resolves a domain over DNS over HTTPS' {
        $result = Invoke-WithRetry { & (Get-Module RDAP) { Get-DnsDomainInfo -Domain 'example.com' } }
        $result.nameservers | Should -Not -BeNullOrEmpty
    }
}
