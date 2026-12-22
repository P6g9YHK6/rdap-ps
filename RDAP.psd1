@{
    # Script metadata
    RootModule = 'RDAP.psm1'
    ModuleVersion = '1.1.0'
    GUID = '4a8c98ca-3faa-4390-8c32-ef7baa7b5131'
    Author = 'P6g9YHK6'
    Copyright = '(c) 2026 P6g9YHK6. MPL-2.0.'
    Description = 'PowerShell module for RDAP lookups, the modern replacement for whois: domains, IP addresses and AS numbers.'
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
            ReleaseNotes = '- Change the licence to MPL-2.0
- Add a website that looks up domains, IP addresses and AS numbers live, and a new logo
- Start the README with a quick start and add pictures and known limits
- Add issue forms, a code of conduct and an accessibility statement'
        }
    }
}
