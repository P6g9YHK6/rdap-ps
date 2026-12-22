[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Variables are shared between Pester blocks')]
param()

BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'RDAP.psd1') -Force

    # Mimics the web cmdlet exceptions, which carry the HTTP response
    if (-not ('RdapTest.HttpException' -as [type])) {
        Add-Type -TypeDefinition @'
namespace RdapTest {
    public class FakeResponse {
        public int StatusCode;
    }
    public class HttpException : System.Exception {
        public FakeResponse Response;
        public HttpException(int status) : base("HTTP " + status) {
            Response = new FakeResponse { StatusCode = status };
        }
    }
}
'@
    }

    # -ErrorVariable also collects errors the function caught itself, keep only the ones it wrote
    function Get-CommandError {
        param ($Records)
        @($Records | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] -and $_.FullyQualifiedErrorId -like '*,Get-RDAPData' })
    }

    function Get-RdapResponse {
        param ($Content = '{"objectClassName":"domain","ldhName":"EXAMPLE.COM"}')
        [pscustomobject]@{ Content = $Content }
    }
}

AfterAll {
    Remove-Module RDAP -ErrorAction SilentlyContinue
}

Describe 'Get-RDAPData' {
    BeforeEach {
        Mock Invoke-WebRequest -ModuleName RDAP { Get-RdapResponse }
        Mock Test-RdapTld -ModuleName RDAP { $true }
        Mock Get-WhoisServer -ModuleName RDAP { 'whois.example.net' }
        Mock Invoke-WhoisQuery -ModuleName RDAP { "Domain Name: EXAMPLE`r`nRegistrar: Test`r`n" }
        Mock Get-DnsDomainInfo -ModuleName RDAP {
            [pscustomobject]@{ resolver = 'https://cloudflare-dns.com/dns-query'; nameservers = @([pscustomobject]@{ ldhName = 'ns1.example.net' }) }
        }
    }

    Context 'Query type detection' {
        # Not case sensitive: some ICU versions write domain names in lower case, which is the same name
        It 'sends <Query> to <Url>' -ForEach @(
            @{ Query = 'example.com'; Url = 'https://rdap.org/domain/example.com' }
            @{ Query = 'Example.COM.'; Url = 'https://rdap.org/domain/Example.COM' }
            @{ Query = '  example.com  '; Url = 'https://rdap.org/domain/example.com' }
            @{ Query = 'sub.example.co.uk'; Url = 'https://rdap.org/domain/sub.example.co.uk' }
            @{ Query = '1.1.1.1'; Url = 'https://rdap.org/ip/1.1.1.1' }
            @{ Query = '1.1.1.0/24'; Url = 'https://rdap.org/ip/1.1.1.0/24' }
            @{ Query = '2606:4700::1111'; Url = 'https://rdap.org/ip/2606:4700::1111' }
            @{ Query = '2606:4700::/32'; Url = 'https://rdap.org/ip/2606:4700::/32' }
            @{ Query = '::1'; Url = 'https://rdap.org/ip/::1' }
            @{ Query = '::ffff:1.2.3.4'; Url = 'https://rdap.org/ip/::ffff:1.2.3.4' }
            @{ Query = '13335'; Url = 'https://rdap.org/autnum/13335' }
            @{ Query = 'AS13335'; Url = 'https://rdap.org/autnum/13335' }
            @{ Query = 'as13335'; Url = 'https://rdap.org/autnum/13335' }
        ) {
            Get-RDAPData $Query | Out-Null
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 1 -Exactly -ParameterFilter { "$Uri" -eq $Url }
        }

        It 'uses -Type <Type> for <Query>' -ForEach @(
            @{ Query = '13335'; Type = 'autnum'; Url = 'https://rdap.org/autnum/13335' }
            @{ Query = 'AS13335'; Type = 'autnum'; Url = 'https://rdap.org/autnum/13335' }
            @{ Query = '8.8.8.8'; Type = 'ip'; Url = 'https://rdap.org/ip/8.8.8.8' }
            @{ Query = '123'; Type = 'domain'; Url = 'https://rdap.org/domain/123' }
        ) {
            Get-RDAPData $Query -Type $Type | Out-Null
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 1 -Exactly -ParameterFilter { "$Uri" -eq $Url }
        }

        It 'converts internationalized domain names to punycode' {
            # m + u umlaut + ller.com, written with char codes to keep the file ASCII
            $name = 'm{0}ller.com' -f [char]0xFC
            Get-RDAPData $name | Out-Null
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -ParameterFilter { $Uri -eq 'https://rdap.org/domain/xn--mller-kva.com' }
        }

        It 'sends the RDAP accept header' {
            Get-RDAPData example.com | Out-Null
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -ParameterFilter { $Headers.Accept -like 'application/rdap+json*' -and $Method -eq 'Get' }
        }
    }

    Context 'Invalid queries' {
        It 'rejects <Query> as <Type>' -ForEach @(
            @{ Query = 'ASfoo'; Type = 'autnum' }
            @{ Query = '999.1.1.1'; Type = 'ip' }
            @{ Query = 'example.com'; Type = 'ip' }
        ) {
            $params = @{ Query = $Query; ErrorAction = 'SilentlyContinue'; ErrorVariable = 'err' }
            $params.Type = $Type
            $result = Get-RDAPData @params
            $result | Should -BeNullOrEmpty
            (Get-CommandError $err)[0].FullyQualifiedErrorId | Should -BeLike 'InvalidQuery,*'
            (Get-CommandError $err)[0].CategoryInfo.Category | Should -Be 'InvalidArgument'
            (Get-CommandError $err)[0].TargetObject | Should -Be $Query
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 0 -Exactly
        }

        It 'keeps going with the next query after an invalid one' {
            $result = '999.1.1.1', 'example.com' | Get-RDAPData -ErrorAction SilentlyContinue -ErrorVariable err
            @($result).Count | Should -Be 1
            (Get-CommandError $err).Count | Should -Be 1
        }

        It 'rejects an empty query' {
            { Get-RDAPData '' } | Should -Throw
        }

        It 'rejects an unknown -Type' {
            { Get-RDAPData example.com -Type foo } | Should -Throw
        }

        It 'does not allow -Legacy with -Server' {
            { Get-RDAPData example.com -Legacy -Server https://rdap.example } | Should -Throw
        }

        It 'does not allow -Legacy with -NoWhoisFallback' {
            { Get-RDAPData example.com -Legacy -NoWhoisFallback } | Should -Throw
        }
    }

    Context 'Server selection' {
        It 'queries <Tld> domains at <Server>' -ForEach @(
            @{ Tld = 'ch'; Server = 'https://rdap.nic.ch' }
            @{ Tld = 'li'; Server = 'https://rdap.nic.ch' }
            @{ Tld = 'de'; Server = 'https://rdap.denic.de' }
            @{ Tld = 'us'; Server = 'https://rdap.nic.us' }
            @{ Tld = 'af'; Server = 'https://rdap.nic.af' }
            @{ Tld = 'aw'; Server = 'https://rdap.nic.aw' }
        ) {
            Get-RDAPData "example.$Tld" | Out-Null
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -ParameterFilter { $Uri -eq "$Server/domain/example.$Tld" }
            Should -Invoke Test-RdapTld -ModuleName RDAP -Times 0 -Exactly
        }

        It 'matches the TLD case insensitively' {
            Get-RDAPData 'EXAMPLE.CH' | Out-Null
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -ParameterFilter { "$Uri" -eq 'https://rdap.nic.ch/domain/EXAMPLE.CH' }
        }

        It 'uses -Server and trims a trailing slash' {
            Get-RDAPData example.ch -Server 'https://rdap.example.net/v1/' | Out-Null
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -ParameterFilter { $Uri -eq 'https://rdap.example.net/v1/domain/example.ch' }
        }

        It 'never falls back to whois with -Server' {
            Mock Test-RdapTld -ModuleName RDAP { $false }
            Get-RDAPData example.it -Server 'https://rdap.example.net' | Out-Null
            Should -Invoke Test-RdapTld -ModuleName RDAP -Times 0 -Exactly
            Should -Invoke Invoke-WhoisQuery -ModuleName RDAP -Times 0 -Exactly
        }

        It 'never checks the bootstrap file with -NoWhoisFallback' {
            Mock Test-RdapTld -ModuleName RDAP { $false }
            Get-RDAPData example.it -NoWhoisFallback | Out-Null
            Should -Invoke Test-RdapTld -ModuleName RDAP -Times 0 -Exactly
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -ParameterFilter { $Uri -eq 'https://rdap.org/domain/example.it' }
        }

        It 'only checks the bootstrap file for domains' {
            Get-RDAPData 1.1.1.1, AS13335 | Out-Null
            Should -Invoke Test-RdapTld -ModuleName RDAP -Times 0 -Exactly
        }

        It 'asks the bootstrap file with the lower case TLD' {
            Get-RDAPData EXAMPLE.COM | Out-Null
            Should -Invoke Test-RdapTld -ModuleName RDAP -Times 1 -Exactly -ParameterFilter { $Tld -ceq 'com' }
        }
    }

    Context 'RDAP responses' {
        It 'returns the parsed JSON' {
            $result = Get-RDAPData example.com
            $result.objectClassName | Should -Be 'domain'
            $result.ldhName | Should -Be 'EXAMPLE.COM'
        }

        It 'decodes byte array content as UTF-8' {
            Mock Invoke-WebRequest -ModuleName RDAP {
                Get-RdapResponse -Content ([System.Text.Encoding]::UTF8.GetBytes(('{{"name":"m{0}ller"}}' -f [char]0xFC)))
            }
            (Get-RDAPData example.com).name | Should -Be ('m{0}ller' -f [char]0xFC)
        }

        It 'reports an empty response' {
            Mock Invoke-WebRequest -ModuleName RDAP { Get-RdapResponse -Content '' }
            Get-RDAPData example.com -ErrorAction SilentlyContinue -ErrorVariable err | Should -BeNullOrEmpty
            (Get-CommandError $err)[0].FullyQualifiedErrorId | Should -BeLike 'EmptyResponse,*'
            (Get-CommandError $err)[0].CategoryInfo.Category | Should -Be 'InvalidResult'
        }

        It 'maps HTTP <Status> to <Category>' -ForEach @(
            @{ Status = 404; Category = 'ObjectNotFound'; Message = "No RDAP record found for 'example.com'." }
            @{ Status = 429; Category = 'LimitsExceeded'; Message = '*rate limited*' }
            @{ Status = 400; Category = 'InvalidArgument'; Message = '*invalid domain query*' }
            @{ Status = 422; Category = 'InvalidArgument'; Message = '*invalid domain query*' }
            @{ Status = 500; Category = 'InvalidResult'; Message = '*failed with HTTP 500.' }
            @{ Status = 503; Category = 'InvalidResult'; Message = '*failed with HTTP 503.' }
        ) {
            Mock Invoke-WebRequest -ModuleName RDAP { throw [RdapTest.HttpException]::new($Status) }
            Get-RDAPData example.com -ErrorAction SilentlyContinue -ErrorVariable err | Should -BeNullOrEmpty
            (Get-CommandError $err)[0].FullyQualifiedErrorId | Should -BeLike 'RDAPRequestFailed,*'
            (Get-CommandError $err)[0].CategoryInfo.Category | Should -Be $Category
            (Get-CommandError $err)[0].ErrorDetails.Message | Should -BeLike $Message
            (Get-CommandError $err)[0].TargetObject | Should -Be 'example.com'
        }

        It 'reports a connection error when there is no response' {
            Mock Invoke-WebRequest -ModuleName RDAP { throw [System.Net.WebException]::new('Name resolution failed') }
            Get-RDAPData example.com -ErrorAction SilentlyContinue -ErrorVariable err | Should -BeNullOrEmpty
            (Get-CommandError $err)[0].CategoryInfo.Category | Should -Be 'ConnectionError'
            (Get-CommandError $err)[0].ErrorDetails.Message | Should -BeLike '*Could not reach*Name resolution failed'
        }

        It 'can be caught with -ErrorAction Stop' {
            Mock Invoke-WebRequest -ModuleName RDAP { throw [RdapTest.HttpException]::new(404) }
            $caught = $null
            try {
                Get-RDAPData example.com -ErrorAction Stop
            } catch {
                $caught = $_
            }
            $caught.FullyQualifiedErrorId | Should -BeLike 'RDAPRequestFailed,*'
            $caught.ErrorDetails.Message | Should -Be "No RDAP record found for 'example.com'."
        }
    }

    Context 'Pipeline and aliases' {
        It 'takes several queries from the pipeline' {
            $result = 'example.com', '1.1.1.1', 'AS13335' | Get-RDAPData
            @($result).Count | Should -Be 3
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 3 -Exactly
        }

        It 'takes an array as argument' {
            Get-RDAPData example.com, example.net | Out-Null
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 2 -Exactly
        }

        It 'keeps going after a failed request' {
            Mock Invoke-WebRequest -ModuleName RDAP { throw [RdapTest.HttpException]::new(404) } -ParameterFilter { $Uri -like '*bad.com' }
            $result = 'bad.com', 'example.com' | Get-RDAPData -ErrorAction SilentlyContinue -ErrorVariable err
            @($result).Count | Should -Be 1
            (Get-CommandError $err).Count | Should -Be 1
        }

        It 'works through the <_> alias' -ForEach 'whois', 'rdap' {
            (& $_ example.com).ldhName | Should -Be 'EXAMPLE.COM'
        }
    }

    Context 'Whois fallback for TLDs without RDAP' {
        BeforeEach {
            Mock Test-RdapTld -ModuleName RDAP { $false }
            Mock Get-WhoisServer -ModuleName RDAP { 'whois.nic.it' }
        }

        It 'returns the whois record' {
            $result = Get-RDAPData example.it
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 0 -Exactly
            Should -Invoke Get-WhoisServer -ModuleName RDAP -ParameterFilter { $Query -eq 'it' }
            Should -Invoke Invoke-WhoisQuery -ModuleName RDAP -ParameterFilter { $Server -eq 'whois.nic.it' -and $Query -eq 'example.it' }
            $result.objectClassName | Should -Be 'domain'
            $result.ldhName | Should -Be 'example.it'
            $result.source | Should -Be 'whois'
            $result.port43 | Should -Be 'whois.nic.it'
            $result.whois | Should -Be "Domain Name: EXAMPLE`r`nRegistrar: Test"
        }

        It 'orders the result properties' {
            $result = Get-RDAPData example.it
            @($result.PSObject.Properties.Name) | Should -Be @('objectClassName', 'ldhName', 'source', 'port43', 'whois')
        }

        It 'asks JPRS for English output' {
            Mock Get-WhoisServer -ModuleName RDAP { 'whois.jprs.jp' }
            Get-RDAPData example.jp | Out-Null
            Should -Invoke Invoke-WhoisQuery -ModuleName RDAP -ParameterFilter { $Query -eq 'example.jp/e' }
        }

        It 'reports <Text> as not found' -ForEach @(
            @{ Text = 'No match for "EXAMPLE.IT".' }
            @{ Text = 'NOT FOUND' }
            @{ Text = '%% Nothing found for this query.' }
            @{ Text = 'No entries found for the selected source(s).' }
            @{ Text = 'No Data Found' }
            @{ Text = 'No Object Found' }
            @{ Text = "Domain: example.it`nStatus: AVAILABLE" }
            @{ Text = "Domain: example.it`nStatus:   free" }
            @{ Text = 'The queried object does not exist: Domain not found.' }
        ) {
            Mock Invoke-WhoisQuery -ModuleName RDAP { $Text }
            Get-RDAPData example.it -ErrorAction SilentlyContinue -ErrorVariable err | Should -BeNullOrEmpty
            (Get-CommandError $err)[0].FullyQualifiedErrorId | Should -BeLike 'WhoisNotFound,*'
            (Get-CommandError $err)[0].CategoryInfo.Category | Should -Be 'ObjectNotFound'
            (Get-CommandError $err)[0].Exception.Message | Should -Be "No whois record found for 'example.it' at whois.nic.it."
        }

        It 'does not mistake <Text> for not found' -ForEach @(
            @{ Text = "Domain: example.it`nStatus: ok`nNote: errors not found in this record are ignored" }
            @{ Text = "Domain: example.it`nStatus: active" }
        ) {
            Mock Invoke-WhoisQuery -ModuleName RDAP { $Text }
            (Get-RDAPData example.it).source | Should -Be 'whois'
        }
    }

    Context 'DNS fallback when whois fails' {
        BeforeEach {
            Mock Test-RdapTld -ModuleName RDAP { $false }
            Mock Invoke-WhoisQuery -ModuleName RDAP { throw [System.TimeoutException]::new('Timed out connecting to whois.nic.es.') }
        }

        It 'returns the nameservers from DNS' {
            $result = Get-RDAPData example.es
            Should -Invoke Get-DnsDomainInfo -ModuleName RDAP -ParameterFilter { $Domain -eq 'example.es' }
            $result.objectClassName | Should -Be 'domain'
            $result.ldhName | Should -Be 'example.es'
            $result.source | Should -Be 'dns'
            $result.nameservers.ldhName | Should -Be 'ns1.example.net'
            $result.resolver | Should -Be 'https://cloudflare-dns.com/dns-query'
            $result.remarks | Should -BeLike '*Timed out connecting to whois.nic.es.*'
        }

        It 'uses DNS when no whois server is known' {
            Mock Get-WhoisServer -ModuleName RDAP { $null }
            $result = Get-RDAPData example.es
            Should -Invoke Invoke-WhoisQuery -ModuleName RDAP -Times 0 -Exactly
            $result.source | Should -Be 'dns'
            $result.remarks | Should -BeLike "*No whois server is known for 'es'*"
        }

        It 'reports a domain missing from DNS' {
            Mock Get-DnsDomainInfo -ModuleName RDAP { $null }
            Get-RDAPData example.es -ErrorAction SilentlyContinue -ErrorVariable err | Should -BeNullOrEmpty
            (Get-CommandError $err)[0].FullyQualifiedErrorId | Should -BeLike 'DnsNotFound,*'
            (Get-CommandError $err)[0].CategoryInfo.Category | Should -Be 'ObjectNotFound'
            (Get-CommandError $err)[0].Exception.Message | Should -BeLike "'example.es' does not exist in DNS*"
        }

        It 'reports both failures when DNS fails too' {
            Mock Get-DnsDomainInfo -ModuleName RDAP { throw [System.Net.WebException]::new('No DNS over HTTPS resolver answered') }
            Get-RDAPData example.es -ErrorAction SilentlyContinue -ErrorVariable err | Should -BeNullOrEmpty
            (Get-CommandError $err)[0].FullyQualifiedErrorId | Should -BeLike 'LookupFailed,*'
            (Get-CommandError $err)[0].CategoryInfo.Category | Should -Be 'ConnectionError'
            (Get-CommandError $err)[0].ErrorDetails.Message | Should -BeLike '*Timed out connecting*No DNS over HTTPS resolver answered'
        }
    }

    Context '-Legacy' {
        It 'skips RDAP for a domain' {
            $result = Get-RDAPData example.com -Legacy
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 0 -Exactly
            Should -Invoke Test-RdapTld -ModuleName RDAP -Times 0 -Exactly
            Should -Invoke Get-WhoisServer -ModuleName RDAP -ParameterFilter { $Query -eq 'com' }
            $result.source | Should -Be 'whois'
        }

        It 'skips RDAP even for TLDs with a direct RDAP server' {
            Get-RDAPData example.ch -Legacy | Out-Null
            Should -Invoke Invoke-WebRequest -ModuleName RDAP -Times 0 -Exactly
            Should -Invoke Get-WhoisServer -ModuleName RDAP -ParameterFilter { $Query -eq 'ch' }
        }

        It 'looks up <Query> through IANA as <Iana> and asks for <Whois>' -ForEach @(
            @{ Query = '8.8.8.8'; Iana = '8.8.8.8'; Whois = '8.8.8.8'; Class = 'ip network' }
            @{ Query = '8.8.8.0/24'; Iana = '8.8.8.0'; Whois = '8.8.8.0/24'; Class = 'ip network' }
            @{ Query = '2001:db8::/32'; Iana = '2001:db8::'; Whois = '2001:db8::/32'; Class = 'ip network' }
            @{ Query = '13335'; Iana = 'AS13335'; Whois = 'AS13335'; Class = 'autnum' }
            @{ Query = 'AS13335'; Iana = 'AS13335'; Whois = 'AS13335'; Class = 'autnum' }
        ) {
            $result = Get-RDAPData $Query -Legacy
            Should -Invoke Get-WhoisServer -ModuleName RDAP -ParameterFilter { $Query -eq $Iana }
            Should -Invoke Invoke-WhoisQuery -ModuleName RDAP -ParameterFilter { $Query -eq $Whois }
            $result.objectClassName | Should -Be $Class
            $result.handle | Should -Be $Whois
            @($result.PSObject.Properties.Name) | Should -Be @('objectClassName', 'handle', 'source', 'port43', 'whois')
        }

        It 'reports a failed IP lookup without trying DNS' {
            Mock Invoke-WhoisQuery -ModuleName RDAP { throw [System.TimeoutException]::new('Timed out') }
            Get-RDAPData 8.8.8.8 -Legacy -ErrorAction SilentlyContinue -ErrorVariable err | Should -BeNullOrEmpty
            Should -Invoke Get-DnsDomainInfo -ModuleName RDAP -Times 0 -Exactly
            (Get-CommandError $err)[0].FullyQualifiedErrorId | Should -BeLike 'WhoisFailed,*'
            (Get-CommandError $err)[0].CategoryInfo.Category | Should -Be 'ConnectionError'
            (Get-CommandError $err)[0].ErrorDetails.Message | Should -Be "Whois lookup for '8.8.8.8' failed: Timed out"
        }

        It 'reports an AS number without a known whois server' {
            Mock Get-WhoisServer -ModuleName RDAP { $null }
            Get-RDAPData AS13335 -Legacy -ErrorAction SilentlyContinue -ErrorVariable err | Should -BeNullOrEmpty
            (Get-CommandError $err)[0].FullyQualifiedErrorId | Should -BeLike 'WhoisFailed,*'
            (Get-CommandError $err)[0].ErrorDetails.Message | Should -BeLike "*No whois server is known for 'AS13335'*"
        }
    }
}
