<#
.SYNOPSIS
    Behaviour tests for START-HERE.bat and for how the script asks for
    administrator rights. Windows only, no elevation needed.

.DESCRIPTION
    Runs copies of both files in temporary folders. In the copies everything after
    the administrator check is replaced by code that only records what happened, so
    the tool never touches the machine. The UAC request is removed and the
    administrator check is simulated: the UAC prompt itself has to be tested by hand.

.PARAMETER WithTerminal
    Also opens the real Windows Terminal, which shows a window for a moment.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Launcher.ps1
#>
[CmdletBinding()]
param([switch]$WithTerminal)

$ErrorActionPreference = 'Stop'
$script:Failures = 0
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path ([IO.Path]::GetTempPath()) ('apo-launcher-' + [guid]::NewGuid().ToString('N'))

$batSource = [IO.File]::ReadAllText((Join-Path $root 'START-HERE.bat'))
$ps1Source = [IO.File]::ReadAllText((Join-Path $root 'Fix-RealtekAPO.ps1'))

# The parts of the script the copies replace. Each must exist exactly once.
$adminCheck  = '$isAdministrator = Test-Administrator'
$runAs       = '$info.Verb = ''runas'''
$start       = '[void][System.Diagnostics.Process]::Start($info)'
$terminal    = '$terminal = Find-WindowsTerminal'
$askLanguage = 'if (-not $requestedLanguage) { Select-Language }'

function Write-Check {
    param([bool]$Ok, [string]$Name, [string]$Detail = '')
    if ($Ok) { Write-Host "  [ok]   $Name" -ForegroundColor Green; return }
    $script:Failures++
    Write-Host "  [FAIL] $Name" -ForegroundColor Red
    if ($Detail) { Write-Host "         $Detail" -ForegroundColor Yellow }
}

function New-TestCopy {
    # Admin: 'always', 'never', or 'afterUac' (only in the relaunched copy).
    param([string]$Folder, [string]$Admin, [string]$Ending = 'exit 0', [switch]$DenyUac, [string]$Terminal)

    $dir = Join-Path $work $Folder
    [void][IO.Directory]::CreateDirectory($dir)

    $isAdmin = switch ($Admin) { 'always' { '$true' } 'never' { '$false' } 'afterUac' { '[bool]$Relaunched' } }
    $record  = @'
$asks = -not $requestedLanguage
"relaunched=$Relaunched asks=$asks language=$($script:Language) policy=$(Get-ExecutionPolicy -Scope Process)" |
    Set-Content -LiteralPath (Join-Path $PSScriptRoot 'ran.txt')
'@
    $text = $ps1Source.Substring(0, $ps1Source.IndexOf($askLanguage)) + $record + "`r`n" + $Ending
    $text = $text.Replace($adminCheck, "`$isAdministrator = $isAdmin; `$PID | Add-Content -LiteralPath (Join-Path `$PSScriptRoot 'pids.txt')")
    $text = $text.Replace($script:runAs, '$info.WindowStyle = ''Hidden''; ''x'' | Add-Content -LiteralPath (Join-Path $PSScriptRoot ''prompts.txt'')')
    $text = $text.Replace($script:terminal, "`$terminal = '$Terminal'")
    if ($DenyUac) { $text = $text.Replace($start, 'throw (New-Object System.ComponentModel.Win32Exception 1223)') }

    [IO.File]::WriteAllText((Join-Path $dir 'Fix-RealtekAPO.ps1'), $text)
    [IO.File]::WriteAllText((Join-Path $dir 'START-HERE.bat'), $batSource)
    return $dir
}

function Start-Hidden {
    param([string]$File, [string]$Arguments)
    $info = New-Object Diagnostics.ProcessStartInfo $File, $Arguments
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true
    $process = [Diagnostics.Process]::Start($info)
    $process.StandardInput.Close()   # answers the "press any key" pause
    return [pscustomobject]@{ Process = $process; Reader = $process.StandardOutput.ReadToEndAsync() }
}

function Start-Launcher {
    param([string]$Dir)
    return Start-Hidden (Join-Path $env:SystemRoot 'System32\cmd.exe') "/d /s /c `"`"$(Join-Path $Dir 'START-HERE.bat')`"`""
}

function Wait-Result {
    param($Run)
    if (-not $Run.Process.WaitForExit(30000)) { $Run.Process.Kill(); throw 'the launcher did not finish in 30 seconds' }
    return [pscustomobject]@{ Exit = $Run.Process.ExitCode; Output = $Run.Reader.Result }
}

