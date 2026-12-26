<#
.SYNOPSIS
    Draws the screens with made-up devices, presses made-up keys and checks what
    the user sees and what each key does, in windows from 40 to 160 columns wide.
    Everything that changes the machine is replaced, so nothing is touched.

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

$realReadKey = ${function:Read-Key}   # replaced below, and tested on its own at the end

# --- stand-ins: the screen is collected as text, and the machine is made up -----
$script:Screen = New-Object Text.StringBuilder
$script:Width  = 119
$script:Height = 40
$script:Keys   = New-Object Collections.Queue
$script:Calls  = @()

function Write-Host {
    param($Object = '', [switch]$NoNewline, $ForegroundColor, $BackgroundColor)
    [void]$script:Screen.Append("$Object")
    if (-not $NoNewline) { [void]$script:Screen.Append("`n") }
}
function Clear-Host { [void]$script:Screen.Clear() }
function Get-ScreenWidth { return $script:Width }
function Get-ScreenHeight { return $script:Height }
function Wait-Menu { }
function Read-Host { param($Prompt) return $script:Answer }
function Get-ClsidDll { param($Clsid) return 'C:\x\RtkIntU642.dll' }
function Get-BlockStatus { param($Endpoint, $ServiceName) return $Endpoint.TestBlocked }
function Get-AudioEndpoints { return $script:Devices }

function Test-KeyInput { return $script:HasKeys }
function Clear-KeyBuffer { }
function Set-CursorVisible { param($Visible) }
function Read-Key {
    if ($script:Keys.Count -eq 0) { throw 'end of keys' }
    $name = $script:Keys.Dequeue()
    if ($name -eq 'Resize') { return $null }
    $char = if ($name.Length -eq 1) { $name[0] } else { [char]0 }
    $key  = if ($name -match '^\d$') { "D$name" } else { $name }
    return New-Object ConsoleKeyInfo($char, [ConsoleKey]$key, $false, $false, $false)
}
function Get-CursorRow { return @($script:Screen.ToString() -split "`n").Count - 1 }
function Move-CursorUp {
    # Erases what is about to be written again, so a wrong line count shows up.
    param([int]$Lines)
    $kept = @($script:Screen.ToString().TrimEnd("`n") -split "`n")
    $kept = @($kept | Select-Object -First ($kept.Count - $Lines))
    [void]$script:Screen.Clear()
    [void]$script:Screen.Append(($kept -join "`n") + "`n")
    return $true
}

# The actions on Windows: only written down.
function Get-Service { param($Name) return [pscustomobject]@{ Status = 'Running' } }
function Get-CimInstance { return [pscustomobject]@{ StartMode = 'Auto' } }
function Start-Sleep { }
function Stop-Service { param($Name, [switch]$Force) $script:Calls += 'stop' }
function Start-Service { param($Name) $script:Calls += 'start' }
function Set-Service { param($Name, $StartupType) $script:Calls += "$StartupType" }
function Restart-AudioService { param([switch]$Ask) return $true }
function Enable-ServiceSid { param($ServiceName) return $true }
function Backup-Endpoint { param($Endpoint) $script:Calls += "backup $($Endpoint.Name)"; return $script:BackupWorks }
function Invoke-EndpointCleanup { param($Endpoint) $Endpoint.IsContaminated = $false; return $true }
function Set-EndpointBlock { param($Endpoint, $ServiceName) $Endpoint.TestBlocked = $true; return $true }

function New-Device {
    param([string]$Name, [string]$Device, [string]$Path, [string]$Kind = 'Render', [int]$State = 1,
          [switch]$Native, [switch]$Dirty, [switch]$Blocked)
    $chain = [ordered]@{}
    if ($Dirty) { $chain['x'] = [pscustomobject]@{ LabelKey = 'ep.fxSfx'; Clsids = @('{905399BE-0000}'); Owners = @('Realtek') } }
    return [pscustomobject]@{
        Kind = $Kind; Guid = "{00000000-$Name}"; Name = $Name; DeviceName = $Device; DevicePath = $Path; State = $State
        IsActive = ($State -eq 1); HasFx = $true; Chain = $chain; HasRealtek = [bool]($Dirty -or $Native)
        IsRealtekNative = [bool]$Native; IsContaminated = [bool]$Dirty; TestBlocked = [bool]$Blocked
    }
}

