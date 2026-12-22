BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'RDAP.psd1') -Force
}

AfterAll {
    Remove-Module RDAP -ErrorAction SilentlyContinue
}

Describe 'whois whois' {
    BeforeEach {
        Mock Invoke-WebRequest -ModuleName RDAP { [pscustomobject]@{ Content = '{"objectClassName":"domain"}' } }
        Mock Test-RdapTld -ModuleName RDAP { $true }
        Mock Show-WhoisFarewell -ModuleName RDAP {}
    }

    It 'answers <_> with one object and no request' -ForEach 'whois', 'WHOIS', ' whois ' {
        $result = Get-RDAPData $_
        @($result).Count | Should -Be 1
        $result.name | Should -Be 'WHOIS'
        $result.status | Should -Be 'retired'
        $result.events[0].eventDate.Year | Should -Be 1982
        $result.survivedBy | Should -BeLike 'RDAP*'
        Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 0 -Exactly
    }

    It 'plays nothing in a script' {
        Get-RDAPData whois | Out-Null
        Should -Invoke Show-WhoisFarewell -ModuleName RDAP -Times 0 -Exactly
    }

    It 'plays for someone at a console' {
        Mock Test-FarewellAudience -ModuleName RDAP { $true }
        (Get-RDAPData whois).name | Should -Be 'WHOIS'
        Should -Invoke Show-WhoisFarewell -ModuleName RDAP -Times 1 -Exactly
    }

    It 'still looks up <_>' -ForEach 'whois.com', 'nic.whois' {
        (Get-RDAPData $_).objectClassName | Should -Be 'domain'
        Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 1 -Exactly
    }

    It 'still looks up whois when a server is given' {
        (Get-RDAPData whois -Server https://rdap.example).objectClassName | Should -Be 'domain'
        Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 1 -Exactly
    }

    It 'has frames of one height that fit the smallest console it plays in' {
        $frames = & (Get-Module RDAP) { Get-FarewellFrame }
        $frames.Count | Should -BeGreaterThan 4
        @($frames | ForEach-Object { $_.Lines.Count } | Select-Object -Unique) | Should -Be 12
        ($frames.Lines | Measure-Object -Property Length -Maximum).Maximum | Should -BeLessOrEqual 43
        ($frames | Measure-Object -Property Milliseconds -Sum).Sum | Should -BeLessThan 6000
    }
}
