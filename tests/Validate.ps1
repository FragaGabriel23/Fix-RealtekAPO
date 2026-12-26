<#
.SYNOPSIS
    Static checks for Fix-RealtekAPO.ps1. Run after every change.

.DESCRIPTION
    The tool is parsed, never executed or dot-sourced, so these checks are safe
    on any machine, Windows or not, elevated or not. They catch the mistakes this
    project has actually made:

      - a syntax error
      - a function deleted by accident while editing a neighbour (the script
        still parses; the call only fails at run time)
      - a message missing its English or Portuguese text, or the two languages
        disagreeing on {0}-style placeholders
      - a message key used in code but never defined, or defined but never used
      - non-ASCII characters (Windows PowerShell 5.1 reads a BOM-less script as
        ANSI and mangles them)
      - colors that cannot be read in some Windows Terminal theme
      - the version in the script disagreeing with the top of CHANGELOG.md
      - the launcher missing, not ASCII, not CRLF (cmd.exe can misread labels in
        LF files), or pointing at a script that does not exist

    Exit code 0 means every check passed.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate.ps1
#>
[CmdletBinding()]
param(
    [string]$Root
)

$ErrorActionPreference = 'Stop'

# Not a parameter default: Windows PowerShell 5.1 leaves $PSScriptRoot empty there
# when a script with [CmdletBinding()] is started with -File.
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$script:Failures = 0

function Write-Check {
    param([bool]$Ok, [string]$Name, [string]$Detail = '')
    if ($Ok) {
        Write-Host ("  [ok]   {0}" -f $Name) -ForegroundColor Green
    } else {
        $script:Failures++
        Write-Host ("  [FAIL] {0}" -f $Name) -ForegroundColor Red
        if ($Detail) { Write-Host ("         {0}" -f $Detail) -ForegroundColor Yellow }
    }
}

function Get-Ast {
    param([System.Management.Automation.Language.Ast]$Node, [type]$Type)
    @($Node.FindAll({ param($n) $n -is $Type }.GetNewClosure(), $true))
}

$scriptPath    = Join-Path $Root 'Fix-RealtekAPO.ps1'
$changelogPath = Join-Path $Root 'CHANGELOG.md'

$tFunction = [System.Management.Automation.Language.FunctionDefinitionAst]
$tCommand  = [System.Management.Automation.Language.CommandAst]
$tAssign   = [System.Management.Automation.Language.AssignmentStatementAst]
$tString   = [System.Management.Automation.Language.StringConstantExpressionAst]

# ------------------------------------------------------------------------------
Write-Host ''
Write-Host 'Fix-RealtekAPO.ps1' -ForegroundColor Cyan

