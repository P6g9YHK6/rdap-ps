[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Variables are shared between Pester blocks')]
param()

BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'RDAP.psd1') -Force

    # Runs a private module function, mocks made with -ModuleName RDAP apply
    function Invoke-Private {
        param ([string]$Name, [hashtable]$Parameters = @{})
        & (Get-Module RDAP) { param ($n, $p) & $n @p } $Name $Parameters
    }

    function Get-ModuleVariable {
        param ([string]$Name)
        & (Get-Module RDAP) { param ($n) Get-Variable -Name $n -Scope Script -ValueOnly } $Name
    }

    # Whois server on a random local port, answering each connection with the next response
    function Open-WhoisServer {
        param ([string[]]$Responses, [int]$HoldMs = 0)

        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $received = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
        $shell = [powershell]::Create()
        [void]$shell.AddScript({
                param ($Listener, $Responses, $HoldMs, $Received)
                foreach ($response in $Responses) {
                    $client = $Listener.AcceptTcpClient()
                    $stream = $client.GetStream()
                    $buffer = New-Object byte[] 1024
                    $data = ''
                    # Ordinal: some ICU versions see CRLF as one character, which doesn't end with LF
                    while (-not $data.EndsWith("`n", [System.StringComparison]::Ordinal)) {
                        $count = $stream.Read($buffer, 0, $buffer.Length)
                        if ($count -le 0) { break }
                        $data += [System.Text.Encoding]::ASCII.GetString($buffer, 0, $count)
                    }
                    [void]$Received.Add($data)
                    if ($HoldMs) { Start-Sleep -Milliseconds $HoldMs }
                    $bytes = [System.Text.Encoding]::UTF8.GetBytes($response)
                    $stream.Write($bytes, 0, $bytes.Length)
                    $client.Close()
                }
            }).AddArgument($listener).AddArgument($Responses).AddArgument($HoldMs).AddArgument($received)

        [pscustomobject]@{
            Port     = $listener.LocalEndpoint.Port
            Listener = $listener
            Shell    = $shell
            Handle   = $shell.BeginInvoke()
            Received = $received
        }
    }

    function Close-WhoisServer {
        param ($Server)
        if (-not $Server) { return }
        $Server.Listener.Stop()
        [void]$Server.Handle.AsyncWaitHandle.WaitOne(5000)
        $Server.Shell.Dispose()
    }

    # Runs Invoke-WhoisQuery and reports whether it failed and whether it retried
    function Invoke-WhoisAttempt {
        param ([hashtable]$Parameters)
        $records = [System.Collections.ArrayList]::new()
        $errorRecord = $null
        $Parameters.Verbose = $true
        try {
            # Streamed so the verbose records survive a throw
            Invoke-Private Invoke-WhoisQuery $Parameters 4>&1 | ForEach-Object { [void]$records.Add($_) }
        } catch {
            $errorRecord = $_
        }
        $verbose = @($records | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] })
        [pscustomobject]@{
            Output  = $records | Where-Object { $_ -isnot [System.Management.Automation.VerboseRecord] }
            Error   = $errorRecord
            Retried = [bool]($verbose | Where-Object Message -Like '*retrying*')
        }
    }

    function Get-FreePort {
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $port = $listener.LocalEndpoint.Port
        $listener.Stop()
        $port
    }
}

AfterAll {
    Remove-Module RDAP -ErrorAction SilentlyContinue
}

Describe 'Built-in whois server table' {
    It 'is loaded when the module is imported' {
        $table = Get-ModuleVariable WhoisServers
        $table.Count | Should -BeGreaterThan 500
        $table['com'] | Should -Be 'whois.verisign-grs.com'
        $table['jp'] | Should -Be 'whois.jprs.jp'
    }

    It 'skips comment lines' {
        (Get-ModuleVariable WhoisServers).Keys | Where-Object { $_.StartsWith('#') } | Should -BeNullOrEmpty
    }
}

