<#
.SYNOPSIS
    Draws the menu, the diagnosis and the device list with made-up devices and
    checks what they tell the user, in windows from 40 to 160 columns wide. Nothing
    on the machine is changed.

.PARAMETER Show
    Also prints every screen, to look at the layout.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Interface.ps1 -Show
#>
[CmdletBinding()]
param([switch]$Show)

$ErrorActionPreference = 'Stop'
$failures = 0
$source   = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'Fix-RealtekAPO.ps1'))
$entry    = $source.IndexOf('#  ENTRY POINT')
if ($entry -lt 0) { throw 'entry point marker not found' }

# Everything above the entry point only defines functions and settings.
. ([scriptblock]::Create($source.Substring(0, $entry)))

# --- stand-ins: the screen is collected as text, and the machine is made up -----
$script:Screen = New-Object Text.StringBuilder
function Write-Host {
    param($Object = '', [switch]$NoNewline, $ForegroundColor)
    [void]$script:Screen.Append("$Object")
    if (-not $NoNewline) { [void]$script:Screen.Append("`n") }
}
function Clear-Host { }
function Get-ScreenWidth { return $script:Width }
function Wait-Menu { }
function Read-Host { param($Prompt) return $script:Answer }
function Get-ClsidDll { param($Clsid) return 'C:\x\RtkIntU642.dll' }
function Get-BlockStatus { param($Endpoint, $ServiceName) return $Endpoint.TestBlocked }
function Get-AudioEndpoints { return $script:Devices }

function New-Device {
    param([string]$Name, [string]$Device, [string]$Path, [string]$Kind = 'Render', [int]$State = 1,
          [switch]$Native, [switch]$Dirty, [switch]$Blocked)
    $chain = [ordered]@{}
    if ($Dirty) { $chain['x'] = [pscustomobject]@{ LabelKey = 'ep.fxSfx'; Clsids = @('{905399BE-0000}'); Owners = @('Realtek') } }
    return [pscustomobject]@{
        Kind = $Kind; Guid = '{00000000-1111}'; Name = $Name; DeviceName = $Device; DevicePath = $Path; State = $State
        IsActive = ($State -eq 1); HasFx = $true; Chain = $chain; HasRealtek = [bool]($Dirty -or $Native)
        IsRealtekNative = [bool]$Native; IsContaminated = [bool]$Dirty; TestBlocked = [bool]$Blocked
    }
}

function Get-Screen {
    param([scriptblock]$Draw, [string]$Title)
    [void]$script:Screen.Clear()
    [void](& $Draw)
    $text = $script:Screen.ToString()
    if ($Show) { [Console]::Out.WriteLine("`n######## $Title ########"); [Console]::Out.Write($text) }
    return $text
}

function Test-That {
    param([bool]$Ok, [string]$Name, [string]$Detail = '')
    if ($Ok) { [Console]::Out.WriteLine("  [ok]   $Name"); return }
    $script:failures++
    [Console]::Out.WriteLine("  [FAIL] $Name`n$Detail")
}

$service  = [pscustomobject]@{ Name = 'RtkAudioUniversalService'; DisplayName = 'Realtek Audio'; State = 'Running'; StartMode = 'Auto' }
$stopped  = [pscustomobject]@{ Name = 'RtkAudioUniversalService'; DisplayName = 'Realtek Audio'; State = 'Stopped'; StartMode = 'Auto' }
$speakers = New-Device 'Speakers' 'Realtek(R) Audio' '{1}.HDAUDIO\FUNC_01&VEN_10EC&DEV_0294' -Native
$headset  = @{ Name = 'Headphones'; Device = 'Razer BlackShark V2 Pro'; Path = '{1}.USB\VID_1532&PID_0555' }
$watch    = @{ Name = 'Headset'; Device = 'A Bluetooth watch with a very long name Hands-Free'; Path = '{1}.BTHHFENUM\BTHHFPAUDIO\A'; State = 8 }