$tokens = $null; $parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
Write-Check ($parseErrors.Count -eq 0) 'parses without errors' `
    (($parseErrors | Select-Object -First 5 | ForEach-Object {
        "line $($_.Extent.StartLineNumber): $($_.Message)" }) -join ' | ')

$functions = @(Get-Ast $ast $tFunction | ForEach-Object { $_.Name })
$duplicates = @($functions | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
Write-Check ($duplicates.Count -eq 0) ("{0} functions, none defined twice" -f $functions.Count) ($duplicates -join ', ')

# Windows-only cmdlets are listed so the check also passes on Linux / macOS.
$windowsOnly = @('Get-CimInstance', 'Get-Service', 'Set-Service', 'Start-Service',
                 'Stop-Service', 'Restart-Service')
$aliases     = @('T')   # Set-Alias T Get-Text, created at run time
$builtin     = @(Get-Command -CommandType Cmdlet, Function, Alias -ErrorAction SilentlyContinue |
                 ForEach-Object { $_.Name })
$called      = @(Get-Ast $ast $tCommand | ForEach-Object { $_.GetCommandName() } |
                 Where-Object { $_ } | Sort-Object -Unique)
$undefined   = @($called | Where-Object {
    $functions   -notcontains $_ -and $builtin -notcontains $_ -and
    $windowsOnly -notcontains $_ -and $aliases -notcontains $_ -and $_ -notmatch '\.exe$'
})
Write-Check ($undefined.Count -eq 0) 'every command it calls exists' ($undefined -join ', ')

# --- messages ------------------------------------------------------------------
$assignment = @(Get-Ast $ast $tAssign | Where-Object { $_.Left.Extent.Text -eq '$script:Messages' }) | Select-Object -First 1
if (-not $assignment) {
    Write-Check $false 'message table found' '$script:Messages = @{ ... } not found'
} else {
    $table    = $assignment.Find({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
    $messages = @{}
    foreach ($pair in $table.KeyValuePairs) {
        $inner = $pair.Item2.Find({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
        $entry = @{}
        if ($inner) {
            foreach ($lang in $inner.KeyValuePairs) {
                $value = $lang.Item2.Find({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true)
                $entry[$lang.Item1.Value] = if ($value) { $value.Value } else { $null }
            }
        }
        $messages[$pair.Item1.Value] = $entry
    }

    $incomplete = @(); $placeholderMismatch = @()
    foreach ($key in $messages.Keys) {
        $entry = $messages[$key]
        foreach ($lang in 'en', 'pt') {
            if ([string]::IsNullOrWhiteSpace($entry[$lang])) { $incomplete += "$key/$lang" }
        }
        if ($entry['en'] -and $entry['pt']) {
            $en = (@([regex]::Matches($entry['en'], '\{\d+[^}]*\}') | ForEach-Object { $_.Value }) | Sort-Object -Unique) -join ','
            $pt = (@([regex]::Matches($entry['pt'], '\{\d+[^}]*\}') | ForEach-Object { $_.Value }) | Sort-Object -Unique) -join ','
            if ($en -ne $pt) { $placeholderMismatch += "$key (en: $en / pt: $pt)" }
        }
    }
    Write-Check ($incomplete.Count -eq 0) ("{0} messages, all with English and Portuguese" -f $messages.Count) ($incomplete -join ', ')
    Write-Check ($placeholderMismatch.Count -eq 0) 'placeholders match between languages' ($placeholderMismatch -join ' | ')

    # Keys passed to T / Get-Text must exist.
    $requested = @(Get-Ast $ast $tCommand | Where-Object { @('T', 'Get-Text') -contains $_.GetCommandName() } |
                   ForEach-Object {
                       $first = $_.CommandElements | Select-Object -Skip 1 -First 1
                       if ($first -is $tString) { $first.Value }
                   } | Sort-Object -Unique)
    $missing = @($requested | Where-Object { -not $messages.ContainsKey($_) })
    Write-Check ($missing.Count -eq 0) 'every key it asks for is defined' ($missing -join ', ')

    # A key counts as used if its name appears as a string anywhere outside the
    # table: T 'key', -TitleKey 'key', or a lookup table such as FxPropertyLabels.
    $tableStart = $table.Extent.StartOffset; $tableEnd = $table.Extent.EndOffset
    $strings = @(Get-Ast $ast $tString | Where-Object {
        $_.Extent.StartOffset -lt $tableStart -or $_.Extent.StartOffset -gt $tableEnd
    } | ForEach-Object { $_.Value })
    $unused = @($messages.Keys | Where-Object { $strings -notcontains $_ } | Sort-Object)
    Write-Check ($unused.Count -eq 0) 'every defined key is used' ($unused -join ', ')
}

# --- encoding --------------------------------------------------------------------
$bytes    = [System.IO.File]::ReadAllBytes($scriptPath)
$nonAscii = @(for ($i = 0; $i -lt $bytes.Length; $i++) { if ($bytes[$i] -gt 127) { $i } }).Count
Write-Check ($nonAscii -eq 0) 'ASCII only (Windows PowerShell 5.1 reads it as ANSI)' "$nonAscii non-ASCII bytes"

# These vanish in some Windows Terminal theme. The one 'Gray' allowed is the
# fallback of $script:TextColor.
$source    = [System.IO.File]::ReadAllText($scriptPath)
$badColors = @([regex]::Matches($source, "'(White|Gray|DarkGray|Yellow|Green|Cyan)'|Color (White|Gray|DarkGray|Yellow|Green|Cyan)\b") |
               ForEach-Object { $_.Value } | Where-Object { $_ -ne "'Gray'" -and $_ -ne 'Color White' })
$grays     = [regex]::Matches($source, "'Gray'").Count
$onWhite   = [regex]::Matches($source, 'Color White\b').Count
$isBlack   = $source.Contains('-ForegroundColor Black -BackgroundColor White')
Write-Check ($badColors.Count -eq 0 -and $grays -eq 1 -and $onWhite -eq 1 -and $isBlack) 'only colors that can be read in every theme' `
            "use `$script:TextColor, Red, DarkGreen, DarkYellow or DarkCyan: $($badColors -join ', ')"

