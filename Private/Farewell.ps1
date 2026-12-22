# whois whois: port 43 gets a visit, then an obituary

function Get-WhoisObituary {
    [pscustomobject]@{
        objectClassName = 'protocol'
        handle          = 'RFC812'
        name            = 'WHOIS'
        status          = @('retired')
        events          = @(
            [pscustomobject]@{ eventAction = 'registration'; eventDate = [datetime]'1982-03-01' }
            # The day ICANN stopped requiring it for generic TLDs
            [pscustomobject]@{ eventAction = 'expiration'; eventDate = [datetime]'2025-01-28' }
        )
        survivedBy      = 'RDAP (RFC 9082, RFC 9083)'
        port43          = 'nobody home'
        remarks         = 'It answered everyone, in plain text, for 43 years.'
    }
}

function Get-FarewellFrame {
    $frame = $null
    foreach ($line in [System.IO.File]::ReadAllLines((Join-Path $PSScriptRoot '../Data/Farewell.txt'))) {
        if ($line -match '^@ (\d+)$') {
            if ($frame) { $frame }
            $frame = [pscustomobject]@{ Milliseconds = [int]$Matches[1]; Lines = [System.Collections.Generic.List[string]]::new() }
        } elseif ($frame) {
            $frame.Lines.Add($line)
        }
    }
    $frame
}

function Test-FarewellAudience {
    # Only someone who typed the command in a console gets the animation:
    # scripts, pipelines, redirected output and CI just get the object
    param (
        [Parameter(Mandatory = $true)]
        [System.Management.Automation.InvocationInfo]$Invocation
    )

    if ($Invocation.ScriptName -or $Invocation.PipelineLength -gt 1 -or $env:CI -or $Host.Name -ne 'ConsoleHost') {
        return $false
    }
    try {
        -not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected -and
        [Console]::WindowHeight -gt 14 -and [Console]::WindowWidth -gt 44
    } catch {
        # No console at all
        $false
    }
}

function Show-WhoisFarewell {
    $frames = @(Get-FarewellFrame)
    $height = $frames[0].Lines.Count
    $cursorVisible = $true
    try {
        # Reading the cursor state only works on Windows
        if ($PSVersionTable.PSEdition -ne 'Core' -or $IsWindows) { $cursorVisible = [Console]::CursorVisible }
        [Console]::CursorVisible = $false

        # Make room first, so drawing never scrolls the window
        [Console]::Write([string]::new("`n", $height))
        $top = [Console]::CursorTop - $height
        $skip = $false
        foreach ($frame in $frames) {
            if ($skip) { $frame = $frames[-1] }
            for ($i = 0; $i -lt $height; $i++) {
                [Console]::SetCursorPosition(0, $top + $i)
                [Console]::Write($frame.Lines[$i].PadRight(43))
            }
            if ($skip) { break }

            $clock = [System.Diagnostics.Stopwatch]::StartNew()
            while (-not $skip -and $clock.ElapsedMilliseconds -lt $frame.Milliseconds) {
                if ([Console]::KeyAvailable) {
                    [void][Console]::ReadKey($true)
                    $skip = $true
                } else {
                    Start-Sleep -Milliseconds 25
                }
            }
        }
        [Console]::SetCursorPosition(0, $top + $height)
    } catch {
        # A console that can't move its cursor misses the show, not the answer
        Write-Verbose "No animation: $($_.Exception.Message)"
    } finally {
        try { [Console]::CursorVisible = $cursorVisible } catch { Write-Verbose 'The cursor stays as it is' }
    }
}
