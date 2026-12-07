# Import the function
. (Join-Path $PSScriptRoot 'Functions/Get-RDAPData.ps1')

# Set aliases for whois and rdap
Set-Alias -Name whois -Value Get-RDAPData
Set-Alias -Name rdap -Value Get-RDAPData

Export-ModuleMember -Function Get-RDAPData -Alias whois, rdap
