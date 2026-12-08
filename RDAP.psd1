@{
    # Script metadata
    RootModule = 'RDAP.psm1'
    ModuleVersion = '1.0.2'
    GUID = '4a8c98ca-3faa-4390-8c32-ef7baa7b5131'
    Author = 'P6g9YHK6'
    Copyright = '(c) 2026 P6g9YHK6. MIT License.'
    Description = 'RDAP (modern whois) lookups for domains, IP addresses and AS numbers, with automatic type detection and whois/rdap aliases.'
    PowerShellVersion = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport = @('Get-RDAPData')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @('whois', 'rdap')
    RequiredModules = @()
    RequiredAssemblies = @()
    PrivateData = @{
        PSData = @{
            Tags = @('RDAP', 'whois', 'network', 'domain', 'IP', 'ASN', 'PSEdition_Desktop', 'PSEdition_Core', 'Windows', 'Linux', 'MacOS')
            LicenseUri = 'https://github.com/P6g9YHK6/rdap-ps/blob/main/LICENSE'
            ProjectUri = 'https://github.com/P6g9YHK6/rdap-ps'
            IconUri = 'https://raw.githubusercontent.com/P6g9YHK6/rdap-ps/main/logo.png'
            ReleaseNotes = 'Refused whois connections fail at once instead of being retried, AS number lookups no longer query whois-servers.net. Adds a Pester test suite and CI.'
        }
    }
}