function Get-Screen {
    # What is on the screen after the keys. Running out of them is the normal end.
    param([scriptblock]$Draw, [string]$Title, [string[]]$Press = @())
    [void]$script:Screen.Clear()
    $script:Keys   = New-Object Collections.Queue (, $Press)
    $script:Result = $null
    try { $script:Result = @(& $Draw) } catch { if ("$_" -ne 'end of keys') { throw } }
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

$script:HasKeys     = $true
$script:BackupWorks = $true

# Pick: the option that solves the problem, where the menu starts.
$cases = @(
    @{ Name = 'nothing wrong, no blocks'; Service = $service; Text = 'verdict.clean';        Advice = 'verdict.adviseLater';     Pick = '1'
       Devices = @($speakers, (New-Device @headset)) }
    @{ Name = 'one affected';             Service = $service; Text = 'verdict.affectedOne';  Advice = 'verdict.adviseBlock';     Pick = '3'
       Devices = @($speakers, (New-Device @headset -Dirty)) }
    @{ Name = 'two affected, one off';    Service = $service; Text = 'verdict.affectedMany'; Advice = 'verdict.adviseBlock';     Pick = '3'
       Devices = @($speakers, (New-Device @headset -Dirty), (New-Device @watch -Dirty)) }
    @{ Name = 'block did not hold';       Service = $service; Text = 'verdict.affectedOne';  Advice = 'verdict.adviseNotHeld';   Pick = '7'
       Devices = @($speakers, (New-Device @headset -Dirty -Blocked)) }
    @{ Name = 'blocked, service idle';    Service = $stopped; Text = 'verdict.clean';        Advice = 'verdict.protectedCount'; Pick = '1'
       Devices = @($speakers, (New-Device @headset -Blocked)) }
    @{ Name = 'blocked, service running';   Service = $service; Text = 'verdict.clean';        Advice = 'verdict.protectedCount'; Pick = '1'
       Devices = @($speakers, (New-Device @headset -Blocked), (New-Device @watch -Blocked)) }
    @{ Name = 'affected, service gone';   Service = $null;    Text = 'verdict.affectedOne';  Advice = 'verdict.adviseClean';     Pick = '2'
       Devices = @($speakers, (New-Device @headset -Dirty)) }
    @{ Name = 'no Realtek service';       Service = $null;    Text = 'verdict.noService';    Advice = 'verdict.adviseNoService'; Pick = '1'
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
$arrow  = [regex]::Escape($script:ArrowChar)
foreach ($language in 'en', 'pt') {
    $script:Language = $language
    foreach ($case in $cases) {
        $script:Devices = $case.Devices
        $affected = @($case.Devices | Where-Object { $_.IsContaminated }).Count
        $blocked  = @($case.Devices | Where-Object { $_.TestBlocked }).Count
        $verdict  = Get-Text $case.Text @($affected)
        $advice   = Get-Text $case.Advice @($blocked)
        $readMenu = { Read-Menu -Service $case.Service -Summary (Get-Summary -Service $case.Service) }
        $problems = @()

        foreach ($width in $widths) {
            $script:Width = $width
            $menu = Get-Screen -Title "$language menu, $width columns: $($case.Name)" -Draw $readMenu
            $diag = Get-Screen -Title "$language devices, $width columns: $($case.Name)" -Draw { Invoke-Diagnosis -Service $case.Service }
            $more = Get-Screen -Title "$language details, $width columns: $($case.Name)" -Draw { Invoke-Diagnosis -Service $case.Service } -Press 'D'

            foreach ($drawn in $menu, $diag) {
                $line = Join-Line $drawn
                if (-not ($line.Contains($verdict) -and $line.Contains($advice))) { $problems += "${width}: verdict missing`n$drawn" }
            }
            foreach ($wide in (Get-TooWide ($menu + $diag + $more))) { $problems += "${width}: too wide: $wide" }
            if ($affected -and -not $more.Contains('{905399BE-0000}')) { $problems += "${width}: CLSID missing`n$more" }
            if ($width -ge 119 -and $diag.Contains('...')) { $problems += "${width}: text cut with room to spare`n$diag" }

            # Whoever only presses ENTER ends up on the option that solves it.
            [void](Get-Screen -Draw $readMenu -Press 'Enter' -Title "$language menu, ENTER: $($case.Name)")
            if ("$script:Result" -ne $case.Pick) { $problems += "${width}: ENTER chose '$script:Result' instead of '$($case.Pick)'" }
        }
        Test-That ($problems.Count -eq 0) "$language, $($case.Name)" ($problems -join "`n")
    }

    $problems = @()
    foreach ($width in $widths) {
        $script:Width = $width
        $about = Get-Screen -Title "$language about, $width columns" -Draw { Show-About }
        # The registry path is kept in one piece, so that it can be copied.
        foreach ($wide in (Get-TooWide $about | Where-Object { $_ -notmatch 'HKLM|FxProperties' })) { $problems += "${width}: $wide" }
    }
    Test-That ($problems.Count -eq 0) "$language, long texts fit" ($problems -join "`n")
}

# --- what each key does ---------------------------------------------------------
$script:Width   = 99
$script:Devices = @($speakers, (New-Device @headset -Dirty))
foreach ($try in @(
    @{ Keys = @('Enter');                                    Want = '3'; Name = 'ENTER takes the recommended option' }
    @{ Keys = 'UpArrow', 'Enter';                            Want = '1'; Name = 'the arrow moves up' }
    @{ Keys = 'End', 'DownArrow', 'Enter';                   Want = '1'; Name = 'the arrow goes around the end' }
    @{ Keys = '4', 'Enter';                                  Want = '4'; Name = 'a number, then ENTER' }
    @{ Keys = @('4');                                        Want = '';  Name = 'a number alone does nothing' }
    @{ Keys = '9', 'Enter';                                  Want = '9'; Name = 'a number of the second group' }
    @{ Keys = 'DownArrow', 'DownArrow', 'Enter';             Want = '2'; Name = 'the arrow crosses to the second group' }
    @{ Keys = 'Escape', 'Enter';                             Want = '3'; Name = 'ESC does nothing' }
    @{ Keys = 'M', 'Enter';                                  Want = '3'; Name = 'an unknown key does nothing' }
    @{ Keys = '4', 'Resize', 'Enter';                        Want = '4'; Name = 'resizing keeps the current row' }
)) {
    $text = Get-Screen -Title $try.Name -Press $try.Keys -Draw { Read-Menu -Service $service -Summary (Get-Summary -Service $service) }
    $ok   = "$script:Result" -eq $try.Want -and [regex]::Matches($text, $arrow).Count -eq 1
    Test-That $ok "menu: $($try.Name)" "got '$script:Result'`n$text"
}

$script:Width = 99
foreach ($width in 39, 99) {
    foreach ($try in @(
        @{ Keys = @('Enter');                       Want = 'Headset';            Name = 'the affected one starts checked' }
        @{ Keys = 'Spacebar', 'Enter';              Want = 'Headphones,Headset'; Name = 'SPACE checks another one' }
        @{ Keys = 'T', 'Enter';                     Want = 'Headphones,Headset'; Name = 'T checks all' }
        @{ Keys = 'T', 'T', 'Enter';                Want = '';                   Name = 'nothing checked does not go on' }
        @{ Keys = 'T', 'Escape';                    Want = '';                   Name = 'ESC cancels' }
        @{ Keys = 'Spacebar', 'Resize', 'Enter';    Want = 'Headphones,Headset'; Name = 'resizing keeps what is checked' }
    )) {
        $script:Width   = $width
        $script:Devices = @($speakers, (New-Device @headset -Blocked), (New-Device @watch -Dirty))
        $text = Get-Screen -Title "$($try.Name), $width columns" -Press $try.Keys -Draw {
            Select-Endpoints -Endpoints $script:Devices -ServiceName 'x' -HeaderText 'X' -IntroText 'Y' }
        $got  = @($script:Result | ForEach-Object { $_.Name }) -join ','
        Test-That ($got -eq $try.Want -and $text -notmatch 'Speakers' -and -not (Get-TooWide $text)) "devices, $width columns: $($try.Name)" "got '$got'`n$text"
    }
}

# Nothing may be hidden: every option is on the screen, down to 25 lines.
foreach ($language in 'en', 'pt') {
    $script:Language = $language
    foreach ($height in 25, 30) {
        $script:Width, $script:Height = 79, $height
        $script:Devices = @($speakers, (New-Device @headset -Dirty))
        $text  = Get-Screen -Title "$language menu, $height lines" -Draw { Read-Menu -Service $service -Summary (Get-Summary -Service $service) }
        $shown = @([regex]::Matches($text, '(?m)^  . (\d)  ') | ForEach-Object { $_.Groups[1].Value }) -join ''
        $lines = @($text -split "`n").Count
        Test-That ($shown -eq '1342567890' -and $lines -le $height) "$language menu: every option in $height lines" "$shown, $lines lines`n$text"
    }
}

# More devices than the window can show.
$script:Height  = 24
$script:Width   = 99
$script:Devices = @(1..20 | ForEach-Object { New-Device "Device $_" 'USB' '{1}.USB\VID_1' })
$text = Get-Screen -Title 'long list' -Press (@('DownArrow') * 18) -Draw {
    Select-Endpoints -Endpoints $script:Devices -ServiceName 'x' -HeaderText 'X' -IntroText 'Y' }
Test-That ($text -match "$arrow \[ \] \S+ +Device 19 " -and $text -match '/ 20' -and $text -notmatch 'Device 1 ' -and @($text -split "`n").Count -le $script:Height) 'devices: a long list scrolls' $text
$script:Height = 40

# Chinese, Japanese and Korean characters take two columns. A row that is wider than the
# window wraps, and then the list cannot be drawn again in place.
$katakana = -join [char[]](0x30B9, 0x30D4, 0x30FC, 0x30AB, 0x30FC)
$hangul   = -join [char[]](0xD5E4, 0xB4DC, 0xC14B)
$emoji    = [char]::ConvertFromUtf32(0x1F3A7)
Test-That ((Get-TextWidth $katakana) -eq 10 -and (Get-TextWidth $hangul) -eq 6 -and (Get-TextWidth $emoji) -eq 2 -and (Get-TextWidth 'Fone (R)') -eq 8) 'wide characters: measured in columns'
$cells = @(0..12 | ForEach-Object { $width = $_; $katakana, "$emoji$hangul", 'Headphones' | ForEach-Object { Get-TextWidth (Format-Cell $_ $width) } | Where-Object { $_ -ne $width } })
Test-That ($cells.Count -eq 0) 'wide characters: a cell always has the width asked for'
foreach ($width in 39, 59, 99) {
    $script:Width   = $width
    $script:Devices = @((New-Device $katakana ($hangul * 12) '{1}.USB\VID_1'), (New-Device "$emoji Headset" ($katakana * 9) '{1}.USB\VID_1' -Dirty))
    $text = Get-Screen -Title "wide characters, $width columns" -Press 'DownArrow', 'DownArrow' -Draw {
        Select-Endpoints -Endpoints $script:Devices -ServiceName 'x' -HeaderText 'X' -IntroText 'Y' }
    $wide = @($text -split "`n" | Where-Object { (Get-TextWidth $_) -gt $width })
    Test-That ($wide.Count -eq 0 -and $text.Contains($katakana)) "wide characters: the device list fits $width columns" $text
}
$script:Width = 99

$script:HasKeys = $false
$script:Answer  = '2'
$script:Devices = @($speakers, (New-Device @headset -Blocked), (New-Device @watch -Dirty))
$text = Get-Screen -Title 'numbers' -Draw { Select-Endpoints -Endpoints $script:Devices -ServiceName 'x' -HeaderText 'X' -IntroText 'Y' }
Test-That ($script:Result.Count -eq 1 -and $script:Result[0].Name -eq 'Headset') 'devices: typed numbers where keys cannot be read' $text
$script:Answer  = '4'
$text = Get-Screen -Title 'typed option' -Draw { Read-Menu -Service $service -Summary (Get-Summary -Service $service) }
Test-That ("$script:Result" -eq '4') 'menu: typed option where keys cannot be read' $text
$script:HasKeys = $true
$script:Answer  = ''

foreach ($try in @(
    @{ Keys = @('Enter');      Want = '';                Name = 'a stray ENTER only goes back' }
    @{ Keys = '1', 'Enter';    Want = 'stop,Disabled';   Name = 'disable' }
    @{ Keys = '2', 'Enter';    Want = 'Automatic,start'; Name = 're-enable' }
    @{ Keys = '3', 'Enter';    Want = 'stop';            Name = 'just stop' }
    @{ Keys = '1', 'Escape';   Want = '';                Name = 'ESC only goes back' }
)) {
    $script:Calls = @()
    $text = Get-Screen -Title "service: $($try.Name)" -Press $try.Keys -Draw { Invoke-ServiceControl -Service $service }
    Test-That (($script:Calls -join ',') -eq $try.Want) "service: $($try.Name)" "did '$($script:Calls -join ',')'`n$text"
}

foreach ($works in $true, $false) {
    $script:Language    = 'pt'
    $script:BackupWorks = $works
    $script:Calls       = @()
    $script:Devices     = @($speakers, (New-Device @headset -Dirty), (New-Device @watch -Dirty))
    $text = Get-Screen -Title "block, backup works: $works" -Press 'Enter' -Draw { Invoke-Block -Service $service }
    $want = if ($works) { Get-Text 'block.doneMany' @(2) } else { Get-Text 'result.failed' @(2, 2) }
    $untouched = @($script:Devices | Where-Object { $_.TestBlocked }).Count -eq 0
    Test-That ($text.Contains($want) -and $untouched -ne $works) "block: the end tells the truth (backup works: $works)" $text
}

$script:Language = 'pt'
[void](Get-Screen -Title 'language' -Press 'UpArrow', 'Enter' -Draw { Select-Language })
Test-That ($script:Language -eq 'en') 'language: the arrow and ENTER choose it'

# The real Read-Key: the size of the window changes while it waits for a key.
function Test-KeyPressed { return $false }
# Only the wait after a change is allowed to go on.
function Start-Sleep { param($Milliseconds) if ($script:Resize) { & $script:Resize; $script:Resize = $null } elseif ($Milliseconds -lt 100) { throw 'still waiting for a key' } }
foreach ($side in 'Width', 'Height') {
    $script:Width, $script:Height = 99, 30
    $script:Resize = { Set-Variable -Name $side -Value 24 -Scope Script }
    $answer = 'nothing'
    try { $answer = & $realReadKey } catch { $answer = "$_" }
    Test-That ($null -eq $answer) "the screen is drawn again when the $($side.ToLower()) of the window changes" "got '$answer'"
}

[Console]::Out.WriteLine('')
if ($failures -eq 0) { [Console]::Out.WriteLine('All checks passed.'); exit 0 }
[Console]::Out.WriteLine("$failures check(s) failed.")
exit 1