Describe 'Test-RdapTld' {
    BeforeEach {
        & (Get-Module RDAP) { $script:RdapTlds = $null }
        Mock Invoke-RestMethod -ModuleName RDAP {
            [pscustomobject]@{
                services = @(
                    , @(@('com', 'net'), @('https://rdap.verisign.com/com/v1/'))
                    , @(@('org'), @('https://rdap.publicinterestregistry.org/rdap/'))
                )
            }
        }
    }

    AfterAll {
        & (Get-Module RDAP) { $script:RdapTlds = $null }
    }

    It 'returns <Expected> for <Tld>' -ForEach @(
        @{ Tld = 'com'; Expected = $true }
        @{ Tld = 'net'; Expected = $true }
        @{ Tld = 'org'; Expected = $true }
        @{ Tld = 'COM'; Expected = $true }
        @{ Tld = 'it'; Expected = $false }
    ) {
        Invoke-Private Test-RdapTld @{ Tld = $Tld } | Should -Be $Expected
    }

    It 'reads the IANA bootstrap file' {
        Invoke-Private Test-RdapTld @{ Tld = 'com' } | Out-Null
        Should -Invoke Invoke-RestMethod -ModuleName RDAP -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://data.iana.org/rdap/dns.json' }
    }

    It 'downloads the bootstrap file only once' {
        Invoke-Private Test-RdapTld @{ Tld = 'com' } | Out-Null
        Invoke-Private Test-RdapTld @{ Tld = 'it' } | Out-Null
        Invoke-Private Test-RdapTld @{ Tld = 'org' } | Out-Null
        Should -Invoke Invoke-RestMethod -ModuleName RDAP -Times 1 -Exactly
    }

    It 'assumes RDAP exists when the bootstrap file cannot be loaded' {
        Mock Invoke-RestMethod -ModuleName RDAP { throw [System.Net.WebException]::new('offline') }
        Invoke-Private Test-RdapTld @{ Tld = 'it' } | Should -BeTrue
    }

    It 'tries again on the next call after a failed download' {
        Mock Invoke-RestMethod -ModuleName RDAP { throw [System.Net.WebException]::new('offline') }
        Invoke-Private Test-RdapTld @{ Tld = 'it' } | Out-Null
        Invoke-Private Test-RdapTld @{ Tld = 'it' } | Out-Null
        Should -Invoke Invoke-RestMethod -ModuleName RDAP -Times 2 -Exactly
        Get-ModuleVariable RdapTlds | Should -BeNullOrEmpty
    }
}

Describe 'Get-WhoisServer' {
    BeforeEach {
        Mock Invoke-WhoisQuery -ModuleName RDAP { "refer:        whois.example.net`n`nwhois:        whois.nic.zz-test`n`nstatus:       ACTIVE`n" }
    }

    AfterEach {
        & (Get-Module RDAP) { $script:WhoisServers.Remove('zz-test'); $script:WhoisServers.Remove('zz-none') }
    }

    It 'answers from the built-in table without network access' {
        Invoke-Private Get-WhoisServer @{ Query = 'com' } | Should -Be 'whois.verisign-grs.com'
        Should -Invoke Invoke-WhoisQuery -ModuleName RDAP -Times 0 -Exactly
    }

    It 'asks whois.iana.org for an unknown TLD' {
        Invoke-Private Get-WhoisServer @{ Query = 'zz-test' } | Should -Be 'whois.nic.zz-test'
        Should -Invoke Invoke-WhoisQuery -ModuleName RDAP -Times 1 -Exactly -ParameterFilter { $Server -eq 'whois.iana.org' -and $Query -eq 'zz-test' }
    }

    It 'caches the answer for a TLD' {
        Invoke-Private Get-WhoisServer @{ Query = 'zz-test' } | Out-Null
        Invoke-Private Get-WhoisServer @{ Query = 'zz-test' } | Should -Be 'whois.nic.zz-test'
        Should -Invoke Invoke-WhoisQuery -ModuleName RDAP -Times 1 -Exactly
    }

    It 'does not cache <_>' -ForEach '8.8.8.8', '2001:db8::', 'AS13335' {
        Mock Invoke-WhoisQuery -ModuleName RDAP { "whois:        whois.arin.net`n" }
        Invoke-Private Get-WhoisServer @{ Query = $_ } | Should -Be 'whois.arin.net'
        Invoke-Private Get-WhoisServer @{ Query = $_ } | Out-Null
        Should -Invoke Invoke-WhoisQuery -ModuleName RDAP -Times 2 -Exactly
        (Get-ModuleVariable WhoisServers).ContainsKey($_) | Should -BeFalse
    }

    It 'returns nothing for an IP when whois.iana.org fails' {
        Mock Invoke-WhoisQuery -ModuleName RDAP { throw [System.TimeoutException]::new('Timed out') }
        Invoke-Private Get-WhoisServer @{ Query = '8.8.8.8' } | Should -BeNullOrEmpty
    }

    It 'returns nothing and caches the miss for a TLD nobody knows' {
        # IANA has no whois line and zz-none.whois-servers.net does not resolve
        Mock Invoke-WhoisQuery -ModuleName RDAP { "domain:       ZZ-NONE`nstatus:       ACTIVE`n" }
        Invoke-Private Get-WhoisServer @{ Query = 'zz-none' } | Should -BeNullOrEmpty
        $table = Get-ModuleVariable WhoisServers
        $table.ContainsKey('zz-none') | Should -BeTrue
        $table['zz-none'] | Should -BeNullOrEmpty
    }
}