function Get-Record {
    # What the copy recorded, or $null if it did not get past the check.
    param([string]$Dir, [int]$WaitSeconds = 0)
    $file = Join-Path $Dir 'ran.txt'
    for ($i = 0; $i -lt $WaitSeconds * 10 -and -not (Test-Path -LiteralPath $file); $i++) { Start-Sleep -Milliseconds 100 }
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    Start-Sleep -Milliseconds 200
    return (Get-Content -LiteralPath $file)
}

function Test-WindowStaysOpen {
    # Whether the relaunched PowerShell is still there after the script ended.
    # Stops it if so: these processes were started by this test.
    param([string]$Dir)
    $id = 0
    for ($i = 0; $i -lt 100; $i++) {
        $ids = @(Get-Content -LiteralPath (Join-Path $Dir 'pids.txt') -ErrorAction SilentlyContinue)
        if ($ids.Count -ge 2) { $id = [int]$ids[1]; break }
        Start-Sleep -Milliseconds 100
    }
    if (-not $id) { throw "the relaunched copy never started: $Dir" }
    $process = Get-Process -Id $id -ErrorAction SilentlyContinue
    if (-not $process) { return $false }
    if ($process.WaitForExit(3000)) { return $false }
    $process.Kill()
    return $true
}

function Get-ElevatedArguments {
    # What the script would run as administrator for a path, without running it.
    param([string]$ScriptPath, [string]$NetworkDrive)

    . ([scriptblock]::Create($ps1Source.Substring(0, $ps1Source.IndexOf('#  ENTRY POINT'))))
    function Find-WindowsTerminal { return $null }
    function Start-ElevatedProcess { param($FilePath, $Arguments) $script:Elevated = $Arguments; return 'started' }
    function Get-PSDrive { return [pscustomobject]@{ DisplayRoot = $NetworkDrive } }
    [void](Start-ElevatedCopy -ScriptPath $ScriptPath)
    return $script:Elevated
}

Write-Host ''
Write-Host 'START-HERE.bat and administrator rights' -ForegroundColor Cyan

foreach ($anchor in $adminCheck, $runAs, $start, $terminal, $askLanguage) {
    if ($ps1Source.Split([string[]]@($anchor), [StringSplitOptions]::None).Count -ne 2) {
        Write-Host "  [FAIL] the script changed, update this test: $anchor" -ForegroundColor Red
        exit 1
    }
}

