<#
.SYNOPSIS
Lints and tests the module, the same way CI does.

.EXAMPLE
./build.ps1

.EXAMPLE
./build.ps1 -Task Live
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console build script')]
[CmdletBinding()]
param (
    [ValidateSet('Lint', 'Test', 'Live')]
    [string[]]$Task = @('Lint', 'Test'),

    # Write NUnit results to TestResults.xml for the CI artifact
    [switch]$CI
)

$ErrorActionPreference = 'Stop'
$requirements = @{
    Pester           = '6.3.0'
    PSScriptAnalyzer = '1.25.0'
}

function Import-Requirement {
    param ([string]$Name)
    $version = $requirements[$Name]
    if (-not (Get-Module -ListAvailable -Name $Name | Where-Object Version -EQ $version)) {
        Write-Host "Installing $Name $version"
        Install-Module -Name $Name -RequiredVersion $version -Scope CurrentUser -Force -SkipPublisherCheck -AllowClobber
    }
    Import-Module -Name $Name -RequiredVersion $version -Force
}

function Invoke-Test {
    param ([string[]]$Tag, [string[]]$ExcludeTag, [string]$ResultPath, [bool]$WriteResult)
    Import-Requirement Pester
    $config = New-PesterConfiguration
    $config.Run.Path = Join-Path $PSScriptRoot 'Tests'
    $config.Run.Exit = $false
    $config.Run.PassThru = $true
    $config.Output.Verbosity = 'Detailed'
    if ($Tag) { $config.Filter.Tag = $Tag }
    if ($ExcludeTag) { $config.Filter.ExcludeTag = $ExcludeTag }
    if ($WriteResult) {
        $config.TestResult.Enabled = $true
        $config.TestResult.OutputFormat = 'NUnitXml'
        $config.TestResult.OutputPath = Join-Path $PSScriptRoot $ResultPath
    }
    $result = Invoke-Pester -Configuration $config
    $result.FailedCount + $result.FailedBlocksCount + $result.FailedContainersCount
}

$failed = 0
foreach ($step in $Task) {
    switch ($step) {
        'Lint' {
            Import-Requirement PSScriptAnalyzer
            $findings = Invoke-ScriptAnalyzer -Path $PSScriptRoot -Recurse -Settings (Join-Path $PSScriptRoot 'PSScriptAnalyzerSettings.psd1')
            $findings | Format-Table -AutoSize -Wrap ScriptName, Line, Severity, RuleName, Message | Out-String | Write-Host
            Write-Host "PSScriptAnalyzer: $(@($findings).Count) finding(s)"
            $failed += @($findings).Count
        }
        'Test' {
            $failed += Invoke-Test -ExcludeTag Live -ResultPath 'TestResults.xml' -WriteResult $CI
        }
        'Live' {
            $failed += Invoke-Test -Tag Live -ResultPath 'LiveResults.xml' -WriteResult $CI
        }
    }
}

if ($failed) {
    Write-Error "$failed failure(s)" -ErrorAction Continue
    exit 1
}