Describe 'Get-DnsDomainInfo' {
    BeforeEach {
        Mock Invoke-RestMethod -ModuleName RDAP {
            [pscustomobject]@{
                Status = 0
                Answer = @(
                    [pscustomobject]@{ name = 'example.es.'; type = 2; data = 'ns1.example.net.' }
                    [pscustomobject]@{ name = 'example.es.'; type = 2; data = 'ns2.example.net.' }
                    [pscustomobject]@{ name = 'example.es.'; type = 46; data = 'NS 13 2 86400 ...' }
                )
            }
        }
    }

    It 'returns the NS records without the trailing dot' {
        $result = Invoke-Private Get-DnsDomainInfo @{ Domain = 'example.es' }
        $result.resolver | Should -Be 'https://cloudflare-dns.com/dns-query'
        @($result.nameservers.ldhName) | Should -Be @('ns1.example.net', 'ns2.example.net')
    }

    It 'asks Cloudflare for NS records in JSON' {
        Invoke-Private Get-DnsDomainInfo @{ Domain = 'example.es' } | Out-Null
        Should -Invoke Invoke-RestMethod -ModuleName RDAP -Times 1 -Exactly -ParameterFilter {
            $Uri -eq 'https://cloudflare-dns.com/dns-query?name=example.es&type=NS' -and $Headers.Accept -eq 'application/dns-json'
        }
    }

    It 'keeps a single nameserver in an array' {
        Mock Invoke-RestMethod -ModuleName RDAP {
            [pscustomobject]@{ Status = 0; Answer = @([pscustomobject]@{ type = 2; data = 'ns1.example.net.' }) }
        }
        $result = Invoke-Private Get-DnsDomainInfo @{ Domain = 'example.es' }
        , $result.nameservers | Should -BeOfType [object[]]
        $result.nameservers.Count | Should -Be 1
    }

    It 'returns an empty list for a domain without NS records' {
        Mock Invoke-RestMethod -ModuleName RDAP { [pscustomobject]@{ Status = 0 } }
        $result = Invoke-Private Get-DnsDomainInfo @{ Domain = 'example.es' }
        $result | Should -Not -BeNullOrEmpty
        $result.nameservers.Count | Should -Be 0
    }

    It 'returns nothing for NXDOMAIN' {
        Mock Invoke-RestMethod -ModuleName RDAP { [pscustomobject]@{ Status = 3 } }
        Invoke-Private Get-DnsDomainInfo @{ Domain = 'example.es' } | Should -BeNullOrEmpty
        Should -Invoke Invoke-RestMethod -ModuleName RDAP -Times 1 -Exactly
    }

    It 'falls back to Google when Cloudflare is unreachable' {
        Mock Invoke-RestMethod -ModuleName RDAP { throw [System.Net.WebException]::new('offline') } -ParameterFilter { $Uri -like 'https://cloudflare-dns.com/*' }
        $result = Invoke-Private Get-DnsDomainInfo @{ Domain = 'example.es' }
        $result.resolver | Should -Be 'https://dns.google/resolve'
        Should -Invoke Invoke-RestMethod -ModuleName RDAP -ParameterFilter { $Uri -eq 'https://dns.google/resolve?name=example.es&type=NS' }
    }

    It 'falls back to Google on a SERVFAIL from Cloudflare' {
        Mock Invoke-RestMethod -ModuleName RDAP { [pscustomobject]@{ Status = 2 } } -ParameterFilter { $Uri -like 'https://cloudflare-dns.com/*' }
        (Invoke-Private Get-DnsDomainInfo @{ Domain = 'example.es' }).resolver | Should -Be 'https://dns.google/resolve'
    }

    It 'throws when no resolver answers' {
        Mock Invoke-RestMethod -ModuleName RDAP { throw [System.Net.WebException]::new('offline') }
        { Invoke-Private Get-DnsDomainInfo @{ Domain = 'example.es' } } | Should -Throw "No DNS over HTTPS resolver answered for 'example.es'."
    }

    It 'throws when every resolver fails the query' {
        Mock Invoke-RestMethod -ModuleName RDAP { [pscustomobject]@{ Status = 2 } }
        { Invoke-Private Get-DnsDomainInfo @{ Domain = 'example.es' } } | Should -Throw -ExceptionType ([System.Net.WebException])
    }
}

