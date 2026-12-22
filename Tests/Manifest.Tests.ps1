[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Variables are shared between Pester blocks')]
param()

BeforeAll {
    $root = Split-Path $PSScriptRoot -Parent
    $manifestPath = Join-Path $root 'RDAP.psd1'
    $manifest = Test-ModuleManifest -Path $manifestPath -ErrorAction Stop
    Import-Module $manifestPath -Force
}

AfterAll {
    Remove-Module RDAP -ErrorAction SilentlyContinue
}

Describe 'Module manifest' {
    It 'is valid' {
        $manifest | Should -Not -BeNullOrEmpty
        $manifest.Name | Should -Be 'RDAP'
    }

    It 'has a three part version' {
        $manifest.Version.ToString() | Should -Match '^\d+\.\d+\.\d+$'
    }

    It 'supports Windows PowerShell 5.1 and PowerShell 7' {
        $manifest.PowerShellVersion | Should -Be ([version]'5.1')
        $manifest.CompatiblePSEditions | Should -Be @('Desktop', 'Core')
    }

    It 'points to files that exist' {
        Join-Path $root $manifest.RootModule | Should -Exist
        Join-Path $root 'LICENSE' | Should -Exist
        Join-Path $root 'logo.png' | Should -Exist
    }

    It 'has gallery metadata' {
        $data = $manifest.PrivateData.PSData
        $data.ProjectUri | Should -Be 'https://github.com/P6g9YHK6/rdap-ps'
        $data.LicenseUri | Should -Not -BeNullOrEmpty
        $manifest.Copyright | Should -BeLike '*MPL-2.0*'
        Get-Content (Join-Path $root 'LICENSE') -TotalCount 1 | Should -Be 'Mozilla Public License Version 2.0'
        $data.IconUri | Should -Not -BeNullOrEmpty
        $data.ReleaseNotes | Should -Not -BeNullOrEmpty
        $data.Tags | Should -Contain 'RDAP'
    }

    It 'has the same description as the README and the website' {
        $text = [regex]::Escape($manifest.Description)
        Join-Path $root 'README.md' | Should -FileContentMatch "^$text$"
        Join-Path $root 'site/index.html' | Should -FileContentMatch "content=""$text"
    }
}

Describe 'Module exports' {
    It 'exports only Get-RDAPData' {
        $commands = Get-Command -Module RDAP -CommandType Function
        @($commands.Name) | Should -Be @('Get-RDAPData')
    }

    It 'exports the <_> alias for Get-RDAPData' -ForEach 'whois', 'rdap' {
        $alias = Get-Alias -Name $_ -ErrorAction Stop
        $alias.ResolvedCommandName | Should -Be 'Get-RDAPData'
        $alias.ModuleName | Should -Be 'RDAP'
    }

    It 'matches the manifest export lists' {
        @($manifest.ExportedFunctions.Keys) | Should -Be @('Get-RDAPData')
        @($manifest.ExportedAliases.Keys | Sort-Object) | Should -Be @('rdap', 'whois')
    }

    It 'keeps the private helpers private' -ForEach 'Test-RdapTld', 'Invoke-WhoisQuery', 'Get-WhoisServer', 'Get-DnsDomainInfo', 'Get-WhoisObituary', 'Get-FarewellFrame', 'Test-FarewellAudience', 'Show-WhoisFarewell' {
        Get-Command -Name $_ -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        & (Get-Module RDAP) { param($name) Get-Command -Name $name } $_ | Should -Not -BeNullOrEmpty
    }
}

Describe 'Comment based help' {
    BeforeAll {
        $help = Get-Help Get-RDAPData -Full
    }

    It 'has a synopsis and description' {
        $help.Synopsis | Should -Not -BeNullOrEmpty
        $help.Synopsis | Should -Not -Match '^\s*Get-RDAPData'
        $help.Description.Text | Should -Not -BeNullOrEmpty
    }

    It 'has examples' {
        @($help.Examples.Example).Count | Should -BeGreaterOrEqual 3
    }

    It 'documents the <_> parameter' -ForEach 'Query', 'Type', 'Server', 'NoWhoisFallback', 'Legacy' {
        $parameter = $help.Parameters.Parameter | Where-Object Name -EQ $_
        $parameter.Description.Text | Should -Not -BeNullOrEmpty
    }
}

Describe 'Whois server table' {
    BeforeAll {
        $lines = Get-Content (Join-Path $root 'Data/WhoisServers.txt') | Where-Object { $_ -and -not $_.StartsWith('#') }
    }

    It 'has entries' {
        $lines.Count | Should -BeGreaterThan 500
    }

    It 'has one lower case TLD and one host name per line' {
        $bad = $lines | Where-Object { $_ -notmatch '^[a-z0-9-]+ [a-z0-9.-]+\.[a-z0-9-]+$' }
        $bad | Should -BeNullOrEmpty
    }

    It 'has no duplicate TLDs' {
        $duplicates = $lines | ForEach-Object { ($_ -split ' ')[0] } | Group-Object | Where-Object Count -GT 1
        $duplicates | Should -BeNullOrEmpty
    }
}

Describe 'Repository files' {
    BeforeAll {
        $files = Get-ChildItem $root -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1', '*.md', '*.txt', '*.yml', '*.html', '*.css', '*.js', '*.mjs', '*.sh', '*.toml' |
            Where-Object FullName -NotMatch '[\\/](\.git|node_modules|out|_site)[\\/]'
    }

    It 'has no non ASCII characters in <_.Name>' -ForEach @(
        Get-ChildItem (Split-Path $PSScriptRoot -Parent) -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1' |
            Where-Object FullName -NotMatch '[\\/](node_modules|out)[\\/]'
    ) {
        # Windows PowerShell 5.1 reads BOM-less scripts as ANSI, so keep them ASCII
        $bytes = [System.IO.File]::ReadAllBytes($_.FullName)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }

    It 'has no em dashes' {
        $hits = $files | Select-String -Pattern ([char]0x2014) -SimpleMatch
        $hits | Should -BeNullOrEmpty
    }
}
