<#
.SYNOPSIS
Lints and tests the module, the same way CI does.

.EXAMPLE
./build.ps1

.EXAMPLE
./build.ps1 -Task Live

.EXAMPLE
./build.ps1 -Task Stage, Smoke
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console build script')]
[CmdletBinding()]
param (
    # Stage copies what gets published to out/RDAP, Smoke tests that copy
    [ValidateSet('Lint', 'Test', 'Live', 'Stage', 'Smoke')]
    [string[]]$Task = @('Lint', 'Test'),

    # Write NUnit results for the CI artifact, and tables to the job summary
    [switch]$CI
)

$ErrorActionPreference = 'Stop'
$requirements = @{
    Pester           = '6.3.0'
    PSScriptAnalyzer = '1.25.0'
}
# Pester 6 needs .NET 8 or Windows PowerShell; the tests run on Pester 5 as well
if ($PSVersionTable.PSEdition -eq 'Core' -and $PSVersionTable.PSVersion -lt [version]'7.4') {
    $requirements.Pester = '5.7.1'
}
$staged = Join-Path $PSScriptRoot 'out/RDAP'

function Import-Requirement {
    param ([string]$Name)
    $version = $requirements[$Name]
    if (-not (Get-Module -ListAvailable -Name $Name | Where-Object Version -EQ $version)) {
        Write-Host "Installing $Name $version"
        Install-Module -Name $Name -RequiredVersion $version -Scope CurrentUser -Force -SkipPublisherCheck -AllowClobber
    }
    Import-Module -Name $Name -RequiredVersion $version -Force
}

function Add-JobSummary {
    param ([string[]]$Line)
    if ($CI -and $env:GITHUB_STEP_SUMMARY) {
        # Not Add-Content: Windows PowerShell 5.1 would write ANSI or a BOM
        [System.IO.File]::AppendAllText($env:GITHUB_STEP_SUMMARY, (($Line -join "`n") + "`n`n"))
    }
}

function Invoke-Lint {
    # The analyzer runs its rules in parallel and now and then loses Get-Command, which breaks the session it runs in
    # and says nothing about the code. So it gets a process of its own, and another try when that happens.
    $script = {
        param ($Root, $Version)
        $ErrorActionPreference = 'Stop'
        Import-Module PSScriptAnalyzer -RequiredVersion $Version
        $files = @(Get-ChildItem $Root -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1' |
                Where-Object FullName -NotMatch '[\\/](node_modules|out|_site)[\\/]')
        foreach ($file in $files) {
            Invoke-ScriptAnalyzer -Path $file.FullName -Settings (Join-Path $Root 'PSScriptAnalyzerSettings.psd1') |
                Select-Object ScriptName, Line, @{ n = 'Severity'; e = { "$($_.Severity)" } }, RuleName, Message
        }
    }
    for ($attempt = 1; ; $attempt++) {
        $job = Start-Job -ScriptBlock $script -ArgumentList $PSScriptRoot, $requirements.PSScriptAnalyzer
        try {
            return Receive-Job $job -Wait -ErrorAction Stop | Select-Object ScriptName, Line, Severity, RuleName, Message
        } catch {
            if ($attempt -ge 5 -or "$_" -notlike "*'Get-Command' is not recognized*") { throw }
            Write-Host 'PSScriptAnalyzer lost Get-Command, trying again'
        } finally {
            Remove-Job $job -Force
        }
    }
}

function Invoke-Test {
    param ([string]$Title, [string[]]$Tag, [string[]]$ExcludeTag, [string]$ResultPath, [bool]$WriteResult)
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

    $summary = @(
        "### $Title, PowerShell $($PSVersionTable.PSVersion)"
        ''
        '| passed | failed | seconds |'
        '|---:|---:|---:|'
        "| $($result.PassedCount) | $($result.FailedCount) | $([int]$result.Duration.TotalSeconds) |"
    )
    if ($result.FailedCount) {
        $summary += '', '```'
        foreach ($test in $result.Failed) { $summary += "FAIL $($test.ExpandedPath)", "     $($test.ErrorRecord[0])" }
        $summary += '```'
    }
    Add-JobSummary $summary
    $result.FailedCount + $result.FailedBlocksCount + $result.FailedContainersCount
}

$failed = 0
foreach ($step in $Task) {
    switch ($step) {
        'Lint' {
            Import-Requirement PSScriptAnalyzer
            $findings = Invoke-Lint
            $findings | Format-Table -AutoSize -Wrap ScriptName, Line, Severity, RuleName, Message | Out-String | Write-Host
            Write-Host "PSScriptAnalyzer: $(@($findings).Count) finding(s)"
            $summary = @("### PSScriptAnalyzer: $(@($findings).Count) finding(s)")
            if ($findings) {
                $summary += '', '| file | rule | message |', '|---|---|---|'
                foreach ($finding in $findings) { $summary += "| $($finding.ScriptName):$($finding.Line) | $($finding.RuleName) | $($finding.Message) |" }
            }
            Add-JobSummary $summary
            $failed += @($findings).Count
        }
        'Test' {
            $failed += Invoke-Test -Title 'Offline tests' -ExcludeTag Live -ResultPath 'TestResults.xml' -WriteResult $CI
        }
        'Live' {
            $failed += Invoke-Test -Title 'Live lookups' -Tag Live -ResultPath 'LiveResults.xml' -WriteResult $CI
        }
        'Stage' {
            if (Test-Path $staged) { Remove-Item $staged -Recurse -Force }
            New-Item $staged -ItemType Directory -Force | Out-Null
            foreach ($item in 'RDAP.psd1', 'RDAP.psm1', 'LICENSE', 'Functions', 'Private', 'Data') {
                Copy-Item (Join-Path $PSScriptRoot $item) -Destination $staged -Recurse
            }
            $version = (Test-ModuleManifest (Join-Path $staged 'RDAP.psd1')).Version
            Write-Host "Staged RDAP $version in out/RDAP"
        }
        'Smoke' {
            if (-not (Test-Path $staged)) { throw 'Nothing is staged, run ./build.ps1 -Task Stage, Smoke' }
            # A process of its own, like someone who just installed the module
            $shell = (Get-Process -Id $PID).Path
            $log = & $shell -NoProfile -File (Join-Path $PSScriptRoot 'tools/Test-Install.ps1') -Path $staged | ForEach-Object { Write-Host $_; $_ }
            if ($LASTEXITCODE) { $failed++ }
            Add-JobSummary (@("### Smoke test, PowerShell $($PSVersionTable.PSVersion)", '', '```') + $log + '```')
        }
    }
}

if ($failed) {
    Write-Error "$failed failure(s)" -ErrorAction Continue
    exit 1
}
