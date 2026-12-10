# Real lookups against registries, run on a schedule in CI to catch upstream changes
BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'RDAP.psd1') -Force
}

AfterAll {
    Remove-Module RDAP -ErrorAction SilentlyContinue
}

Describe 'Live lookups' -Tag 'Live' {
    It 'finds a .com domain over RDAP' {
        $result = Get-RDAPData example.com -ErrorAction Stop
        $result.objectClassName | Should -Be 'domain'
        $result.ldhName | Should -Be 'EXAMPLE.COM'
        $result.nameservers | Should -Not -BeNullOrEmpty
    }

    It 'finds an IPv4 address over RDAP' {
        $result = Get-RDAPData 1.1.1.1 -ErrorAction Stop
        $result.objectClassName | Should -Be 'ip network'
        $result.startAddress | Should -Not -BeNullOrEmpty
    }

    It 'finds an IPv6 range over RDAP' {
        (Get-RDAPData 2606:4700::/32 -ErrorAction Stop).objectClassName | Should -Be 'ip network'
    }

    It 'finds an AS number over RDAP' {
        $result = Get-RDAPData AS13335 -ErrorAction Stop
        $result.objectClassName | Should -Be 'autnum'
        $result.startAutnum | Should -Be 13335
    }

    # Every TLD in the override table of Get-RDAPData, so a moved server shows up here
    It 'finds a <_> domain on its registry RDAP server' -ForEach 'ch', 'li', 'de', 'us', 'af', 'aw' {
        (Get-RDAPData "nic.$_" -ErrorAction Stop).objectClassName | Should -Be 'domain'
    }

    It 'reports a domain that does not exist' {
        Get-RDAPData 'this-domain-does-not-exist-rdap-ps-test.com' -ErrorAction SilentlyContinue -ErrorVariable err | Should -BeNullOrEmpty
        $err | Should -Not -BeNullOrEmpty
    }

    It 'falls back to whois for a TLD without RDAP' {
        $result = Get-RDAPData nic.it -ErrorAction Stop
        $result.source | Should -BeIn 'whois', 'dns'
    }

    It 'looks up <_> with -Legacy' -ForEach 'example.com', '8.8.8.8', 'AS15169' {
        $result = Get-RDAPData $_ -Legacy -ErrorAction Stop
        $result.source | Should -Be 'whois'
        $result.whois | Should -Not -BeNullOrEmpty
    }

    It 'reads the IANA bootstrap file' {
        & (Get-Module RDAP) { $script:RdapTlds = $null; Test-RdapTld -Tld 'com' } | Should -BeTrue
        & (Get-Module RDAP) { Test-RdapTld -Tld 'it' } | Should -BeFalse
    }

    It 'resolves a domain over DNS over HTTPS' {
        $result = & (Get-Module RDAP) { Get-DnsDomainInfo -Domain 'example.com' }
        $result.nameservers | Should -Not -BeNullOrEmpty
    }
}