Describe 'Invoke-WhoisQuery' {
    AfterEach {
        Close-WhoisServer $server
        $server = $null
    }

    It 'sends the query with CRLF and returns the answer' {
        $server = Open-WhoisServer -Responses "Domain Name: EXAMPLE.COM`r`nRegistrar: Test`r`n"
        $text = Invoke-Private Invoke-WhoisQuery @{ Server = '127.0.0.1'; Port = $server.Port; Query = 'example.com' }
        $text | Should -Be "Domain Name: EXAMPLE.COM`r`nRegistrar: Test`r`n"
        $server.Received[0] | Should -Be "example.com`r`n"
    }

    It 'decodes the answer as UTF-8' {
        $answer = 'Registrant: M{0}ller AG' -f [char]0xFC
        $server = Open-WhoisServer -Responses $answer
        Invoke-Private Invoke-WhoisQuery @{ Server = '127.0.0.1'; Port = $server.Port; Query = 'example.ch' } | Should -Be $answer
    }

    It 'throws when the server closes without an answer' {
        $server = Open-WhoisServer -Responses ''
        { Invoke-Private Invoke-WhoisQuery @{ Server = '127.0.0.1'; Port = $server.Port; Query = 'example.com'; Retries = 0 } } |
            Should -Throw '*closed the connection without an answer.'
    }

    It 'retries after an empty answer' {
        $server = Open-WhoisServer -Responses '', "Domain Name: EXAMPLE.COM`r`n"
        $attempt = Invoke-WhoisAttempt @{ Server = '127.0.0.1'; Port = $server.Port; Query = 'example.com'; Retries = 1 }
        $attempt.Error | Should -BeNullOrEmpty
        $attempt.Output | Should -Be "Domain Name: EXAMPLE.COM`r`n"
        $attempt.Retried | Should -BeTrue
        $server.Received.Count | Should -Be 2
    }

    It 'gives up after the configured retries' {
        $server = Open-WhoisServer -Responses '', ''
        { Invoke-Private Invoke-WhoisQuery @{ Server = '127.0.0.1'; Port = $server.Port; Query = 'example.com'; Retries = 1 } } |
            Should -Throw '*closed the connection without an answer.'
        $server.Received.Count | Should -Be 2
    }

    It 'fails without retrying when the connection is refused' {
        # Windows takes about two seconds to report a refused connection, so check for retries, not time
        $attempt = Invoke-WhoisAttempt @{ Server = '127.0.0.1'; Port = (Get-FreePort); Query = 'example.com'; Retries = 2; TimeoutMs = 5000 }
        $attempt.Error | Should -Not -BeNullOrEmpty
        $attempt.Retried | Should -BeFalse
    }

    It 'fails without retrying when the server does not answer in time' {
        $server = Open-WhoisServer -Responses 'late' -HoldMs 3000
        $attempt = Invoke-WhoisAttempt @{ Server = '127.0.0.1'; Port = $server.Port; Query = 'example.com'; Retries = 2; TimeoutMs = 300 }
        $attempt.Error | Should -Not -BeNullOrEmpty
        $attempt.Retried | Should -BeFalse
        $server.Received.Count | Should -Be 1
    }
}