try {
    # Every scenario is independent, so all of them start first and are checked after.
    $folders = 'plain', 'with space (1)', "a & b's 100% ^x! [y]"
    $dirs = @{}
    foreach ($folder in $folders) { $dirs[$folder] = New-TestCopy -Folder "uac\$folder" -Admin 'afterUac' }
    $dirs.admin    = New-TestCopy -Folder 'admin'    -Admin 'always'
    $dirs.denied   = New-TestCopy -Folder 'denied'   -Admin 'never' -DenyUac -Terminal 'wt.exe'
    $dirs.fallback = New-TestCopy -Folder 'fallback' -Admin 'afterUac' -Terminal 'no-such-terminal.exe'
    $dirs.crash    = New-TestCopy -Folder 'crash'    -Admin 'afterUac' -Ending "throw 'boom'"
    $dirs.loop     = New-TestCopy -Folder 'loop'     -Admin 'never'
    $dirs.zip      = New-TestCopy -Folder 'zip'      -Admin 'always'
    Remove-Item -LiteralPath (Join-Path $dirs.zip 'Fix-RealtekAPO.ps1')
    $runs = @{}
    foreach ($name in @($dirs.Keys)) { $runs[$name] = Start-Launcher $dirs[$name] }

    # Whichever language is not the default here, so that ignoring it shows.
    $systemLanguage = if ((Get-Culture).Name -like 'pt*') { 'pt' } else { 'en' }
    $otherLanguage  = if ($systemLanguage -eq 'pt') { 'en' } else { 'pt' }
    foreach ($language in $systemLanguage, $otherLanguage) {
        $dirs[$language] = New-TestCopy -Folder "language-$language" -Admin 'afterUac'
        $runs[$language] = Start-Hidden (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') `
            "-NoProfile -ExecutionPolicy Bypass -File `"$($dirs[$language])\Fix-RealtekAPO.ps1`" -Language $language"
    }

    $results = @{}
    foreach ($name in @($runs.Keys)) { $results[$name] = Wait-Result $runs[$name] }

    foreach ($folder in $folders) {
        $r = $results[$folder]; $got = Get-Record $dirs[$folder] -WaitSeconds 10
        Write-Check ($r.Exit -eq 0 -and $got -match "relaunched=True asks=True language=$systemLanguage policy=Bypass") "opens as administrator, folder: $folder" "exit $($r.Exit), '$got': $($r.Output)"
    }
    Write-Check (-not (Test-WindowStaysOpen $dirs.plain)) 'the window closes when the tool ends normally'

    $r = $results.admin; $got = Get-Record $dirs.admin
    Write-Check ($r.Exit -eq 0 -and $got -match 'relaunched=False asks=True') 'already administrator: no second window' "'$got': $($r.Output)"

    foreach ($language in $systemLanguage, $otherLanguage) {
        $got = Get-Record $dirs[$language] -WaitSeconds 10
        Write-Check ($got -match "relaunched=True asks=False language=$language") "-Language $language is respected and not asked again" "'$got'"
    }

    $r = $results.denied
    Write-Check ($r.Exit -eq 1 -and -not (Get-Record $dirs.denied) -and $r.Output -match 'not granted|nao foi concedida') 'explains a refused UAC prompt' "exit $($r.Exit): $($r.Output)"
    $prompts = @(Get-Content -LiteralPath (Join-Path $dirs.denied 'prompts.txt')).Count
    Write-Check ($prompts -eq 1) 'a refused UAC prompt is not asked again' "asked $prompts times"

    $got = Get-Record $dirs.fallback -WaitSeconds 10
    Write-Check ($got -match 'relaunched=True asks=True') 'uses the PowerShell window if Windows Terminal does not open' "'$got': $($results.fallback.Output)"

    Write-Check (Test-WindowStaysOpen $dirs.crash) 'the window stays open when the tool crashes'

    # The elevated copy may not see the file, as in a drive of another session.
    $info = New-Object Diagnostics.ProcessStartInfo (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'), (Get-ElevatedArguments (Join-Path $work 'gone\Fix-RealtekAPO.ps1'))
    $info.UseShellExecute = $true; $info.WindowStyle = 'Hidden'
    $process = [Diagnostics.Process]::Start($info)
    $closed  = $process.WaitForExit(6000)
    if (-not $closed) { $process.Kill() }
    Write-Check (-not $closed) 'the window stays open when the script cannot be opened'

    $got = Get-ElevatedArguments "Z:\My tools\Fix-RealtekAPO.ps1" -NetworkDrive "\\server\share$([char]0)"
    Write-Check ($got.Contains("& '\\server\share\My tools\Fix-RealtekAPO.ps1'")) 'a network drive becomes its network path' $got
    $got = Get-ElevatedArguments 'C:\My tools\Fix-RealtekAPO.ps1'
    Write-Check ($got.Contains("& 'C:\My tools\Fix-RealtekAPO.ps1'")) 'a local path stays as it is' $got

    $open    = Test-WindowStaysOpen $dirs.loop
    $started = @(Get-Content -LiteralPath (Join-Path $dirs.loop 'pids.txt')).Count
    Write-Check ($open -and $started -eq 2 -and -not (Get-Record $dirs.loop)) 'still not administrator: explains it once, no loop' "open: $open, copies started: $started"

    if ($WithTerminal) {
        $wt = (Get-Command wt.exe -CommandType Application | Select-Object -First 1).Source
        foreach ($folder in 'with space (1)', "a & b's; 100% ^x! [y]") {
            $dir = New-TestCopy -Folder "wt\$folder" -Admin 'afterUac' -Terminal $wt -Ending 'Start-Sleep -Seconds 1; $env:WT_SESSION | Set-Content -LiteralPath (Join-Path $PSScriptRoot ''session.txt''); exit 0'
            [void](Wait-Result (Start-Launcher $dir))
            $got = Get-Record $dir -WaitSeconds 20
            $closed = -not (Test-WindowStaysOpen $dir)
            $session = Get-Content -LiteralPath (Join-Path $dir 'session.txt') -ErrorAction SilentlyContinue
            Write-Check ($got -match 'relaunched=True asks=True .*policy=Bypass' -and $session -and $closed) "runs inside Windows Terminal and closes, folder: $folder" "'$got', session '$session', closed: $closed"
        }
    }

    $r = $results.zip
    Write-Check ($r.Exit -eq 1 -and $r.Output -match 'Extract the whole' -and $r.Output -match 'Extraia o') 'explains a missing .ps1 (opened inside the .zip)' $r.Output
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Host ''
if ($script:Failures -eq 0) { Write-Host 'All checks passed.' -ForegroundColor Green; exit 0 }
Write-Host ("{0} check(s) failed." -f $script:Failures) -ForegroundColor Red
exit 1