$cases = @(
    @{ Name = 'nothing wrong, no blocks'; Service = $service; Text = 'verdict.clean';        Advice = 'verdict.adviseLater';     Pick = ''
       Devices = @($speakers, (New-Device @headset)) }
    @{ Name = 'one affected';             Service = $service; Text = 'verdict.affectedOne';  Advice = 'verdict.adviseBlock';     Pick = '3'
       Devices = @($speakers, (New-Device @headset -Dirty)) }
    @{ Name = 'two affected, one off';    Service = $service; Text = 'verdict.affectedMany'; Advice = 'verdict.adviseBlock';     Pick = '3'
       Devices = @($speakers, (New-Device @headset -Dirty), (New-Device @watch -Dirty)) }
    @{ Name = 'block did not hold';       Service = $service; Text = 'verdict.affectedOne';  Advice = 'verdict.adviseNotHeld';   Pick = ''
       Devices = @($speakers, (New-Device @headset -Dirty -Blocked)) }
    @{ Name = 'blocked, service idle';    Service = $stopped; Text = 'verdict.protected';    Advice = '';                        Pick = ''
       Devices = @($speakers, (New-Device @headset -Blocked)) }
    @{ Name = 'blocked, service running';   Service = $service; Text = 'verdict.protected';    Advice = '';                        Pick = ''
       Devices = @($speakers, (New-Device @headset -Blocked), (New-Device @watch -Blocked)) }
    @{ Name = 'affected, service gone';   Service = $null;    Text = 'verdict.affectedOne';  Advice = 'verdict.adviseClean';     Pick = '2'
       Devices = @($speakers, (New-Device @headset -Dirty)) }
    @{ Name = 'no Realtek service';       Service = $null;    Text = 'verdict.noService';    Advice = 'verdict.adviseNoService'; Pick = ''
       Devices = @(New-Device @headset) }
)

function Join-Line {
    # Undoes the wrapping, to look for a sentence whatever the window width.
    param([string]$Text)
    return ($Text -replace '\s+', ' ')
}

function Get-TooWide {
    param([string]$Text)
    return @($Text -split "`n" | Where-Object { $_.Length -gt $script:Width })
}

$widths = 39, 59, 79, 119, 159
foreach ($language in 'en', 'pt') {
    $script:Language = $language
    foreach ($case in $cases) {
        $script:Devices = $case.Devices
        $affected = @($case.Devices | Where-Object { $_.IsContaminated }).Count
        $verdict  = Get-Text $case.Text @($affected)
        $advice   = if ($case.Advice) { Get-Text $case.Advice } else { '' }
        $problems = @()

        foreach ($width in $widths) {
            $script:Width = $width
            $menu = Get-Screen -Title "$language menu, $width columns: $($case.Name)" -Draw { Show-Menu -Service $case.Service -Summary (Get-Summary -Service $case.Service) }
            $diag = Get-Screen -Title "$language diagnosis, $width columns: $($case.Name)" -Draw { Show-Diagnosis -Service $case.Service -Endpoints $case.Devices }

            $marked = @([regex]::Matches($menu, '(?m)^  > \[(\d)\]') | ForEach-Object { $_.Groups[1].Value }) -join ','
            foreach ($drawn in $menu, $diag) {
                $line = Join-Line $drawn
                if (-not ($line.Contains($verdict) -and $line.Contains($advice))) { $problems += "${width}: verdict missing`n$drawn" }
                foreach ($wide in (Get-TooWide $drawn)) { $problems += "${width}: too wide: $wide" }
            }
            if ($marked -ne $case.Pick) { $problems += "${width}: option '$marked' marked instead of '$($case.Pick)'" }
            if ($width -ge 119 -and $diag.Contains('...')) { $problems += "${width}: text cut with room to spare`n$diag" }
        }
        Test-That ($problems.Count -eq 0) "$language, $($case.Name)" ($problems -join "`n")
    }

    $script:Devices = @($speakers, (New-Device @headset -Blocked), (New-Device @watch -Dirty))
    $script:Answer  = '2'
    $problems = @()
    foreach ($width in $widths) {
        $script:Width = $width
        $list = Get-Screen -Title "$language device list, $width columns" -Draw { $script:Chosen = @(Select-Endpoints -Endpoints $script:Devices -ServiceName 'x') }
        if ($script:Chosen.Count -ne 1 -or $script:Chosen[0].Name -ne 'Headset' -or $list -match 'Speakers' -or (Get-TooWide $list)) { $problems += "${width}:`n$list" }
    }
    Test-That ($problems.Count -eq 0) "$language, the number picked is the device shown, Realtek left out" ($problems -join "`n")

    $problems = @()
    foreach ($width in $widths) {
        $script:Width = $width
        $about = Get-Screen -Title "$language about, $width columns" -Draw { Show-About }
        # The registry path is kept in one piece, so that it can be copied.
        foreach ($wide in (Get-TooWide $about | Where-Object { $_ -notmatch 'HKLM|FxProperties' })) { $problems += "${width}: $wide" }
    }
    Test-That ($problems.Count -eq 0) "$language, long texts fit" ($problems -join "`n")
}

[Console]::Out.WriteLine('')
if ($failures -eq 0) { [Console]::Out.WriteLine('All checks passed.'); exit 0 }
[Console]::Out.WriteLine("$failures check(s) failed.")
exit 1