# --- version -----------------------------------------------------------------------
$versionAssign = @(Get-Ast $ast $tAssign | Where-Object { $_.Left.Extent.Text -eq '$script:Version' }) | Select-Object -First 1
$scriptVersion = if ($versionAssign) { $versionAssign.Right.Extent.Text.Trim("'`"") } else { $null }
$helpVersion   = $null
$m = [regex]::Match((Get-Content -Raw $scriptPath), '(?m)^\s*Version:\s*([0-9.]+)')
if ($m.Success) { $helpVersion = $m.Groups[1].Value }
$logVersion    = $null
if (Test-Path $changelogPath) {
    $m = [regex]::Match((Get-Content -Raw $changelogPath), '(?m)^## \[([0-9.]+)\]')
    if ($m.Success) { $logVersion = $m.Groups[1].Value }
}
$versionsAgree = $scriptVersion -and ($scriptVersion -eq $helpVersion) -and ($scriptVersion -eq $logVersion)
Write-Check $versionsAgree ("version {0} in the script, its help block and CHANGELOG.md" -f $scriptVersion) `
    ("script: $scriptVersion / help block: $helpVersion / CHANGELOG: $logVersion")

# --- launcher ----------------------------------------------------------------------
Write-Host ''
Write-Host 'Fix-RealtekAPO.bat' -ForegroundColor Cyan
$launcherPath = Join-Path $Root 'Fix-RealtekAPO.bat'
if (-not (Test-Path $launcherPath)) {
    Write-Check $false 'launcher found' $launcherPath
} else {
    $launcher = [System.IO.File]::ReadAllText($launcherPath)
    Write-Check ($launcher -notmatch '[^\x00-\x7F]') 'ASCII only'
    Write-Check ($launcher -notmatch '(?<!\r)\n') 'CRLF line endings'

    $target = [regex]::Match($launcher, '-File "%~dp0([^"]+)"')
    Write-Check ($target.Success -and (Test-Path (Join-Path $Root $target.Groups[1].Value))) `
        'the script it starts exists' $target.Groups[1].Value

    $labels  = @([regex]::Matches($launcher, '(?m)^:(\w+)') | ForEach-Object { $_.Groups[1].Value })
    $jumps   = @([regex]::Matches($launcher, 'goto :(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    $unknown = @($jumps | Where-Object { $labels -notcontains $_ })
    Write-Check ($unknown.Count -eq 0) 'every label it jumps to exists' ($unknown -join ', ')
}

# ------------------------------------------------------------------------------
Write-Host ''
if ($script:Failures -eq 0) {
    Write-Host 'All checks passed.' -ForegroundColor Green
    exit 0
}
Write-Host ("{0} check(s) failed." -f $script:Failures) -ForegroundColor Red
exit 1
