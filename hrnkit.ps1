Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)

$Script:AppVersion = '0.2'
$Script:ScriptFile = $MyInvocation.MyCommand.Path
$Script:ScriptRoot = Split-Path -Parent $Script:ScriptFile
$Script:LogDir = Join-Path $env:LOCALAPPDATA (Join-Path 'HrnKit' 'Logs')
$Script:TicketDir = Join-Path $env:LOCALAPPDATA (Join-Path 'HrnKit' 'Tickets')
$Script:InlineStatusLength = 0
$Script:QuitRequested = $false

function Get-HrnThresholds {
    return [pscustomobject]@{
        storage = [pscustomobject]@{
            updateCacheWarnMB = 500
            updateCacheCritMB = 2048
            windowsOldWarnMB = 1024
            tempWarnMB = 500
            tempCritMB = 1500
            downloadsWarnMB = 2048
            downloadsCritMB = 5120
            lowDiskWarnPct = 15
            lowDiskCritPct = 10
            driverCacheWarnMB = 1024
            driverCacheCritMB = 2048
        }
        health = [pscustomobject]@{
            systemErrWarn = 50
            systemErrCrit = 200
            appErrWarn = 20
            appErrCrit = 100
        }
        dev = [pscustomobject]@{
            problemDevicesWarn = 1
            problemDevicesCrit = 10
        }
        perf = [pscustomobject]@{
            uptimeWarnDays = 7
        }
        apps = [pscustomobject]@{
            crashWarn = 5
            crashCrit = 20
        }
    }
}

function Parse-HrnArgs {
    param([string[]]$Args)

    $result = [ordered]@{
        usbRoot = $null
        lang = $null
        mode = 'interactive'
        ticket = $null
    }

    if (-not $Args) {
        return $result
    }

    $i = 0
    while ($i -lt $Args.Count) {
        $arg = $Args[$i]
        if ($arg -eq '--') {
            break
        }

        $key = $null
        $val = $null
        if ($arg -match '^--?([^=]+)=(.*)$') {
            $key = $Matches[1]
            $val = $Matches[2]
        } elseif ($arg -match '^--?(.+)$') {
            $key = $Matches[1]
            if (($i + 1) -lt $Args.Count) {
                $val = $Args[$i + 1]
                $i++
            }
        }

        if ($key) {
            switch ($key.ToLowerInvariant()) {
                'usbroot' { $result.usbRoot = $val }
                'lang' { $result.lang = $val }
                'mode' { if ($val) { $result.mode = $val.ToLowerInvariant() } }
                'ticket' { $result.ticket = $val }
            }
        }

        $i++
    }

    if ($result.mode -ne 'interactive' -and $result.mode -ne 'elevated') {
        $result.mode = 'interactive'
    }

    return $result
}

function Get-HrnDefaultUsbRoot {
    param([Parameter(Mandatory = $true)][string]$ScriptRoot)

    $driveRoot = [System.IO.Path]::GetPathRoot($ScriptRoot)
    if ([string]::IsNullOrWhiteSpace($driveRoot)) {
        return $null
    }

    if ($driveRoot -ieq 'C:\') {
        return $null
    }

    return $driveRoot
}

function Ensure-HrnDir {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Read-HrnJson {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }

    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return $null
    }

    return $raw | ConvertFrom-Json
}

function Write-HrnJson {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Value
    )

    $folder = Split-Path -Parent $Path
    if ($folder) {
        Ensure-HrnDir -Path $folder
    }

    $Value | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Load-HrnI18n {
    param([Parameter(Mandatory = $true)][string]$Root, [string]$Lang)

    $langCode = if ([string]::IsNullOrWhiteSpace($Lang)) { 'tr' } else { $Lang.ToLowerInvariant() }
    $primaryPath = Join-Path $Root (Join-Path 'assets' (Join-Path 'i18n' ($langCode + '.json')))
    $fallbackPath = Join-Path $Root (Join-Path 'assets' (Join-Path 'i18n' 'en.json'))

    $primary = Read-HrnJson -Path $primaryPath
    $fallback = Read-HrnJson -Path $fallbackPath

    return [ordered]@{
        primary = $primary
        fallback = $fallback
    }
}

function Get-HrnValue {
    param([Parameter(Mandatory = $true)]$Object, [Parameter(Mandatory = $true)][string]$Path)

    $current = $Object
    foreach ($part in $Path -split '\.') {
        if ($null -eq $current) {
            return $null
        }
        $props = $current.PSObject.Properties.Name
        if ($props -contains $part) {
            $current = $current.$part
        } else {
            return $null
        }
    }

    return $current
}

function T {
    param([Parameter(Mandatory = $true)][string]$Key)

    $value = $null
    if ($Script:I18n -and $Script:I18n.primary) {
        $value = Get-HrnValue -Object $Script:I18n.primary -Path $Key
    }
    if (-not $value -and $Script:I18n -and $Script:I18n.fallback) {
        $value = Get-HrnValue -Object $Script:I18n.fallback -Path $Key
    }
    if (-not $value) {
        if ($Key -cmatch '^action\.([A-Z0-9_]+)\.title$') {
            return ($Matches[1] -replace '_', ' ')
        }
        if ($Key -cmatch '^action\.[A-Z0-9_]+\.when$') {
            if ($Script:Lang.ToLowerInvariant().StartsWith('tr')) {
                return 'İşlem çalıştırılır'
            }
            return 'Action is executed'
        }
        if ($Key -cmatch '^action\.[A-Z0-9_]+\.next$') {
            if ($Script:Lang.ToLowerInvariant().StartsWith('tr')) {
                return 'Sonuca göre yönlendirme yapılır'
            }
            return 'Route based on result'
        }
        if ($Key -cmatch '^result\.([A-Z0-9_]+)\.status$') {
            return $Matches[1]
        }
        if ($Key -cmatch '^result\.[A-Z0-9_]+\.cause$') {
            if ($Script:Lang.ToLowerInvariant().StartsWith('tr')) {
                return 'Belirgin neden bulunamadı'
            }
            return 'No clear cause found'
        }
        if ($Key -cmatch '^result\.[A-Z0-9_]+\.next$') {
            if ($Script:Lang.ToLowerInvariant().StartsWith('tr')) {
                return 'Önerilen adımı izleyin'
            }
            return 'Follow recommended step'
        }
        return $Key
    }
    return [string]$value
}

function Get-HrnI18nTextOrNull {
    param([Parameter(Mandatory = $true)][string]$Key)

    $value = $null
    if ($Script:I18n -and $Script:I18n.primary) {
        $value = Get-HrnValue -Object $Script:I18n.primary -Path $Key
    }
    if (-not $value -and $Script:I18n -and $Script:I18n.fallback) {
        $value = Get-HrnValue -Object $Script:I18n.fallback -Path $Key
    }
    if (-not $value) {
        return $null
    }
    return [string]$value
}

function Get-HrnActionMenuParts {
    param([Parameter(Mandatory = $true)][string]$ActionId)

    $menu = Get-HrnI18nTextOrNull -Key ("action.{0}.menu" -f $ActionId)
    $purpose = Get-HrnI18nTextOrNull -Key ("action.{0}.purpose" -f $ActionId)
    if ([string]::IsNullOrWhiteSpace($menu)) {
        $menu = T ("action.{0}.title" -f $ActionId)
    }

    return [pscustomobject]@{
        Menu = $menu
        Purpose = $purpose
    }
}

function Get-HrnActionMenuLabel {
    param([Parameter(Mandatory = $true)][string]$ActionId)

    $parts = Get-HrnActionMenuParts -ActionId $ActionId
    if ([string]::IsNullOrWhiteSpace([string]$parts.Purpose)) {
        return [string]$parts.Menu
    }
    return "{0} — {1}" -f [string]$parts.Menu, [string]$parts.Purpose
}

function Get-HrnMenuPadWidth {
    param([Parameter(Mandatory = $true)][string[]]$ActionIds)

    $maxLen = 0
    foreach ($actionId in $ActionIds) {
        $parts = Get-HrnActionMenuParts -ActionId $actionId
        $menu = [string]$parts.Menu
        if ($menu.Length -gt $maxLen) {
            $maxLen = $menu.Length
        }
    }

    return $maxLen + 2
}

function Format-HrnPaddedMenuLabel {
    param(
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][int]$PadWidth
    )

    $parts = Get-HrnActionMenuParts -ActionId $ActionId
    $menu = ([string]$parts.Menu).PadRight($PadWidth)
    $purpose = [string]$parts.Purpose
    if ([string]::IsNullOrWhiteSpace($purpose)) {
        return $menu.TrimEnd()
    }

    return "{0}— {1}" -f $menu, $purpose
}

function Initialize-HrnUiStyle {
    $Script:AnsiEnabled = $false
    $supportsVt = $false

    if ($Host -and $Host.UI -and ($Host.UI | Get-Member -Name 'SupportsVirtualTerminal' -ErrorAction SilentlyContinue)) {
        try {
            $supportsVt = [bool]$Host.UI.SupportsVirtualTerminal
        } catch {
            $supportsVt = $false
        }
    }

    if (-not $supportsVt) {
        if (-not [string]::IsNullOrWhiteSpace($env:WT_SESSION)) { $supportsVt = $true }
        if (-not [string]::IsNullOrWhiteSpace($env:ANSICON)) { $supportsVt = $true }
        if ($env:ConEmuANSI -eq 'ON') { $supportsVt = $true }
        if (-not [string]::IsNullOrWhiteSpace($env:TERM)) { $supportsVt = $true }
    }

    if ($env:NO_COLOR -eq '1') {
        $supportsVt = $false
    }

    $Script:AnsiEnabled = $supportsVt
}

function Get-HrnAnsiCode {
    param([Parameter(Mandatory = $true)][string]$Color)

    if (-not $Script:AnsiEnabled) {
        return ''
    }

    $esc = [char]27
    switch ($Color.ToLowerInvariant()) {
        'green' { return "$esc[32m" }
        'red' { return "$esc[31m" }
        'yellow' { return "$esc[33m" }
        'cyan' { return "$esc[36m" }
        'white' { return "$esc[37m" }
        'gray' { return "$esc[90m" }
        'reset' { return "$esc[0m" }
        default { return '' }
    }
}

function Colorize-HrnText {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [string]$Color = 'white'
    )

    if (-not $Script:AnsiEnabled) {
        return $Text
    }

    $code = Get-HrnAnsiCode -Color $Color
    if ([string]::IsNullOrWhiteSpace($code)) {
        return $Text
    }

    return "{0}{1}{2}" -f $code, $Text, (Get-HrnAnsiCode -Color 'reset')
}

function Write-HrnText {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [string]$Color = 'white',
        [switch]$NoNewline
    )

    $output = Colorize-HrnText -Text $Text -Color $Color
    Write-Host $output -NoNewline:$NoNewline
}

function Format-OkFail {
    param([Parameter(Mandatory = $true)][bool]$Success)

    if ($Success) {
        return (Colorize-HrnText -Text (T 'ui.ok') -Color 'green')
    }
    return (Colorize-HrnText -Text (T 'ui.fail') -Color 'red')
}

function Get-HrnResultColor {
    param([Parameter(Mandatory = $true)][string]$ResultTag)

    if ($ResultTag -eq 'OK' -or $ResultTag -eq 'STORAGE_NO_CLEAR_BLOAT') {
        return 'green'
    }
    if ($ResultTag -like '*SUSPECT' -or $ResultTag -eq 'NET_OK_BUT_WEB_FAIL') {
        return 'yellow'
    }
    return 'red'
}

function Write-HrnInlineStatus {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [string]$Color = 'yellow'
    )

    $prefix = "`r"
    $colored = Colorize-HrnText -Text $Text -Color $Color
    $len = $Text.Length
    if ($Script:InlineStatusLength -and $Script:InlineStatusLength -gt $len) {
        $padding = ' ' * ($Script:InlineStatusLength - $len)
        Write-Host ($prefix + $colored + $padding) -NoNewline
    } else {
        Write-Host ($prefix + $colored) -NoNewline
    }
    $Script:InlineStatusLength = $len
}

function Clear-HrnInlineStatus {
    $len = if ($Script:InlineStatusLength) { [int]$Script:InlineStatusLength } else { 0 }
    if ($len -gt 0) {
        Write-Host ("`r" + (' ' * $len) + "`r") -NoNewline
    }
    $Script:InlineStatusLength = 0
}

function Show-HrnProgressBar {
    param(
        [Parameter(Mandatory = $true)][int]$Percent,
        [Parameter(Mandatory = $true)][string]$Message
    )

    $width = 18
    $safePercent = [Math]::Max(0, [Math]::Min(100, $Percent))
    $filled = [int][Math]::Round(($safePercent / 100.0) * $width, 0)
    $bar = ('#' * $filled).PadRight($width, '.')
    $text = "{0} [{1}] {2}%" -f $Message, $bar, $safePercent
    Write-HrnInlineStatus -Text $text -Color 'cyan'
}

function Invoke-HrnWithSpinner {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$ScriptBlock,
        [object[]]$ArgumentList,
        [Parameter(Mandatory = $true)][string]$Message
    )

    $job = Start-Job -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList
    $frames = @('|', '/', '-', '\')
    $index = 0

    try {
        while ($job.State -eq 'Running' -or $job.State -eq 'NotStarted') {
            $frame = $frames[$index % $frames.Count]
            Write-HrnInlineStatus -Text ("{0} {1}" -f $Message, $frame) -Color 'yellow'
            Start-Sleep -Milliseconds 140
            $job = Get-Job -Id $job.Id
            $index++
        }

        Clear-HrnInlineStatus
        if ($job.State -eq 'Failed') {
            $reason = $job.ChildJobs[0].JobStateInfo.Reason
            if ($reason) {
                throw $reason
            }
            throw 'Job failed'
        }
        if ($job.State -eq 'Stopped') {
            throw 'Job stopped'
        }

        return (Receive-Job -Job $job -ErrorAction Stop)
    } finally {
        if ($job) {
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        }
        Clear-HrnInlineStatus
    }
}

function Sanitize-HrnFilePart {
    param([Parameter(Mandatory = $true)][string]$Value)
    return ($Value -replace '[^A-Za-z0-9_-]', '_')
}

function New-HrnLogFile {
    Ensure-HrnDir -Path $Script:LogDir

    $ts = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
    $pc = Sanitize-HrnFilePart -Value $env:COMPUTERNAME
    $user = Sanitize-HrnFilePart -Value $env:USERNAME
    $name = "{0}_{1}_{2}.log" -f $ts, $pc, $user
    $path = Join-Path $Script:LogDir $name
    New-Item -ItemType File -Path $path -Force | Out-Null
    return $path
}

function Write-HrnLogHeader {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][bool]$IntegrityOk,
        [string]$IntegrityReason
    )

    $lines = @()
    $lines += "HrnKit v$Script:AppVersion"
    $lines += "PC=$($env:COMPUTERNAME) USER=$($env:USERNAME)"
    $lines += "START=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff')"
    $lines += "MODE=$Script:RunMode"
    $lines += "LANG=$Script:Lang"
    $lines += ("INTEGRITY={0}" -f $(if ($IntegrityOk) { 'PASS' } else { 'FAIL' }))
    if ($Script:UsbRoot) {
        $lines += "USBROOT=$Script:UsbRoot"
    }
    if ($IntegrityReason) {
        $lines += "INTEGRITY_REASON=$IntegrityReason"
    }
    Add-Content -LiteralPath $Path -Value $lines -Encoding UTF8
    if (-not $IntegrityOk) {
        Add-Content -LiteralPath $Path -Value 'INTEGRITY_FAIL' -Encoding UTF8
    }
}

function Write-HrnLogAction {
    param(
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][string]$Risk,
        [Parameter(Mandatory = $true)][bool]$Success,
        [Parameter(Mandatory = $true)][string]$ResultTag,
        [Parameter(Mandatory = $true)][string]$NextStep
    )

    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
    $successValue = if ($Success) { 'true' } else { 'false' }
    $line = "{0} | {1} | {2} | risk={3} | success={4} | result={5} | next={6}" -f $ts, $Module, $ActionId, $Risk, $successValue, $ResultTag, $NextStep
    Add-Content -LiteralPath $Script:LogPath -Value $line -Encoding UTF8
}

function Write-HrnLogSummary {
    param(
        [Parameter(Mandatory = $true)][string]$ResultTag,
        [Parameter(Mandatory = $true)][bool]$Success,
        [string]$NextStep
    )

    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
    $status = T ("result.$ResultTag.status")
    $cause = T ("result.$ResultTag.cause")
    $next = if ([string]::IsNullOrWhiteSpace($NextStep)) { T ("result.$ResultTag.next") } else { $NextStep }

    if (-not $Success) {
        if ($ResultTag -eq 'OK') {
            $status = T 'ui.fail'
            $cause = T 'ui.error_short'
        } else {
            $status = "{0}: {1}" -f (T 'ui.fail'), $status
        }
    }

    $lines = @(
        ("{0} | SUMMARY | status={1}" -f $ts, $status)
        ("{0} | SUMMARY | cause={1}" -f $ts, $cause)
        ("{0} | SUMMARY | next={1}" -f $ts, $next)
    )
    Add-Content -LiteralPath $Script:LogPath -Value $lines -Encoding UTF8
}

function Write-HrnActionResultLog {
    param(
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][string]$Risk,
        [Parameter(Mandatory = $true)][bool]$Success,
        [Parameter(Mandatory = $true)][string]$ResultTag,
        [string]$NextStep,
        [string[]]$SummaryLines,
        [string[]]$DetailLines
    )

    $safeTag = if ([string]::IsNullOrWhiteSpace($ResultTag)) { 'OK' } else { $ResultTag }
    $next = if ([string]::IsNullOrWhiteSpace($NextStep)) { T ("result.$safeTag.next") } else { $NextStep }
    Write-HrnLogAction -Module $Module -ActionId $ActionId -Risk $Risk -Success $Success -ResultTag $safeTag -NextStep $next
    Write-HrnLogSummary -ResultTag $safeTag -Success $Success -NextStep $next
    Write-HrnLogUiLines -Label 'SUMMARY_UI' -Lines $SummaryLines
    Write-HrnLogUiLines -Label 'DETAIL_UI' -Lines $DetailLines
}

function Test-HrnTruthy {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    $normalized = $Value.ToLowerInvariant()
    return $normalized -in @('1', 'true', 'yes')
}

function Test-HrnIntegrity {
    param([Parameter(Mandatory = $true)][string]$Root)

    $result = [ordered]@{
        Ok = $true
        Reason = 'PASS'
        Simulated = $false
    }

    if (Test-HrnTruthy -Value $env:HRNKIT_SIMULATE_INTEGRITY_FAIL) {
        $result.Ok = $false
        $result.Reason = 'SIMULATED'
        $result.Simulated = $true
        return $result
    }

    $manifestPath = Join-Path $Root 'manifest.json'
    $manifestHashPath = Join-Path $Root 'manifest.sha256'
    if (-not (Test-Path -LiteralPath $manifestPath) -or -not (Test-Path -LiteralPath $manifestHashPath)) {
        $result.Ok = $false
        $result.Reason = 'MISSING_MANIFEST'
        return $result
    }

    $expected = (Get-Content -LiteralPath $manifestHashPath -Raw -Encoding UTF8).Trim()
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $manifestPath).Hash
    if ($expected -ne $actual) {
        $result.Ok = $false
        $result.Reason = 'MANIFEST_HASH_MISMATCH'
        return $result
    }

    $manifest = Read-HrnJson -Path $manifestPath
    if (-not $manifest -or -not $manifest.files) {
        $result.Ok = $false
        $result.Reason = 'MANIFEST_INVALID'
        return $result
    }

    foreach ($file in $manifest.files) {
        $relPath = [string]$file.path
        $expectedHash = [string]$file.sha256
        if ([string]::IsNullOrWhiteSpace($relPath) -or [string]::IsNullOrWhiteSpace($expectedHash)) {
            $result.Ok = $false
            $result.Reason = 'MANIFEST_INVALID'
            break
        }

        $fullPath = Join-Path $Root $relPath
        if (-not (Test-Path -LiteralPath $fullPath)) {
            $result.Ok = $false
            $result.Reason = "MISSING:$relPath"
            break
        }

        $actualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $fullPath).Hash
        if ($actualHash -ne $expectedHash) {
            $result.Ok = $false
            $result.Reason = "HASH_MISMATCH:$relPath"
            break
        }
    }

    return $result
}

function Get-HrnLatestLogFile {
    Ensure-HrnDir -Path $Script:LogDir
    $files = Get-ChildItem -LiteralPath $Script:LogDir -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
    if (-not $files) {
        return $null
    }
    return $files[0].FullName
}

function Get-HrnLastSummaryLines {
    param([Parameter(Mandatory = $true)][string]$LogPath)

    if (-not (Test-Path -LiteralPath $LogPath)) {
        return @()
    }

    $summary = Get-Content -LiteralPath $LogPath -Encoding UTF8 | Where-Object { $_ -match '\| SUMMARY \|' } | Select-Object -Last 3
    if (-not $summary) {
        return @()
    }

    return @($summary)
}

function Convert-HrnToLines {
    param($Value)

    $lines = @()
    if ($null -eq $Value) {
        return $lines
    }

    if ($Value -is [System.Array]) {
        foreach ($item in $Value) {
            if ($null -ne $item) {
                $lines += [string]$item
            }
        }
    } else {
        $lines += [string]$Value
    }

    return @($lines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

function Convert-HrnActionsToUi {
    param(
        [Parameter(Mandatory = $true)]$Actions,
        [Parameter(Mandatory = $true)][string]$Severity
    )

    $normalizedSeverity = Normalize-HrnSeverity -Severity $Severity
    $lines = @()
    $handlers = @{}
    $hasRisk = $false

    foreach ($action in @($Actions)) {
        if ($null -eq $action) {
            continue
        }

        $key = ''
        if ($action.PSObject.Properties.Name -contains 'Key' -and $action.Key) {
            $key = ([string]$action.Key).Trim().ToUpperInvariant()
        }
        if ([string]::IsNullOrWhiteSpace($key)) {
            continue
        }

        $type = 'SHORTCUT'
        if ($action.PSObject.Properties.Name -contains 'Type' -and $action.Type) {
            $type = ([string]$action.Type).Trim().ToUpperInvariant()
        }
        if ($type -eq 'RISK' -and $normalizedSeverity -eq 'OK') {
            continue
        }

        $label = ''
        if ($action.PSObject.Properties.Name -contains 'Label' -and $action.Label) {
            $label = [string]$action.Label
        }
        if ([string]::IsNullOrWhiteSpace($label)) {
            $label = $key
        }

        $lines += ("{0}: ({1}) {2}" -f $key, $type, $label)
        if ($type -eq 'RISK') {
            $hasRisk = $true
        }

        if ($action.PSObject.Properties.Name -contains 'Handler' -and ($action.Handler -is [scriptblock])) {
            $handlers[$key] = $action.Handler
        }
    }

    if ($hasRisk) {
        $lines += (T 'ui.risk_note')
    }

    return [pscustomobject]@{
        Lines = $lines
        Handlers = $handlers
    }
}

function Get-HrnSafeCount {
    param($Value)

    if ($null -eq $Value) {
        return 0
    }

    return @($Value).Count
}

function Normalize-HrnSeverity {
    param([string]$Severity)

    if ([string]::IsNullOrWhiteSpace($Severity)) {
        return 'OK'
    }
    $token = $Severity.Trim().ToUpperInvariant()
    switch ($token) {
        'FAIL' { return 'CRIT' }
        'CRITICAL' { return 'CRIT' }
        'ERROR' { return 'CRIT' }
        default {
            if ($token -in @('OK', 'WARN', 'CRIT')) {
                return $token
            }
            return 'OK'
        }
    }
}

function Get-HrnResultSeverity {
    param(
        [Parameter(Mandatory = $true)][string]$ResultTag,
        [Parameter(Mandatory = $true)][bool]$Success
    )

    if (-not $Success) {
        return 'CRIT'
    }
    if ($ResultTag -eq 'OK' -or $ResultTag -eq 'STORAGE_NO_CLEAR_BLOAT') {
        return 'OK'
    }
    if ($ResultTag -like '*SUSPECT' -or $ResultTag -eq 'NET_OK_BUT_WEB_FAIL' -or $ResultTag -eq 'PERF_NORMAL_RESOURCES_BUT_HANGS' -or $ResultTag -eq 'HEALTH_NO_CLEAR_SYSTEM_FAULT' -or $ResultTag -eq 'APPS_NO_CLEAR_APP_ROOT_CAUSE' -or $ResultTag -eq 'DEV_NO_CLEAR_DEVICE_ROOT_CAUSE') {
        return 'WARN'
    }
    return 'CRIT'
}

function Format-HrnSeverityOutcome {
    param(
        [Parameter(Mandatory = $true)][string]$Severity,
        [Parameter(Mandatory = $true)][string]$Message
    )
    return ("{0}: {1}" -f $Severity.ToUpperInvariant(), $Message)
}

function Get-HrnOutcomeLineColor {
    param(
        [Parameter(Mandatory = $true)][string]$Line,
        [Parameter(Mandatory = $true)][string]$DefaultColor
    )

    $trimmed = $Line.Trim().ToUpperInvariant()
    if ($trimmed.StartsWith('OK')) {
        return 'green'
    }
    if ($trimmed.StartsWith('WARN')) {
        return 'yellow'
    }
    if ($trimmed.StartsWith('CRIT') -or $trimmed.StartsWith('FAIL')) {
        return 'red'
    }
    return $DefaultColor
}

function Get-HrnSeverityColor {
    param([Parameter(Mandatory = $true)][string]$Severity)

    switch (Normalize-HrnSeverity -Severity $Severity) {
        'OK' { return 'green' }
        'WARN' { return 'yellow' }
        default { return 'red' }
    }
}

function Ensure-HrnSeverityPrefixedLines {
    param(
        [string[]]$Lines,
        [Parameter(Mandatory = $true)][string]$Severity
    )

    $normalizedSeverity = Normalize-HrnSeverity -Severity $Severity
    $out = @()
    foreach ($line in @($Lines)) {
        $text = [string]$line
        if ([string]::IsNullOrWhiteSpace($text)) {
            continue
        }
        if ($text -match '^(OK|WARN|CRIT|FAIL)\s*:') {
            $out += $text
        } else {
            $out += ("{0}: {1}" -f $normalizedSeverity, $text)
        }
    }
    return $out
}

function Test-HrnCountSummaryLine {
    param([string]$Line)

    if ([string]::IsNullOrWhiteSpace($Line)) {
        return $false
    }
    if ($Line -notmatch '\d') {
        return $false
    }

    return ($Line -match '(?i)(say[ıi]s[ıi]|count|issue|uyar|problem|error|crash|event|warn|crit|usb|driver|toplam|sürücü|dosya)')
}

function Get-HrnIssuePreviewLines {
    param(
        [string[]]$DetailLines,
        [int]$Limit = 5
    )

    $picked = @()
    foreach ($line in @($DetailLines)) {
        $text = [string]$line
        if ([string]::IsNullOrWhiteSpace($text)) {
            continue
        }
        $text = $text.Trim()

        if ($text -match '^\[.+\]$') {
            continue
        }
        if ($text -match '^(?i)Pending reboot:\s*(Hayır|No|False)$') {
            continue
        }
        if ($text -match '(?i)\bCount=0\b') {
            continue
        }
        if ($text -match '(?i)\bProblem=0\b') {
            continue
        }
        if (($text -match '(?i)\bStatus=Running\b') -and ($text -notmatch '(?i)\bStartMode=Disabled\b')) {
            continue
        }
        if ($picked -contains $text) {
            continue
        }

        $picked += $text
        if ($picked.Count -ge $Limit) {
            break
        }
    }

    return $picked
}

function Write-HrnLogUiLines {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [string[]]$Lines
    )

    if ((Get-HrnSafeCount -Value $Lines) -eq 0) {
        return
    }

    $maxLines = 30
    $selected = @($Lines | Select-Object -First $maxLines)
    foreach ($line in $selected) {
        $flat = ([string]$line -replace "(`r|`n)+", ' ').Trim()
        if ($flat.Length -gt 260) {
            $flat = $flat.Substring(0, 260) + '...'
        }
        $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
        Add-Content -LiteralPath $Script:LogPath -Value ("{0} | {1} | {2}" -f $ts, $Label, $flat) -Encoding UTF8
    }

    if ((Get-HrnSafeCount -Value $Lines) -gt $maxLines) {
        $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
        Add-Content -LiteralPath $Script:LogPath -Value ("{0} | {1} | ... ({2} more lines)" -f $ts, $Label, ((Get-HrnSafeCount -Value $Lines) - $maxLines)) -Encoding UTF8
    }
}

# Runtime sections

function Show-HrnHeader {
    param([Parameter(Mandatory = $true)][string]$ModuleTitle)

    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm'
    $line = "{0} v{1} | {2} | {3} | {4} | {5}" -f (T 'app.name'), $Script:AppVersion, $ModuleTitle, $env:COMPUTERNAME, $env:USERNAME, $ts
    Write-HrnText -Text $line -Color 'cyan'
    Write-HrnText -Text ('-' * $line.Length) -Color 'gray'
    if (-not $Script:IntegrityOk) {
        Write-HrnText -Text (T 'ui.readonly') -Color 'yellow'
    }
}

function Pause-Hrn {
    Read-Host (T 'ui.press_any') | Out-Null
}

function Read-HrnSimpleChoice {
    param(
        [string]$Title,
        [Parameter(Mandatory = $true)][string[]]$Options
    )

    while ($true) {
        if (-not [string]::IsNullOrWhiteSpace($Title)) {
            Write-Host ""
            Write-Host $Title
        }

        for ($idx = 0; $idx -lt $Options.Count; $idx++) {
            Write-Host ("{0}) {1}" -f ($idx + 1), $Options[$idx])
        }
        Write-Host ("0) {0}" -f (T 'ui.cancel'))

        $raw = (Read-Host (T 'ui.option_prompt')).Trim()
        if ($raw -eq '0') {
            return $null
        }

        $choice = 0
        if ([int]::TryParse($raw, [ref]$choice)) {
            if ($choice -ge 1 -and $choice -le $Options.Count) {
                return $choice
            }
        }

        Write-Host (T 'ui.invalid_choice')
    }
}

function Show-HrnHelp {
    Clear-Host
    Show-HrnHeader -ModuleTitle (T 'module.main.title')
    Write-Host (T 'ui.help')
    Pause-Hrn
}

function Get-HrnShortcutHint {
    param([string[]]$Keys)

    if (-not $Keys -or $Keys.Count -eq 0) {
        return $null
    }

    $parts = @()
    foreach ($key in $Keys) {
        $token = $key.ToUpperInvariant()
        switch ($token) {
            'X' { $parts += ("X={0}" -f (T 'shortcut.x')) }
            'A' { $parts += ("A={0}" -f (T 'shortcut.a')) }
            'R' { $parts += ("R={0}" -f (T 'shortcut.r')) }
            'L' { $parts += ("L={0}" -f (T 'shortcut.l')) }
            'H' { $parts += ("H={0}" -f (T 'shortcut.h')) }
            '0' { $parts += ("0={0}" -f (T 'shortcut.0')) }
            'Q' { $parts += ("Q={0}" -f (T 'shortcut.q')) }
        }
    }

    if ($parts.Count -eq 0) {
        return $null
    }

    return "{0} {1}" -f (T 'ui.shortcuts_prefix'), ($parts -join ' | ')
}

function Show-HrnActionResult {
    param(
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][string]$ResultTag,
        [string[]]$TestSummaryLines,
        [string[]]$SummaryLines,
        [string[]]$OutcomeLines,
        [string[]]$NextStepLines,
        [string[]]$ActionLines,
        [string[]]$DetailLines,
        [string]$Severity,
        [switch]$ShowDiag,
        [switch]$ShowDetails
    )

    $effectiveSeverity = Normalize-HrnSeverity -Severity $Severity
    if ([string]::IsNullOrWhiteSpace([string]$Severity)) {
        $effectiveSeverity = Get-HrnResultSeverity -ResultTag $ResultTag -Success $true
    }

    $effectiveTests = @()
    if ($TestSummaryLines) {
        $effectiveTests += $TestSummaryLines
    }
    if ((Get-HrnSafeCount -Value $effectiveTests) -eq 0 -and (Get-HrnSafeCount -Value $DetailLines) -gt 0) {
        $effectiveTests += $DetailLines[0]
    }
    if ((Get-HrnSafeCount -Value $effectiveTests) -eq 0 -and (Get-HrnSafeCount -Value $SummaryLines) -gt 0) {
        $effectiveTests += $SummaryLines[0]
    }
    if ((Get-HrnSafeCount -Value $effectiveTests) -eq 0 -and (Get-HrnSafeCount -Value $OutcomeLines) -gt 0) {
        $effectiveTests += $OutcomeLines[0]
    }
    if ((Get-HrnSafeCount -Value $effectiveTests) -eq 0) {
        $effectiveTests += (T 'ui.not_available')
    }

    $hasCountSummary = $false
    foreach ($line in @($effectiveTests)) {
        if (Test-HrnCountSummaryLine -Line ([string]$line)) {
            $hasCountSummary = $true
            break
        }
    }
    if (($effectiveSeverity -eq 'WARN' -or $effectiveSeverity -eq 'CRIT') -and $hasCountSummary -and (Get-HrnSafeCount -Value $DetailLines) -gt 0) {
        $previewLines = Get-HrnIssuePreviewLines -DetailLines $DetailLines -Limit 5
        if ((Get-HrnSafeCount -Value $previewLines) -gt 0) {
            $seenTests = @{}
            foreach ($line in @($effectiveTests)) {
                $key = ([string]$line).Trim()
                if (-not [string]::IsNullOrWhiteSpace($key)) {
                    $seenTests[$key] = $true
                }
            }

            $newEntries = @()
            $idx = 1
            foreach ($line in $previewLines) {
                $entry = ("{0}) {1}" -f $idx, [string]$line)
                if (-not $seenTests.ContainsKey($entry)) {
                    $newEntries += $entry
                    $seenTests[$entry] = $true
                }
                $idx++
            }
            if ((Get-HrnSafeCount -Value $newEntries) -gt 0) {
                $label = "{0}:" -f (T 'ui.items_label')
                if (-not $seenTests.ContainsKey($label)) {
                    $effectiveTests += $label
                    $seenTests[$label] = $true
                }
                $effectiveTests += $newEntries
            }
        }
    }

    $titleParts = Get-HrnActionMenuParts -ActionId $ActionId
    Write-HrnText -Text ("[{0}] {1}" -f (T 'ui.section_title'), [string]$titleParts.Menu) -Color 'cyan'

    if ((Get-HrnSafeCount -Value $effectiveTests) -gt 0) {
        Write-Host ""
        Write-HrnText -Text ("[{0}]" -f (T 'ui.tests_label')) -Color 'cyan'
        foreach ($line in $effectiveTests) {
            if (-not [string]::IsNullOrWhiteSpace([string]$line)) {
                Write-HrnText -Text ([string]$line) -Color 'white'
            }
        }
    }

    if ((Get-HrnSafeCount -Value $SummaryLines) -gt 0) {
        Write-Host ""
        Write-HrnText -Text ("[{0}]" -f (T 'ui.summary_label')) -Color 'cyan'
        foreach ($line in $SummaryLines) {
            if (-not [string]::IsNullOrWhiteSpace([string]$line)) {
                Write-HrnText -Text ([string]$line) -Color 'white'
            }
        }
    }

    if ((Get-HrnSafeCount -Value $OutcomeLines) -gt 0) {
        Write-Host ""
        Write-HrnText -Text ("[{0}]" -f (T 'ui.result_label')) -Color 'cyan'
        Write-HrnText -Text ("{0} {1}" -f (T 'ui.status_label'), $effectiveSeverity) -Color (Get-HrnSeverityColor -Severity $effectiveSeverity)
        $defaultColor = Get-HrnResultColor -ResultTag $ResultTag
        foreach ($line in $OutcomeLines) {
            if (-not [string]::IsNullOrWhiteSpace([string]$line)) {
                $color = Get-HrnOutcomeLineColor -Line ([string]$line) -DefaultColor $defaultColor
                Write-HrnText -Text ([string]$line) -Color $color
            }
        }
    }

    if ($ShowDiag) {
        $diagColor = Get-HrnResultColor -ResultTag $ResultTag
        Write-Host ""
        Write-HrnText -Text ("[{0}]" -f (T 'ui.diag_label')) -Color 'cyan'
        Write-HrnText -Text ("{0} {1}" -f (T 'ui.status_label'), (T ("result.$ResultTag.status"))) -Color $diagColor
        Write-HrnText -Text ("{0} {1}" -f (T 'ui.cause_label'), (T ("result.$ResultTag.cause"))) -Color 'white'
        Write-HrnText -Text ("{0} {1}" -f (T 'ui.next_label'), (T ("result.$ResultTag.next"))) -Color 'white'
    }

    $effectiveNext = @()
    $nextSeen = @{}
    $actionNext = T ("action.{0}.next" -f $ActionId)
    if (-not [string]::IsNullOrWhiteSpace($actionNext) -and -not $nextSeen.ContainsKey($actionNext)) {
        $nextSeen[$actionNext] = $true
        $effectiveNext += ("{0} {1}" -f (T 'ui.action_next_label'), $actionNext)
    }
    foreach ($line in @($NextStepLines)) {
        $text = [string]$line
        if ([string]::IsNullOrWhiteSpace($text)) {
            continue
        }
        if (-not $nextSeen.ContainsKey($text)) {
            $nextSeen[$text] = $true
            $effectiveNext += $text
        }
    }

    if ((Get-HrnSafeCount -Value $effectiveNext) -gt 0) {
        Write-Host ""
        Write-HrnText -Text ("[{0}]" -f (T 'ui.next_steps_label')) -Color 'cyan'
        foreach ($line in $effectiveNext) {
            if (-not [string]::IsNullOrWhiteSpace([string]$line)) {
                Write-HrnText -Text ([string]$line) -Color 'white'
            }
        }
    }

    if ((Get-HrnSafeCount -Value $ActionLines) -gt 0) {
        Write-Host ""
        Write-HrnText -Text ("[{0}]" -f (T 'ui.actions_label')) -Color 'cyan'
        foreach ($line in $ActionLines) {
            if (-not [string]::IsNullOrWhiteSpace([string]$line)) {
                Write-HrnText -Text ([string]$line) -Color 'white'
            }
        }
    }

    if ($ShowDetails -and (Get-HrnSafeCount -Value $DetailLines) -gt 0) {
        Write-Host ""
        Write-HrnText -Text ("[{0}]" -f (T 'ui.details_title')) -Color 'cyan'
        foreach ($line in $DetailLines) {
            if (-not [string]::IsNullOrWhiteSpace([string]$line)) {
                Write-HrnText -Text ([string]$line) -Color 'gray'
            }
        }
    }

    Write-Host ""
    Write-HrnText -Text ("[{0}]" -f (T 'ui.footer_label')) -Color 'cyan'
    Write-HrnText -Text (T 'ui.shortcuts_bar') -Color 'white'
}

function Show-HrnActionScreen {
    param(
        [Parameter(Mandatory = $true)][string]$ModuleTitleKey,
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][string]$ResultTag,
        [string[]]$TestSummaryLines,
        [string[]]$SummaryLines,
        [string[]]$OutcomeLines,
        [string[]]$NextStepLines,
        [string[]]$ActionLines,
        [string[]]$DetailLines,
        [hashtable]$ActionHandlers,
        [string]$Severity,
        [switch]$ShowDiag
    )

    $showDetails = $false
    while ($true) {
        Clear-Host
        Show-HrnHeader -ModuleTitle (T $ModuleTitleKey)
        Show-HrnActionResult -ActionId $ActionId -ResultTag $ResultTag -TestSummaryLines $TestSummaryLines -SummaryLines $SummaryLines -OutcomeLines $OutcomeLines -NextStepLines $NextStepLines -ActionLines $ActionLines -DetailLines $DetailLines -Severity $Severity -ShowDiag:$ShowDiag -ShowDetails:$showDetails

        $input = (Read-Host).Trim().ToUpperInvariant()
        if ($ActionHandlers -and $ActionHandlers.ContainsKey($input)) {
            $handler = $ActionHandlers[$input]
            if ($handler -is [scriptblock]) {
                try {
                    $handlerResult = & $handler
                    if (($handlerResult -is [string]) -and ($handlerResult.ToUpperInvariant() -eq 'STAY')) {
                        continue
                    }
                } catch {
                    Write-HrnText -Text (T 'ui.error_short') -Color 'red'
                    Start-Sleep -Milliseconds 900
                    continue
                }
            }
            if ($Script:QuitRequested) {
                return 'quit'
            }
            return 'back'
        }

        switch ($input) {
            '' { return 'back' }
            'D' { $showDetails = -not $showDetails }
            '0' { return 'back' }
            'Q' {
                $Script:QuitRequested = $true
                return 'quit'
            }
            default {
                Write-Host (T 'ui.invalid_choice')
                Start-Sleep -Milliseconds 800
            }
        }
    }
}

function Exit-HrnIfQuitRequested {
    if ($Script:QuitRequested) {
        exit
    }
}

function Get-HrnConfirmWord {
    if ($Script:Lang.ToLowerInvariant().StartsWith('tr')) {
        return 'EVET'
    }
    return 'YES'
}

function Test-HrnIsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Confirm-HrnSafe {
    if (-not $Script:IntegrityOk) {
        return $false
    }
    $word = Get-HrnConfirmWord
    $answer = (Read-Host ((T 'safe.confirm') -f $word)).Trim().ToUpperInvariant()
    return $answer -eq $word
}

function Confirm-HrnRiskDouble {
    if (-not $Script:IntegrityOk) {
        return $false
    }

    $word = Get-HrnConfirmWord
    Clear-Host
    Show-HrnHeader -ModuleTitle (T 'module.main.title')
    Write-Host (T 'risk.warning')
    $answer1 = (Read-Host ((T 'risk.confirm_step1') -f $word)).Trim().ToUpperInvariant()
    if ($answer1 -ne $word) {
        return $false
    }
    $answer2 = (Read-Host ((T 'risk.confirm_step2') -f $word)).Trim().ToUpperInvariant()
    if ($answer2 -ne $word) {
        return $false
    }
    return $true
}

function New-HrnRiskTicket {
    param(
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][string]$Risk
    )

    Ensure-HrnDir -Path $Script:TicketDir
    $ticketId = [guid]::NewGuid().ToString()
    $ticketPath = Join-Path $Script:TicketDir ("ticket_{0}.json" -f $ticketId)
    $ticket = [ordered]@{
        ticket_id = $ticketId
        created_at = (Get-Date).ToString('o')
        requested_by = $env:USERNAME
        module = $Module
        action_id = $ActionId
        risk = $Risk
        requires_admin = $true
        log_path = $Script:LogPath
        usb_root = $Script:UsbRoot
        lang = $Script:Lang
        status = 'pending'
        result = $null
    }
    Write-HrnJson -Path $ticketPath -Value $ticket
    return $ticketPath
}

function Update-HrnTicket {
    param(
        [Parameter(Mandatory = $true)][string]$TicketPath,
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Result
    )

    $ticket = Read-HrnJson -Path $TicketPath
    if (-not $ticket) {
        return
    }

    $ticket | Add-Member -NotePropertyName status -NotePropertyValue $Status -Force
    $ticket | Add-Member -NotePropertyName result -NotePropertyValue $Result -Force
    $ticket | Add-Member -NotePropertyName updated_at -NotePropertyValue ((Get-Date).ToString('o')) -Force
    Write-HrnJson -Path $TicketPath -Value $ticket
}

function Start-HrnElevatedTicket {
    param([Parameter(Mandatory = $true)][string]$TicketPath)

    try {
        $argList = @(
            '-NoProfile'
            '-ExecutionPolicy'
            'Bypass'
            '-File'
            $Script:ScriptFile
            '--mode'
            'elevated'
            '--ticket'
            $TicketPath
        )
        $null = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Get-HrnNetTestSummaryLines {
    param([Parameter(Mandatory = $true)]$State)

    $gw = Format-OkFail -Success ([bool]$State.PingGateway)
    $public = Format-OkFail -Success ([bool]$State.PingPublic)
    $domainOk = [bool]$State.DnsResolved
    if (-not $domainOk -and $State.DomainPing) {
        $domainOk = $true
    }
    $domain = Format-OkFail -Success $domainOk
    $gatewayIp = if ([string]::IsNullOrWhiteSpace([string]$State.Gateway)) { '-' } else { [string]$State.Gateway }

    $lines = @("{0} ({1}): {2} | {3}: {4} | {5}: {6}" -f (T 'ui.ping_gateway'), $gatewayIp, $gw, (T 'ui.ping_public'), $public, (T 'ui.ping_domain'), $domain)

    if ((-not $State.PingPublic) -and $domainOk) {
        $lines += (T 'net.public_icmp_block_note')
    } elseif ((-not $State.PingGateway) -and $State.PingPublic -and $domainOk) {
        $lines += (T 'net.gateway_icmp_block_note')
    }

    return $lines
}

function Get-HrnNetPingOutcomeLines {
    param([Parameter(Mandatory = $true)][string]$ResultTag)

    switch ($ResultTag) {
        'OK' { return @((T 'net.pingpack_outcome_ok')) }
        'NET_LOCAL_LINK_FAIL' { return @((T 'net.pingpack_outcome_local_fail')) }
        'NET_WAN_OR_ISP_FAIL' { return @((T 'net.pingpack_outcome_wan_fail')) }
        'NET_DNS_FAIL' { return @((T 'net.pingpack_outcome_dns_fail')) }
        default { return @((T ("result.{0}.next" -f $ResultTag))) }
    }
}

function Get-HrnNetDetailLines {
    param([Parameter(Mandatory = $true)]$State)

    $alias = if ([string]::IsNullOrWhiteSpace([string]$State.GatewayIfAlias)) { '-' } else { [string]$State.GatewayIfAlias }
    $ifIndex = if ($null -eq $State.InterfaceIndex) { '-' } else { [string]$State.InterfaceIndex }
    $metric = if ($null -eq $State.GatewayMetric) { '-' } else { [string]$State.GatewayMetric }
    $gatewayIp = if ([string]::IsNullOrWhiteSpace([string]$State.Gateway)) { '-' } else { [string]$State.Gateway }
    $dnsList = '-'
    if ($State.DnsServers -and $State.DnsServers.Count -gt 0) {
        $dnsList = ($State.DnsServers -join ', ')
    }
    $targets = "1.1.1.1, {0}" -f [string]$State.Domain

    $lines = @()
    $lines += ("- {0}: {1}, ifIndex={2}, metric={3}" -f (T 'net.detail_interface'), $alias, $ifIndex, $metric)
    $lines += ("- {0}: {1}" -f (T 'net.detail_gateway'), $gatewayIp)
    $lines += ("- {0}: {1}" -f (T 'net.detail_dns'), $dnsList)
    $lines += ("- {0}: {1}" -f (T 'net.detail_targets'), $targets)

    $rawLines = @()
    if ($State.RawOutputs -and $State.RawOutputs.Count -gt 0) {
        $rawLines = @($State.RawOutputs | Select-Object -First 10 | ForEach-Object { [string]$_ })
    } elseif (-not [string]::IsNullOrWhiteSpace([string]$State.Error)) {
        $rawLines = @([string]$State.Error)
    }

    if ($rawLines.Count -gt 0) {
        $lines += ("- {0}:" -f (T 'net.detail_raw'))
        foreach ($raw in $rawLines) {
            $lines += ("  {0}" -f $raw)
        }
    }

    return $lines
}

function Invoke-HrnActionRunner {
    param(
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$ModuleTitleKey,
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][string]$Risk,
        [Parameter(Mandatory = $true)][scriptblock]$Runner,
        [switch]$ShowDiag
    )

    $success = $true
    $resultTag = 'OK'
    $severity = 'OK'
    $testSummary = @()
    $summary = @()
    $outcome = @()
    $nextLines = @()
    $actionLines = @()
    $actionHandlers = @{}
    $detail = @()
    $nextStep = $null

    try {
        $result = & $Runner
        if ($result) {
            if ($result.PSObject.Properties.Name -contains 'Success') {
                $success = [bool]$result.Success
            }
            if ($result.PSObject.Properties.Name -contains 'ResultTag' -and $result.ResultTag) {
                $resultTag = [string]$result.ResultTag
            }
            if ($result.PSObject.Properties.Name -contains 'Severity' -and $result.Severity) {
                $severity = Normalize-HrnSeverity -Severity ([string]$result.Severity)
            }
            if ($result.PSObject.Properties.Name -contains 'Detail') {
                $detail = Convert-HrnToLines -Value $result.Detail
            }
            if ($result.PSObject.Properties.Name -contains 'TestSummary') {
                $testSummary = Convert-HrnToLines -Value $result.TestSummary
            }
            if ($result.PSObject.Properties.Name -contains 'Summary') {
                $summary = Convert-HrnToLines -Value $result.Summary
            }
            if ($result.PSObject.Properties.Name -contains 'Outcome') {
                $outcome = Convert-HrnToLines -Value $result.Outcome
            }
            if ($result.PSObject.Properties.Name -contains 'NextSteps') {
                $nextLines = Convert-HrnToLines -Value $result.NextSteps
            }
            if ($result.PSObject.Properties.Name -contains 'ActionLines') {
                $actionLines = Convert-HrnToLines -Value $result.ActionLines
            }
            if ($result.PSObject.Properties.Name -contains 'ActionHandlers' -and $result.ActionHandlers) {
                $sourceHandlers = $result.ActionHandlers
                if ($sourceHandlers -is [System.Collections.IDictionary]) {
                    foreach ($key in $sourceHandlers.Keys) {
                        $normalized = [string]$key
                        if (-not [string]::IsNullOrWhiteSpace($normalized)) {
                            $value = $sourceHandlers[$key]
                            if ($value -is [scriptblock]) {
                                $actionHandlers[$normalized.ToUpperInvariant()] = $value
                            }
                        }
                    }
                }
            }
            if ($result.PSObject.Properties.Name -contains 'Actions' -and $result.Actions) {
                $convertedActions = Convert-HrnActionsToUi -Actions $result.Actions -Severity $severity
                if ($convertedActions -and $convertedActions.Lines) {
                    $actionLines += @($convertedActions.Lines)
                }
                if ($convertedActions -and $convertedActions.Handlers) {
                    foreach ($k in $convertedActions.Handlers.Keys) {
                        $actionHandlers[$k] = $convertedActions.Handlers[$k]
                    }
                }
            }
            if ($result.PSObject.Properties.Name -contains 'Next' -and $result.Next) {
                $nextStep = [string]$result.Next
            }
        }
    } catch {
        $success = $false
        $resultTag = 'OK'
        $severity = 'CRIT'
        $outcome = @(Format-HrnSeverityOutcome -Severity 'CRIT' -Message (T 'ui.error_short'))
        $summary = @((T 'ui.error_log_hint'))
        $nextLines = @((T 'ui.error_log_hint'))
        $actionLines = @()
        $actionHandlers = @{}
        $detail = @($_.Exception.Message)
    }

    if ([string]::IsNullOrWhiteSpace($severity) -or $severity -eq 'OK') {
        $severity = Get-HrnResultSeverity -ResultTag $resultTag -Success $success
    } else {
        $severity = Normalize-HrnSeverity -Severity $severity
        if (-not $success -and $severity -eq 'OK') {
            $severity = 'CRIT'
        }
    }

    if ((Get-HrnSafeCount -Value $outcome) -eq 0) {
        $outcome = @("{0}: {1}" -f $severity, (T ("result.$resultTag.status")))
    } else {
        $outcome = Ensure-HrnSeverityPrefixedLines -Lines $outcome -Severity $severity
    }

    if ((Get-HrnSafeCount -Value $nextLines) -eq 0) {
        $nextLines = @((T ("result.$resultTag.next")))
    }

    $screenResult = Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag $resultTag -TestSummaryLines $testSummary -SummaryLines $summary -OutcomeLines $outcome -NextStepLines $nextLines -ActionLines $actionLines -DetailLines $detail -ActionHandlers $actionHandlers -Severity $severity -ShowDiag:$ShowDiag

    $summaryForLog = @()
    $summaryForLog += $testSummary
    $summaryForLog += $summary
    $summaryForLog += $outcome
    $summaryForLog += $nextLines
    $summaryForLog += $actionLines
    Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk $Risk -Success $success -ResultTag $resultTag -NextStep $nextStep -SummaryLines $summaryForLog -DetailLines $detail

    if ($screenResult -eq 'quit' -or $Script:QuitRequested) {
        exit
    }
}

function Invoke-HrnSafeActionRunner {
    param(
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$ModuleTitleKey,
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][scriptblock]$Runner,
        [switch]$ShowDiag
    )

    if (-not $Script:IntegrityOk) {
        Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -DetailLines @((T 'integrity.readonly_next'))
        Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'SAFE' -Success $false -ResultTag 'OK' -NextStep (T 'integrity.readonly_next')
        Exit-HrnIfQuitRequested
        return
    }

    if (-not (Confirm-HrnSafe)) {
        Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -DetailLines @((T 'ui.cancelled'))
        Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'SAFE' -Success $false -ResultTag 'OK' -NextStep (T 'ui.cancelled')
        Exit-HrnIfQuitRequested
        return
    }

    Invoke-HrnActionRunner -Module $Module -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -Risk 'SAFE' -Runner $Runner -ShowDiag:$ShowDiag
}

function Invoke-HrnSafeAdminActionRunner {
    param(
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$ModuleTitleKey,
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][scriptblock]$Runner,
        [switch]$ShowDiag
    )

    if (-not $Script:IntegrityOk) {
        Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -OutcomeLines @((T 'integrity.readonly_next'))
        Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'SAFE' -Success $false -ResultTag 'OK' -NextStep (T 'integrity.readonly_next')
        Exit-HrnIfQuitRequested
        return
    }

    if (-not (Confirm-HrnSafe)) {
        Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -OutcomeLines @((T 'ui.cancelled'))
        Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'SAFE' -Success $false -ResultTag 'OK' -NextStep (T 'ui.cancelled')
        Exit-HrnIfQuitRequested
        return
    }

    if (-not (Test-HrnIsAdmin)) {
        $ticketPath = New-HrnRiskTicket -Module $Module -ActionId $ActionId -Risk 'SAFE'
        $started = Start-HrnElevatedTicket -TicketPath $ticketPath
        if ($started) {
            Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -OutcomeLines @((T 'admin.elevate_started')) -DetailLines @($ticketPath)
            Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'SAFE' -Success $true -ResultTag 'OK' -NextStep (T 'admin.elevate_started')
            Update-HrnTicket -TicketPath $ticketPath -Status 'launched' -Result 'ELEVATED_REQUESTED'
        } else {
            Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -OutcomeLines @((T 'admin.elevate_failed')) -DetailLines @($ticketPath)
            Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'SAFE' -Success $false -ResultTag 'OK' -NextStep (T 'admin.elevate_failed')
            Update-HrnTicket -TicketPath $ticketPath -Status 'failed' -Result 'ELEVATION_FAILED'
        }
        Exit-HrnIfQuitRequested
        return
    }

    Invoke-HrnActionRunner -Module $Module -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -Risk 'SAFE' -Runner $Runner -ShowDiag:$ShowDiag
}

function Invoke-HrnRiskActionRunner {
    param(
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$ModuleTitleKey,
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][scriptblock]$Runner,
        [switch]$ShowDiag
    )

    if (-not $Script:IntegrityOk) {
        Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -OutcomeLines @((T 'integrity.readonly_next'))
        Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'RISK' -Success $false -ResultTag 'OK' -NextStep (T 'integrity.readonly_next')
        Exit-HrnIfQuitRequested
        return
    }

    if (-not (Confirm-HrnRiskDouble)) {
        Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -OutcomeLines @((T 'ui.cancelled'))
        Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'RISK' -Success $false -ResultTag 'OK' -NextStep (T 'ui.cancelled')
        Exit-HrnIfQuitRequested
        return
    }

    if (-not (Test-HrnIsAdmin)) {
        $ticketPath = New-HrnRiskTicket -Module $Module -ActionId $ActionId -Risk 'RISK'
        $started = Start-HrnElevatedTicket -TicketPath $ticketPath
        if ($started) {
            Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -OutcomeLines @((T 'admin.elevate_started')) -DetailLines @($ticketPath)
            Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'RISK' -Success $true -ResultTag 'OK' -NextStep (T 'admin.elevate_started')
            Update-HrnTicket -TicketPath $ticketPath -Status 'launched' -Result 'ELEVATED_REQUESTED'
        } else {
            Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -ResultTag 'OK' -OutcomeLines @((T 'admin.elevate_failed')) -DetailLines @($ticketPath)
            Write-HrnActionResultLog -Module $Module -ActionId $ActionId -Risk 'RISK' -Success $false -ResultTag 'OK' -NextStep (T 'admin.elevate_failed')
            Update-HrnTicket -TicketPath $ticketPath -Status 'failed' -Result 'ELEVATION_FAILED'
        }
        Exit-HrnIfQuitRequested
        return
    }

    Invoke-HrnActionRunner -Module $Module -ModuleTitleKey $ModuleTitleKey -ActionId $ActionId -Risk 'RISK' -Runner $Runner -ShowDiag:$ShowDiag
}

function Invoke-HrnNetPingPack {
    Invoke-HrnActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_PING_PACK' -Risk 'READ' -Runner {
        $progressMessage = T 'ui.working'
        $progress = {
            param($Percent, $StepName)
            Show-HrnProgressBar -Percent ([int]$Percent) -Message $progressMessage
        }

        try {
            $state = Get-HrnNetState -ProgressCallback $progress
        } finally {
            Clear-HrnInlineStatus
        }

        $tag = Resolve-HrnNetPingPackTag -State $state
        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            TestSummary = (Get-HrnNetTestSummaryLines -State $state)
            Outcome = (Get-HrnNetPingOutcomeLines -ResultTag $tag)
            Detail = (Get-HrnNetDetailLines -State $state)
        }
    }
}

function Invoke-HrnNetXDiag {
    Invoke-HrnActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_X_DIAG' -Risk 'READ' -Runner {
        $state = Get-HrnNetState
        $tag = Resolve-HrnNetDiagTag -State $state
        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            TestSummary = (Get-HrnNetTestSummaryLines -State $state)
            Detail = (Get-HrnNetDetailLines -State $state)
        }
    } -ShowDiag
}

function Invoke-HrnNetTracertAction {
    Invoke-HrnActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_TRACERT' -Risk 'READ' -Runner {
        $target = '1.1.1.1'
        $maxHops = 12
        $message = T 'ui.working'

        $jobResult = Invoke-HrnWithSpinner -Message $message -ArgumentList @($target, $maxHops) -ScriptBlock {
            param($Target, $MaxHops)

            $text = tracert -d -h $MaxHops $Target 2>&1 | Out-String
            [pscustomobject]@{
                Output = $text
            }
        }

        $raw = ''
        if ($jobResult -and $jobResult.PSObject.Properties.Name -contains 'Output' -and $jobResult.Output) {
            $raw = [string]$jobResult.Output
        }

        $lines = @($raw -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $hasFailure = ($raw -match '(Unable to resolve|could not find host|Destination host unreachable|General failure|timed out)')
        $resultTag = if ($hasFailure) { 'NET_WAN_OR_ISP_FAIL' } else { 'OK' }
        $outcomeText = if ($hasFailure) { T 'net.tracert_outcome_fail' } else { T 'net.tracert_outcome_ok' }

        [pscustomobject]@{
            Success = (-not $hasFailure)
            ResultTag = $resultTag
            TestSummary = @("{0}: {1}" -f (T 'ui.target_label'), $target)
            Outcome = @($outcomeText)
            Detail = @($lines | Select-Object -First 10)
        }
    }
}

function Convert-HrnBytes {
    param([double]$Bytes)

    if ($Bytes -lt 0) { $Bytes = 0 }
    if ($Bytes -ge 1TB) { return "{0:N2} TB" -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return "{0:N2} GB" -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return "{0:N2} MB" -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return "{0:N2} KB" -f ($Bytes / 1KB) }
    return "{0:N0} B" -f $Bytes
}

function Get-HrnCDriveInfo {
    try {
        $drive = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction Stop
        if (-not $drive -or [double]$drive.Size -le 0) {
            return $null
        }

        $free = [double]$drive.FreeSpace
        $total = [double]$drive.Size
        $freePct = [int][Math]::Round(($free / $total) * 100, 0)
        return [pscustomobject]@{
            FreeBytes = $free
            TotalBytes = $total
            FreePercent = $freePct
        }
    } catch {
        return $null
    }
}

function Get-HrnPendingReboot {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    )

    foreach ($path in $paths) {
        if (Test-Path -LiteralPath $path) {
            return $true
        }
    }

    try {
        $value = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'PendingFileRenameOperations' -ErrorAction SilentlyContinue
        if ($value -and $value.PendingFileRenameOperations) {
            return $true
        }
    } catch {
    }

    return $false
}

function Get-HrnDownloadsPath {
    return (Join-Path $env:USERPROFILE 'Downloads')
}

function Get-HrnFolderBytes {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return 0
    }
    try {
        $sum = Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum
        if ($sum -and $sum.Sum) {
            return [double]$sum.Sum
        }
    } catch {
    }
    return 0
}

function Start-HrnShortcutTarget {
    param(
        [Parameter(Mandatory = $true)][string]$Target,
        [string]$ArgumentList
    )

    try {
        if ([string]::IsNullOrWhiteSpace($ArgumentList)) {
            Start-Process -FilePath $Target -ErrorAction Stop | Out-Null
        } else {
            Start-Process -FilePath $Target -ArgumentList $ArgumentList -ErrorAction Stop | Out-Null
        }
        return $true
    } catch {
        return $false
    }
}

function Get-HrnPerfSnapshot {
    $cpuLoad = $null
    $memAvailPct = $null
    $memUsedPct = $null
    $diskFreePct = $null
    $diskTimePct = $null
    $topProcesses = @()
    $detail = @()

    try {
        $cpuSample = Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | Measure-Object -Property LoadPercentage -Average
        if ($cpuSample -and $cpuSample.Average -ne $null) {
            $cpuLoad = [int][Math]::Round([double]$cpuSample.Average, 0)
        }
    } catch {
        $detail += "CPU: $($_.Exception.Message)"
    }

    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        $totalKb = [double]$os.TotalVisibleMemorySize
        $freeKb = [double]$os.FreePhysicalMemory
        if ($totalKb -gt 0) {
            $memAvailPct = [int][Math]::Round(($freeKb / $totalKb) * 100, 0)
            $memUsedPct = 100 - $memAvailPct
        }
    } catch {
        $detail += "RAM: $($_.Exception.Message)"
    }

    $driveInfo = Get-HrnCDriveInfo
    if ($driveInfo) {
        $diskFreePct = [int]$driveInfo.FreePercent
    } else {
        $detail += 'Disk: C sürücüsü bilgisi alınamadı.'
    }

    try {
        $counter = Get-Counter '\PhysicalDisk(_Total)\% Disk Time' -ErrorAction Stop
        if ($counter -and $counter.CounterSamples.Count -gt 0) {
            $diskTimePct = [int][Math]::Round([double]$counter.CounterSamples[0].CookedValue, 0)
        }
    } catch {
    }

    try {
        $topProcesses = Get-Process -ErrorAction Stop | Sort-Object CPU -Descending | Select-Object -First 5 | ForEach-Object {
            [pscustomobject]@{
                Name = $_.ProcessName
                Id = $_.Id
                Cpu = if ($_.CPU -ne $null) { [double]::Parse(("{0:N1}" -f $_.CPU), [System.Globalization.CultureInfo]::InvariantCulture) } else { 0 }
                WsMb = [math]::Round($_.WS / 1MB, 1)
            }
        }
    } catch {
        $detail += "Process: $($_.Exception.Message)"
    }

    return [pscustomobject]@{
        CpuPercent = $cpuLoad
        MemAvailPercent = $memAvailPct
        MemUsedPercent = $memUsedPct
        DiskFreePercent = $diskFreePct
        DiskTimePercent = $diskTimePct
        TopProcesses = $topProcesses
        Detail = $detail
    }
}

function Invoke-HrnPerfXDiag {
    Invoke-HrnActionRunner -Module 'PERF' -ModuleTitleKey 'module.perf.title' -ActionId 'PERF_X_DIAG' -Risk 'READ' -Runner {
        $snap = Get-HrnPerfSnapshot
        $tag = 'PERF_NORMAL_RESOURCES_BUT_HANGS'

        if ($snap.DiskFreePercent -ne $null -and $snap.DiskFreePercent -lt 10) {
            $tag = 'PERF_LOW_DISK_SPACE'
        } elseif ($snap.CpuPercent -ne $null -and $snap.CpuPercent -ge 85) {
            $tag = 'PERF_CPU_PRESSURE'
        } elseif ($snap.MemAvailPercent -ne $null -and $snap.MemAvailPercent -lt 20) {
            $tag = 'PERF_MEMORY_PRESSURE'
        } elseif ((($snap.DiskTimePercent -ne $null) -and $snap.DiskTimePercent -ge 80) -or (($snap.DiskFreePercent -ne $null) -and $snap.DiskFreePercent -lt 15)) {
            $tag = 'PERF_DISK_PRESSURE'
        }

        $cpuText = if ($snap.CpuPercent -ne $null) { "{0}%" -f $snap.CpuPercent } else { '-' }
        $ramText = if ($snap.MemAvailPercent -ne $null) { "{0}% boş" -f $snap.MemAvailPercent } else { '-' }
        $diskText = if ($snap.DiskFreePercent -ne $null) { "{0}% boş" -f $snap.DiskFreePercent } else { '-' }
        $diskTimeText = if ($snap.DiskTimePercent -ne $null) { "{0}%" -f $snap.DiskTimePercent } else { '-' }
        $detail = @("CPU=$cpuText | RAM=$ramText | DiskFree=$diskText | DiskTime=$diskTimeText")
        $detail += $snap.Detail
        if ($snap.TopProcesses) {
            $detail += '- Top CPU süreçleri:'
            foreach ($proc in $snap.TopProcesses) {
                $detail += ("  {0} (PID {1}) CPU={2} WS={3}MB" -f $proc.Name, $proc.Id, $proc.Cpu, $proc.WsMb)
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            TestSummary = @("CPU: $cpuText | RAM: $ramText | Disk: $diskText | DiskTime: $diskTimeText")
            Detail = $detail
        }
    } -ShowDiag
}

function Invoke-HrnPerfFastSummaryAction {
    Invoke-HrnActionRunner -Module 'PERF' -ModuleTitleKey 'module.perf.title' -ActionId 'PERF_FAST_SUMMARY' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $diskWarn = [int]$thresholds.storage.lowDiskWarnPct
        $diskCrit = [int]$thresholds.storage.lowDiskCritPct
        $snap = Get-HrnPerfSnapshot
        $cpuText = if ($snap.CpuPercent -ne $null) { "{0}%" -f $snap.CpuPercent } else { '-' }
        $ramText = if ($snap.MemAvailPercent -ne $null) { "{0}% boş" -f $snap.MemAvailPercent } else { '-' }
        $diskText = if ($snap.DiskFreePercent -ne $null) { "{0}% boş" -f $snap.DiskFreePercent } else { '-' }
        $diskTimeText = if ($snap.DiskTimePercent -ne $null) { "{0}%" -f $snap.DiskTimePercent } else { '-' }
        $severity = 'OK'
        $outcome = 'Hızlı özet alındı.'
        if (($snap.MemAvailPercent -ne $null -and $snap.MemAvailPercent -lt 10) -or ($snap.DiskFreePercent -ne $null -and $snap.DiskFreePercent -lt $diskCrit)) {
            $severity = 'CRIT'
            if ($snap.MemAvailPercent -ne $null -and $snap.MemAvailPercent -lt 10) {
                $outcome = 'RAM kritik seviyede düşük. Arka plandaki yüksek bellek kullanan süreçleri kapatın.'
            } else {
                $outcome = 'C sürücüsünde kritik boş alan uyarısı var. Depolama temizliği önerilir.'
            }
        } elseif (($snap.MemAvailPercent -ne $null -and $snap.MemAvailPercent -lt 20) -or ($snap.DiskFreePercent -ne $null -and $snap.DiskFreePercent -lt $diskWarn)) {
            $severity = 'WARN'
            $outcome = 'Kaynak baskısı artmış görünüyor. Süreçleri ve disk alanını kontrol edin.'
        }

        $actions = @()
        if ($severity -eq 'WARN') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'perf.summary_action_startup')
                Handler = { Invoke-HrnPerfStartupShortcutAction }
            }
        } elseif ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = (T 'perf.summary_action_restart_explorer')
                Handler = { Invoke-HrnPerfRestartExplorerAction }
            }
            $actions += [pscustomobject]@{
                Key = 'X'
                Type = 'SHORTCUT'
                Label = (T 'perf.summary_action_diag')
                Handler = { Invoke-HrnPerfXDiag }
            }
        }

        $detail = @()
        $detail += $snap.Detail
        if ($snap.TopProcesses) {
            $detail += '- Top CPU süreçleri:'
            foreach ($proc in $snap.TopProcesses) {
                $detail += ("  {0} (PID {1}) CPU={2} WS={3}MB" -f $proc.Name, $proc.Id, $proc.Cpu, $proc.WsMb)
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Severity = $severity
            TestSummary = @("CPU: $cpuText | RAM: $ramText | Disk: $diskText | DiskTime: $diskTimeText")
            Summary = @("Eşikler: RAM<20% WARN, <10% CRIT | C: boş<$diskWarn% WARN, <$diskCrit% CRIT")
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message $outcome)
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnPerfCpuTopAction {
    Invoke-HrnActionRunner -Module 'PERF' -ModuleTitleKey 'module.perf.title' -ActionId 'PERF_CPU_TOP' -Risk 'READ' -Runner {
        $rows = @()
        try {
            $rows = Get-Process -ErrorAction Stop | Sort-Object CPU -Descending | Select-Object -First 10 | ForEach-Object {
                "{0} | PID={1} | CPU={2:N1} | WS={3:N1}MB" -f $_.ProcessName, $_.Id, $_.CPU, ($_.WS / 1MB)
            }
        } catch {
            $rows = @("Top CPU süreçleri alınamadı: $($_.Exception.Message)")
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            TestSummary = @("En yüksek CPU kullanan {0} süreç listelendi." -f $rows.Count)
            Summary = $rows
            Outcome = @("CPU yoğun süreç listesi hazır.")
            Detail = $rows
        }
    }
}

function Invoke-HrnPerfRamPressureAction {
    Invoke-HrnActionRunner -Module 'PERF' -ModuleTitleKey 'module.perf.title' -ActionId 'PERF_RAM_PRESSURE' -Risk 'READ' -Runner {
        $availPct = $null
        $pageInfo = '-'
        try {
            $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
            $totalKb = [double]$os.TotalVisibleMemorySize
            $freeKb = [double]$os.FreePhysicalMemory
            if ($totalKb -gt 0) {
                $availPct = [int][Math]::Round(($freeKb / $totalKb) * 100, 0)
            }
        } catch {
        }

        try {
            $page = Get-CimInstance -ClassName Win32_PageFileUsage -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($page) {
                $pageInfo = "{0}MB used / {1}MB peak" -f $page.AllocatedBaseSize, $page.PeakUsage
            }
        } catch {
        }

        $tag = 'OK'
        $severity = 'OK'
        $outcome = 'Bellek basıncı normal.'
        if ($availPct -ne $null -and $availPct -lt 10) {
            $tag = 'PERF_MEMORY_PRESSURE'
            $severity = 'CRIT'
            $outcome = 'Bellek kritik seviyede düşük. Uygulama kapanmaları görülebilir.'
        } elseif ($availPct -ne $null -and $availPct -lt 20) {
            $tag = 'PERF_MEMORY_PRESSURE'
            $severity = 'WARN'
            $outcome = 'Bellek düşük. Arka plan süreçlerini azaltın.'
        }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'perf.ram_action_taskmgr')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'taskmgr.exe'
                    return 'STAY'
                }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = (T 'perf.ram_action_restart_explorer')
                Handler = { Invoke-HrnPerfRestartExplorerAction }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = @("Kullanılabilir RAM: {0}" -f $(if ($availPct -ne $null) { "$availPct%" } else { '-' }))
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message $outcome)
            Detail = @("PageFile: $pageInfo")
            Actions = $actions
        }
    }
}

function Invoke-HrnPerfDiskPressureAction {
    Invoke-HrnActionRunner -Module 'PERF' -ModuleTitleKey 'module.perf.title' -ActionId 'PERF_DISK_PRESSURE' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $diskWarn = [int]$thresholds.storage.lowDiskWarnPct
        $diskCrit = [int]$thresholds.storage.lowDiskCritPct
        $drive = Get-HrnCDriveInfo
        $diskTime = $null
        try {
            $counter = Get-Counter '\PhysicalDisk(_Total)\% Disk Time' -ErrorAction Stop
            if ($counter -and $counter.CounterSamples.Count -gt 0) {
                $diskTime = [int][Math]::Round([double]$counter.CounterSamples[0].CookedValue, 0)
            }
        } catch {
        }

        $freePct = if ($drive) { [int]$drive.FreePercent } else { $null }
        $tag = 'OK'
        $severity = 'OK'
        $outcome = 'Disk basıncı kritik görünmüyor.'
        if (($freePct -ne $null -and $freePct -lt $diskCrit) -or ($diskTime -ne $null -and $diskTime -ge 90)) {
            $tag = 'PERF_DISK_PRESSURE'
            $severity = 'CRIT'
            $outcome = 'Disk baskısı yüksek. Temizlik veya I/O yoğun süreç kontrolü önerilir.'
        } elseif (($freePct -ne $null -and $freePct -lt $diskWarn) -or ($diskTime -ne $null -and $diskTime -ge 80)) {
            $tag = 'PERF_DISK_PRESSURE'
            $severity = 'WARN'
            $outcome = 'Diskte baskı artmış görünüyor. Büyük dosya/süreç analizi yapın.'
        }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'perf.disk_action_cleanup')
                Handler = { Invoke-HrnStorageWindowsCleanShortcutAction }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = (T 'perf.disk_action_temp_clean')
                Handler = { Invoke-HrnStorageTempCleanExecuteAction }
            }
            $actions += [pscustomobject]@{
                Key = 'X'
                Type = 'SHORTCUT'
                Label = (T 'perf.disk_action_storage_diag')
                Handler = { Invoke-HrnStorageXDiagAction }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = @("C: boş alan: {0} | Disk Time: {1}" -f $(if ($freePct -ne $null) { "$freePct%" } else { '-' }), $(if ($diskTime -ne $null) { "$diskTime%" } else { '-' }))
            Summary = @("Eşikler: C boş<$diskWarn% WARN, <$diskCrit% CRIT")
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message $outcome)
            Detail = @("C: Free={0} / Total={1}" -f $(if ($drive) { Convert-HrnBytes -Bytes $drive.FreeBytes } else { '-' }), $(if ($drive) { Convert-HrnBytes -Bytes $drive.TotalBytes } else { '-' }))
            Actions = $actions
        }
    }
}

function Invoke-HrnPerfStartupShortcutAction {
    Invoke-HrnActionRunner -Module 'PERF' -ModuleTitleKey 'module.perf.title' -ActionId 'PERF_STARTUP_SHORTCUT' -Risk 'READ' -Runner {
        $opened = Start-HrnShortcutTarget -Target 'taskmgr.exe'
        $hkcuCount = 0
        $hklmCount = 0

        try {
            $props = (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue).PSObject.Properties
            $hkcuCount = @($props | Where-Object { $_.Name -notin @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider') }).Count
        } catch {
        }
        try {
            $props = (Get-ItemProperty -Path 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue).PSObject.Properties
            $hklmCount = @($props | Where-Object { $_.Name -notin @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider') }).Count
        } catch {
        }

        [pscustomobject]@{
            Success = $opened
            ResultTag = 'OK'
            TestSummary = @("Run key kayıtları: HKCU=$hkcuCount | HKLM=$hklmCount")
            Outcome = @("Task Manager açıldı. Başlangıç sekmesine geçip yüksek etki uygulamalarını kontrol edin.")
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnPerfEventErrorsShortcutAction {
    Invoke-HrnActionRunner -Module 'PERF' -ModuleTitleKey 'module.perf.title' -ActionId 'PERF_EVENT_ERRORS_SHORTCUT' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $systemWarn = [int]$thresholds.health.systemErrWarn
        $systemCrit = [int]$thresholds.health.systemErrCrit
        $appWarn = [int]$thresholds.health.appErrWarn
        $appCrit = [int]$thresholds.health.appErrCrit
        $since = (Get-Date).AddDays(-7)
        $summary = Invoke-HrnWithSpinner -Message (T 'ui.working') -ArgumentList @($since) -ScriptBlock {
            param($Since)

            $rows = @()
            $providerByLog = @{}
            $idByLog = @{}
            $sourceEventByLog = @{}
            $examples = @()
            foreach ($log in @('System', 'Application')) {
                try {
                    $events = Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = $Since; Level = 1, 2 } -ErrorAction Stop
                    $rows += [pscustomobject]@{ Log = $log; Count = @($events).Count }
                    $providerByLog[$log] = @($events | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 10 | ForEach-Object {
                        [pscustomobject]@{ Provider = $_.Name; Count = $_.Count }
                    })
                    $idByLog[$log] = @($events | Group-Object Id | Sort-Object Count -Descending | Select-Object -First 5 | ForEach-Object {
                        [pscustomobject]@{ Id = $_.Name; Count = $_.Count }
                    })
                    $sourceEventByLog[$log] = @($events | Group-Object { "{0}|{1}" -f $_.ProviderName, $_.Id } | Sort-Object Count -Descending | Select-Object -First 10 | ForEach-Object {
                        $parts = $_.Name -split '\|', 2
                        [pscustomobject]@{ Provider = $parts[0]; Id = $parts[1]; Count = $_.Count }
                    })
                    $examples += @($events | Sort-Object TimeCreated -Descending | Select-Object -First 3 | ForEach-Object {
                        $msg = ''
                        try { $msg = [string]$_.Message } catch {}
                        $msg = ($msg -replace "(`r|`n)+", ' ').Trim()
                        if ($msg.Length -gt 120) { $msg = $msg.Substring(0, 120) + '...' }
                        [pscustomobject]@{
                            Time = $_.TimeCreated.ToString('yyyy-MM-dd HH:mm')
                            Provider = $_.ProviderName
                            Id = $_.Id
                            Message = $msg
                        }
                    })
                } catch {
                    $rows += [pscustomobject]@{ Log = $log; Count = 0 }
                    $providerByLog[$log] = @()
                    $idByLog[$log] = @()
                    $sourceEventByLog[$log] = @()
                }
            }
            return [pscustomobject]@{
                Rows = $rows
                ProviderByLog = $providerByLog
                IdByLog = $idByLog
                SourceEventByLog = $sourceEventByLog
                Examples = @($examples | Sort-Object Time -Descending | Select-Object -First 5)
            }
        }

        $systemCount = 0
        $appCount = 0
        foreach ($row in $summary.Rows) {
            if ($row.Log -eq 'System') { $systemCount = [int]$row.Count }
            if ($row.Log -eq 'Application') { $appCount = [int]$row.Count }
        }
        $severity = 'OK'
        if ($systemCount -gt $systemCrit -or $appCount -gt $appCrit) {
            $severity = 'CRIT'
        } elseif ($systemCount -gt $systemWarn -or $appCount -gt $appWarn) {
            $severity = 'WARN'
        }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'perf.event_action_open')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'eventvwr.msc'
                    return 'STAY'
                }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'X'
                Type = 'SHORTCUT'
                Label = (T 'perf.event_action_diag')
                Handler = { Invoke-HrnPerfXDiag }
            }
        }

        $detail = @()
        foreach ($logName in @('System', 'Application')) {
            $detail += ("[{0}] Top Providers" -f $logName)
            foreach ($item in @($summary.ProviderByLog[$logName] | Select-Object -First 10)) {
                $detail += ("{0} | Count={1}" -f $item.Provider, $item.Count)
            }
            $detail += ("[{0}] Top EventId" -f $logName)
            foreach ($item in @($summary.IdByLog[$logName] | Select-Object -First 5)) {
                $detail += ("EventId={0} | Count={1}" -f $item.Id, $item.Count)
            }
            $detail += ("[{0}] Top Source+EventId" -f $logName)
            foreach ($item in @($summary.SourceEventByLog[$logName] | Select-Object -First 10)) {
                $detail += ("{0} | Id={1} | Count={2}" -f $item.Provider, $item.Id, $item.Count)
            }
        }
        $detail += '[Son 5 Örnek]'
        foreach ($item in $summary.Examples) {
            $detail += ("{0} | {1} | Id={2} | {3}" -f $item.Time, $item.Provider, $item.Id, $item.Message)
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $(if ($severity -eq 'OK') { 'PERF_NORMAL_RESOURCES_BUT_HANGS' } else { 'PERF_SHELL_HANG_SUSPECT' })
            Severity = $severity
            TestSummary = @("7 gün: System Hata=$systemCount | Application Hata=$appCount")
            Summary = @("Eşikler: System>$systemWarn WARN, >$systemCrit CRIT | Application>$appWarn WARN, >$appCrit CRIT")
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message 'Olay hata özeti hazır.')
            NextSteps = @($(if ($severity -eq 'OK') { 'Kritik hata yoğunluğu görünmüyor.' } else { 'Event Viewer üzerinden yüksek kaynaklı EventId kayıtlarını inceleyin.' }))
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnPerfRestartExplorerAction {
    Invoke-HrnSafeActionRunner -Module 'PERF' -ModuleTitleKey 'module.perf.title' -ActionId 'PERF_RESTART_EXPLORER' -Runner {
        try {
            Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Process explorer.exe -ErrorAction Stop | Out-Null
            [pscustomobject]@{
                Success = $true
                ResultTag = 'OK'
                Outcome = @('Explorer yeniden başlatıldı.')
                Detail = @('explorer.exe stop/start tamamlandı.')
            }
        } catch {
            [pscustomobject]@{
                Success = $false
                ResultTag = 'PERF_SHELL_HANG_SUSPECT'
                Outcome = @('Explorer yeniden başlatılamadı. Detay için logu kontrol edin.')
                Detail = @($_.Exception.Message)
            }
        }
    }
}

function Invoke-HrnPerfUptimeInfoAction {
    Invoke-HrnActionRunner -Module 'PERF' -ModuleTitleKey 'module.perf.title' -ActionId 'PERF_UPTIME_INFO' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $warnDays = [int]$thresholds.perf.uptimeWarnDays
        $uptimeText = '-'
        $days = 0
        $span = $null
        $lastBoot = $null

        try {
            $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
            $bootRaw = $os.LastBootUpTime
            if ($bootRaw -is [datetime]) {
                $lastBoot = [datetime]$bootRaw
            } elseif ($bootRaw) {
                $bootRawText = [string]$bootRaw
                if ($bootRawText -match '^\d{14}\.\d{6}[+-]\d{3}$') {
                    $lastBoot = [Management.ManagementDateTimeConverter]::ToDateTime($bootRawText)
                } else {
                    $parsedDate = [datetime]::MinValue
                    if ([datetime]::TryParse($bootRawText, [ref]$parsedDate)) {
                        $lastBoot = $parsedDate
                    }
                }
            }
        } catch {
        }

        if ($lastBoot) {
            $span = (Get-Date) - $lastBoot
        } else {
            try {
                $counter = Get-Counter '\System\System Up Time' -ErrorAction Stop
                if ($counter -and $counter.CounterSamples.Count -gt 0) {
                    $seconds = [double]$counter.CounterSamples[0].CookedValue
                    if ($seconds -ge 0) {
                        $span = [TimeSpan]::FromSeconds([int64][Math]::Round($seconds))
                    }
                }
            } catch {
            }
        }

        $severity = 'OK'
        $outcome = 'Uptime normal aralıkta.'
        if ($span) {
            $days = [int][Math]::Floor($span.TotalDays)
            $uptimeText = "{0} gün {1} saat {2} dk" -f $days, $span.Hours, $span.Minutes
            if ($days -ge $warnDays) {
                $severity = 'WARN'
                $outcome = 'Uzun uptime tespit edildi. Yeniden başlatmayı düşünün.'
            }
        } else {
            $severity = 'WARN'
            $outcome = 'Uptime bilgisi alınamadı.'
        }

        $actions = @()
        if ($severity -eq 'WARN') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'perf.uptime_action_taskmgr')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'taskmgr.exe'
                    return 'STAY'
                }
            }
        }
        [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Severity = $severity
            TestSummary = @("Uptime: $uptimeText")
            Summary = @("Eşik: >$warnDays gün => WARN")
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message $outcome)
            Detail = @($(if ($lastBoot) { "Last boot: {0}" -f $lastBoot.ToString('yyyy-MM-dd HH:mm:ss') } else { 'Last boot: -' }))
            Actions = $actions
        }
    }
}

function Invoke-HrnNetIpConfigAllAction {
    Invoke-HrnActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_IPCONFIG_ALL' -Risk 'READ' -Runner {
        try {
            $raw = ipconfig /all 2>&1 | Out-String
            $lines = @($raw -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            [pscustomobject]@{
                Success = $true
                ResultTag = 'OK'
                TestSummary = @('ipconfig /all çıktısı alındı.')
                Outcome = @('IP yapılandırma raporu hazır.')
                Detail = @($lines | Select-Object -First 80)
            }
        } catch {
            [pscustomobject]@{
                Success = $false
                ResultTag = 'NET_DHCP_NO_IP'
                Outcome = @('IP yapılandırma raporu alınamadı.')
                Detail = @($_.Exception.Message)
            }
        }
    }
}

function Invoke-HrnNetRenewIpAction {
    Invoke-HrnSafeActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_RENEW_IP' -Runner {
        $details = @()
        $success = $true

        try {
            $release = ipconfig /release 2>&1 | Out-String
            $details += @($release -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 20)
        } catch {
            $success = $false
            $details += ("release: {0}" -f $_.Exception.Message)
        }

        try {
            $renew = ipconfig /renew 2>&1 | Out-String
            $details += @($renew -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 20)
        } catch {
            $success = $false
            $details += ("renew: {0}" -f $_.Exception.Message)
        }

        [pscustomobject]@{
            Success = $success
            ResultTag = $(if ($success) { 'OK' } else { 'NET_DHCP_NO_IP' })
            TestSummary = @('IP release/renew komutları çalıştırıldı.')
            Outcome = @($(if ($success) { 'IP yenileme işlemi tamamlandı.' } else { 'IP yenileme işlemi tamamlanamadı.' }))
            Detail = $details
        }
    }
}

function Invoke-HrnNetFlushDnsAction {
    Invoke-HrnSafeActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_FLUSH_DNS' -Runner {
        Invoke-HrnNetFlushDns
    }
}

function Invoke-HrnNetNslookupAction {
    Invoke-HrnActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_NSLOOKUP' -Risk 'READ' -Runner {
        Invoke-HrnNetNslookup
    }
}

function Invoke-HrnNetProxyCheckAction {
    Invoke-HrnActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_PROXY_CHECK' -Risk 'READ' -Runner {
        Invoke-HrnNetProxyCheck
    }
}

function Invoke-HrnNetProxySetDirectAction {
    Invoke-HrnSafeActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_PROXY_SET_DIRECT' -Runner {
        Invoke-HrnNetProxySetDirect
    }
}

function Invoke-HrnActionById {
    param([Parameter(Mandatory = $true)][string]$ActionId)

    switch ($ActionId) {
        'NET_STACK_RESET' { return Invoke-HrnNetStackReset }
        'HEALTH_SFC_SCAN' { return Invoke-HrnHealthSfcScanCore }
        'HEALTH_DISM_RESTORE' { return Invoke-HrnHealthDismRestoreCore }
        'HEALTH_UPDATE_RESET_COMPONENTS' { return Invoke-HrnHealthUpdateResetComponentsCore }
        'HEALTH_CHKDSK_SCHEDULE' { return Invoke-HrnHealthChkdskScheduleCore }
        'DEV_AUDIO_SERVICES_REFRESH' { return Invoke-HrnDevAudioServicesRefreshCore }
        default { throw "Unknown elevated action: $ActionId" }
    }
}

function Invoke-HrnNetStackResetAction {
    if (-not $Script:IntegrityOk) {
        Show-HrnActionScreen -ModuleTitleKey 'module.net.title' -ActionId 'NET_STACK_RESET' -ResultTag 'OK' -DetailLines @((T 'integrity.readonly_next'))
        Write-HrnActionResultLog -Module 'NET' -ActionId 'NET_STACK_RESET' -Risk 'RISK' -Success $false -ResultTag 'OK' -NextStep (T 'integrity.readonly_next')
        Exit-HrnIfQuitRequested
        return
    }

    if (-not (Confirm-HrnRiskDouble)) {
        Show-HrnActionScreen -ModuleTitleKey 'module.net.title' -ActionId 'NET_STACK_RESET' -ResultTag 'OK' -DetailLines @((T 'ui.cancelled'))
        Write-HrnActionResultLog -Module 'NET' -ActionId 'NET_STACK_RESET' -Risk 'RISK' -Success $false -ResultTag 'OK' -NextStep (T 'ui.cancelled')
        Exit-HrnIfQuitRequested
        return
    }

    if (-not (Test-HrnIsAdmin)) {
        $ticketPath = New-HrnRiskTicket -Module 'NET' -ActionId 'NET_STACK_RESET' -Risk 'RISK'
        $started = Start-HrnElevatedTicket -TicketPath $ticketPath
        if ($started) {
            Show-HrnActionScreen -ModuleTitleKey 'module.net.title' -ActionId 'NET_STACK_RESET' -ResultTag 'OK' -DetailLines @((T 'admin.elevate_started'), $ticketPath)
            Write-HrnActionResultLog -Module 'NET' -ActionId 'NET_STACK_RESET' -Risk 'RISK' -Success $true -ResultTag 'OK' -NextStep (T 'admin.elevate_started')
            Update-HrnTicket -TicketPath $ticketPath -Status 'launched' -Result 'ELEVATED_REQUESTED'
        } else {
            Show-HrnActionScreen -ModuleTitleKey 'module.net.title' -ActionId 'NET_STACK_RESET' -ResultTag 'OK' -DetailLines @((T 'admin.elevate_failed'), $ticketPath)
            Write-HrnActionResultLog -Module 'NET' -ActionId 'NET_STACK_RESET' -Risk 'RISK' -Success $false -ResultTag 'OK' -NextStep (T 'admin.elevate_failed')
            Update-HrnTicket -TicketPath $ticketPath -Status 'failed' -Result 'ELEVATION_FAILED'
        }
        Exit-HrnIfQuitRequested
        return
    }

    Invoke-HrnActionRunner -Module 'NET' -ModuleTitleKey 'module.net.title' -ActionId 'NET_STACK_RESET' -Risk 'RISK' -Runner {
        Invoke-HrnNetStackReset
    }
}

function Invoke-HrnNetRecommendedSafe {
    $state = Get-HrnNetState
    $tag = Resolve-HrnNetDiagTag -State $state
    $actionId = Get-HrnNetRecommendedSafeAction -ResultTag $tag
    if ([string]::IsNullOrWhiteSpace($actionId)) {
        Show-HrnActionScreen -ModuleTitleKey 'module.net.title' -ActionId 'NET_X_DIAG' -ResultTag $tag -DetailLines @((T 'ui.not_available')) -ShowDiag
        Write-HrnActionResultLog -Module 'NET' -ActionId 'NET_X_DIAG' -Risk 'READ' -Success $true -ResultTag $tag -NextStep (T 'ui.not_available')
        Exit-HrnIfQuitRequested
        return
    }

    switch ($actionId) {
        'NET_RENEW_IP' { Invoke-HrnNetRenewIpAction }
        'NET_FLUSH_DNS' { Invoke-HrnNetFlushDnsAction }
        'NET_PROXY_SET_DIRECT' { Invoke-HrnNetProxySetDirectAction }
        default {
            Show-HrnActionScreen -ModuleTitleKey 'module.net.title' -ActionId 'NET_X_DIAG' -ResultTag $tag -DetailLines @((T 'ui.not_available')) -ShowDiag
            Write-HrnActionResultLog -Module 'NET' -ActionId 'NET_X_DIAG' -Risk 'READ' -Success $false -ResultTag $tag -NextStep (T 'ui.not_available')
            Exit-HrnIfQuitRequested
        }
    }
}

function Invoke-HrnNetMenuAction {
    param([Parameter(Mandatory = $true)][string]$ActionId)

    switch ($ActionId) {
        'NET_PING_PACK' { Invoke-HrnNetPingPack; return }
        'NET_X_DIAG' { Invoke-HrnNetXDiag; return }
        'NET_IPCONFIG_ALL' { Invoke-HrnNetIpConfigAllAction; return }
        'NET_RENEW_IP' { Invoke-HrnNetRenewIpAction; return }
        'NET_FLUSH_DNS' { Invoke-HrnNetFlushDnsAction; return }
        'NET_NSLOOKUP' { Invoke-HrnNetNslookupAction; return }
        'NET_TRACERT' { Invoke-HrnNetTracertAction; return }
        'NET_PROXY_CHECK' { Invoke-HrnNetProxyCheckAction; return }
        'NET_PROXY_SET_DIRECT' { Invoke-HrnNetProxySetDirectAction; return }
        'NET_STACK_RESET' { Invoke-HrnNetStackResetAction; return }
    }
}

function Show-HrnNetRiskMenu {
    if (-not $Script:IntegrityOk) {
        Clear-Host
        Show-HrnHeader -ModuleTitle (T 'module.net.title')
        Write-Host (T 'integrity.readonly_next')
        Pause-Hrn
        return
    }

    while ($true) {
        Clear-Host
        Show-HrnHeader -ModuleTitle (T 'module.net.title')
        $pad = Get-HrnMenuPadWidth -ActionIds @('NET_STACK_RESET')
        Write-Host ("1) {0}" -f (Format-HrnPaddedMenuLabel -ActionId 'NET_STACK_RESET' -PadWidth $pad))
        Write-Host ("0) {0}" -f (T 'ui.back'))
        Write-Host ("Q) {0}" -f (T 'ui.quit'))
        $shortcutLine = Get-HrnShortcutHint -Keys @('0', 'Q')
        if ($shortcutLine) {
            Write-Host $shortcutLine
        }

        $choice = (Read-Host (T 'ui.menu_prompt')).Trim().ToUpperInvariant()
        switch ($choice) {
            '1' { Invoke-HrnNetStackResetAction }
            '0' { return }
            'Q' { exit }
            default {
                Write-Host (T 'ui.invalid_choice')
                Start-Sleep -Seconds 1
            }
        }
    }
}

function Show-HrnNetMenu {
    while ($true) {
        Clear-Host
        Show-HrnHeader -ModuleTitle (T 'module.net.title')
        $allActionIds = @('NET_PING_PACK', 'NET_X_DIAG', 'NET_IPCONFIG_ALL', 'NET_RENEW_IP', 'NET_FLUSH_DNS', 'NET_NSLOOKUP', 'NET_TRACERT', 'NET_PROXY_CHECK', 'NET_PROXY_SET_DIRECT', 'NET_STACK_RESET')
        $actionIds = @($allActionIds)
        if (-not $Script:IntegrityOk) {
            $actionIds = @($actionIds | Where-Object { $_ -notin @('NET_RENEW_IP', 'NET_FLUSH_DNS', 'NET_PROXY_SET_DIRECT', 'NET_STACK_RESET') })
        }

        $pad = Get-HrnMenuPadWidth -ActionIds $actionIds
        for ($idx = 0; $idx -lt $actionIds.Count; $idx++) {
            $number = $idx + 1
            $actionId = $actionIds[$idx]
            Write-Host ("{0}) {1}" -f $number, (Format-HrnPaddedMenuLabel -ActionId $actionId -PadWidth $pad))
        }
        Write-Host ("0) {0}" -f (T 'ui.back'))
        Write-Host ("Q) {0}" -f (T 'ui.quit'))
        $shortcutKeys = @('X')
        if ($Script:IntegrityOk) {
            $shortcutKeys += @('A', 'R')
        }
        $shortcutKeys += @('L', 'H', '0', 'Q')
        $shortcutLine = Get-HrnShortcutHint -Keys $shortcutKeys
        if ($shortcutLine) {
            Write-Host $shortcutLine
        }

        $choice = (Read-Host (T 'ui.menu_prompt')).Trim().ToUpperInvariant()
        if ($choice -eq '0') { return }
        if ($choice -eq 'Q') { exit }
        if ($choice -eq 'X') { Invoke-HrnNetXDiag; continue }
        if ($choice -eq 'A') {
            if (-not $Script:IntegrityOk) {
                Write-Host (T 'integrity.readonly_next')
                Start-Sleep -Seconds 1
                continue
            }
            Invoke-HrnNetRecommendedSafe
            continue
        }
        if ($choice -eq 'R') {
            if (-not $Script:IntegrityOk) {
                Write-Host (T 'integrity.readonly_next')
                Start-Sleep -Seconds 1
                continue
            }
            Show-HrnNetRiskMenu
            continue
        }
        if ($choice -eq 'L') {
            Show-HrnLogMenu
            continue
        }
        if ($choice -eq 'H') {
            Show-HrnHelp
            continue
        }

        $number = 0
        if ([int]::TryParse($choice, [ref]$number)) {
            if ($number -ge 1 -and $number -le $actionIds.Count) {
                Invoke-HrnNetMenuAction -ActionId $actionIds[$number - 1]
                continue
            }
        }

        Write-Host (T 'ui.invalid_choice')
        Start-Sleep -Seconds 1
    }
}

function Invoke-HrnModuleAction {
    param(
        [Parameter(Mandatory = $true)][string]$ModuleCode,
        [Parameter(Mandatory = $true)][string]$ModuleTitleKey,
        [Parameter(Mandatory = $true)]$ActionDefinition
    )

    $actionId = [string]$ActionDefinition.Id
    switch ($actionId) {
        'NET_PING_PACK' { Invoke-HrnNetPingPack; return }
        'NET_X_DIAG' { Invoke-HrnNetXDiag; return }
        'NET_IPCONFIG_ALL' { Invoke-HrnNetIpConfigAllAction; return }
        'NET_RENEW_IP' { Invoke-HrnNetRenewIpAction; return }
        'NET_FLUSH_DNS' { Invoke-HrnNetFlushDnsAction; return }
        'NET_NSLOOKUP' { Invoke-HrnNetNslookupAction; return }
        'NET_TRACERT' { Invoke-HrnNetTracertAction; return }
        'NET_PROXY_CHECK' { Invoke-HrnNetProxyCheckAction; return }
        'NET_PROXY_SET_DIRECT' { Invoke-HrnNetProxySetDirectAction; return }
        'NET_STACK_RESET' { Invoke-HrnNetStackResetAction; return }

        'PERF_X_DIAG' { Invoke-HrnPerfXDiag; return }
        'PERF_FAST_SUMMARY' { Invoke-HrnPerfFastSummaryAction; return }
        'PERF_CPU_TOP' { Invoke-HrnPerfCpuTopAction; return }
        'PERF_RAM_PRESSURE' { Invoke-HrnPerfRamPressureAction; return }
        'PERF_DISK_PRESSURE' { Invoke-HrnPerfDiskPressureAction; return }
        'PERF_STARTUP_SHORTCUT' { Invoke-HrnPerfStartupShortcutAction; return }
        'PERF_EVENT_ERRORS_SHORTCUT' { Invoke-HrnPerfEventErrorsShortcutAction; return }
        'PERF_RESTART_EXPLORER' { Invoke-HrnPerfRestartExplorerAction; return }
        'PERF_UPTIME_INFO' { Invoke-HrnPerfUptimeInfoAction; return }

        'STORAGE_X_DIAG' { Invoke-HrnStorageXDiagAction; return }
        'STORAGE_DISK_SUMMARY' { Invoke-HrnStorageDiskSummaryAction; return }
        'STORAGE_TEMP_CLEAN' { Invoke-HrnStorageTempCleanAction; return }
        'STORAGE_RECYCLE_SHORTCUT' { Invoke-HrnStorageRecycleShortcutAction; return }
        'STORAGE_BIG_FOLDERS_REPORT' { Invoke-HrnStorageBigFoldersReportAction; return }
        'STORAGE_DOWNLOADS_TOP' { Invoke-HrnStorageDownloadsTopAction; return }
        'STORAGE_WINDOWS_CLEAN_SHORTCUT' { Invoke-HrnStorageWindowsCleanShortcutAction; return }
        'STORAGE_UPDATE_CACHE_REPORT' { Invoke-HrnStorageUpdateCacheReportAction; return }
        'STORAGE_DRIVER_CACHE_REPORT' { Invoke-HrnStorageDriverCacheReportAction; return }
        'STORAGE_WINDOWSOLD_REPORT' { Invoke-HrnStorageWindowsOldReportAction; return }

        'HEALTH_X_DIAG' { Invoke-HrnHealthXDiagAction; return }
        'HEALTH_SYSINFO' { Invoke-HrnHealthSysInfoAction; return }
        'HEALTH_EVENT_ERRORS_SUMMARY' { Invoke-HrnHealthEventErrorsSummaryAction; return }
        'HEALTH_SFC_SCAN' { Invoke-HrnHealthSfcScanAction; return }
        'HEALTH_DISM_RESTORE' { Invoke-HrnHealthDismRestoreAction; return }
        'HEALTH_DISK_CHECK_REPORT' { Invoke-HrnHealthDiskCheckReportAction; return }
        'HEALTH_SERVICES_REPORT' { Invoke-HrnHealthServicesReportAction; return }
        'HEALTH_UPDATE_TRIAGE' { Invoke-HrnHealthUpdateTriageAction; return }
        'HEALTH_UPDATE_SETTINGS_SHORTCUT' { Invoke-HrnHealthUpdateSettingsShortcutAction; return }
        'HEALTH_UPDATE_RESET_COMPONENTS' { Invoke-HrnHealthUpdateResetComponentsAction; return }
        'HEALTH_CHKDSK_SCHEDULE' { Invoke-HrnHealthChkdskScheduleAction; return }

        'APPS_X_DIAG' { Invoke-HrnAppsXDiagAction; return }
        'APPS_APP_STATUS_SUMMARY' { Invoke-HrnAppsAppStatusSummaryAction; return }
        'APPS_APPS_FEATURES_SHORTCUT' { Invoke-HrnAppsFeaturesShortcutAction; return }
        'APPS_CRASH_SUMMARY_SHORTCUT' { Invoke-HrnAppsCrashSummaryShortcutAction; return }
        'APPS_BROWSER_TRIAGE' { Invoke-HrnAppsBrowserTriageAction; return }
        'APPS_WSRESET' { Invoke-HrnAppsWsresetAction; return }
        'APPS_CACHE_LOCATIONS_SHORTCUT' { Invoke-HrnAppsCacheLocationsShortcutAction; return }
        'APPS_INSTALLER_TRIAGE' { Invoke-HrnAppsInstallerTriageAction; return }
        'APPS_WINDOWS_SECURITY_SHORTCUT' { Invoke-HrnAppsWindowsSecurityShortcutAction; return }

        'DEV_X_DIAG' { Invoke-HrnDevXDiagAction; return }
        'DEV_DEVICE_STATUS_SUMMARY' { Invoke-HrnDevDeviceStatusSummaryAction; return }
        'DEV_AUDIO_OUTPUT_SHORTCUT' { Invoke-HrnDevAudioOutputShortcutAction; return }
        'DEV_MIC_INPUT_SHORTCUT' { Invoke-HrnDevMicInputShortcutAction; return }
        'DEV_CAMERA_PRIVACY_SHORTCUT' { Invoke-HrnDevCameraPrivacyShortcutAction; return }
        'DEV_MIC_PRIVACY_SHORTCUT' { Invoke-HrnDevMicPrivacyShortcutAction; return }
        'DEV_BLUETOOTH_SHORTCUT' { Invoke-HrnDevBluetoothShortcutAction; return }
        'DEV_USB_TRIAGE' { Invoke-HrnDevUsbTriageAction; return }
        'DEV_DEVICE_MANAGER_SHORTCUT' { Invoke-HrnDevDeviceManagerShortcutAction; return }
        'DEV_DRIVER_ERRORS_SHORTCUT' { Invoke-HrnDevDriverErrorsShortcutAction; return }
        'DEV_AUDIO_SERVICES_REFRESH' { Invoke-HrnDevAudioServicesRefreshAction; return }
    }

    Show-HrnActionScreen -ModuleTitleKey $ModuleTitleKey -ActionId $actionId -ResultTag 'OK' -OutcomeLines @((T 'ui.not_available'))
    $risk = if ($ActionDefinition -and $ActionDefinition.PSObject.Properties.Name -contains 'Risk') { [string]$ActionDefinition.Risk } else { 'READ' }
    Write-HrnActionResultLog -Module $ModuleCode -ActionId $actionId -Risk $risk -Success $false -ResultTag 'OK' -NextStep (T 'ui.not_available')
    Exit-HrnIfQuitRequested
}

function Get-HrnActionByIdFromList {
    param(
        [Parameter(Mandatory = $true)]$ActionDefinitions,
        [Parameter(Mandatory = $true)][string]$ActionId
    )
    return ($ActionDefinitions | Where-Object { $_.Id -eq $ActionId } | Select-Object -First 1)
}

function Show-HrnScaffoldRiskMenu {
    param(
        [Parameter(Mandatory = $true)][string]$ModuleCode,
        [Parameter(Mandatory = $true)][string]$ModuleTitleKey,
        [Parameter(Mandatory = $true)]$ActionDefinitions
    )

    if (-not $Script:IntegrityOk) {
        Clear-Host
        Show-HrnHeader -ModuleTitle (T $ModuleTitleKey)
        Write-Host (T 'integrity.readonly_next')
        Pause-Hrn
        return
    }

    $riskActions = @($ActionDefinitions | Where-Object { $_.Risk -eq 'RISK' })
    if (-not $riskActions) {
        Clear-Host
        Show-HrnHeader -ModuleTitle (T $ModuleTitleKey)
        Write-Host (T 'ui.not_available')
        Pause-Hrn
        return
    }

    while ($true) {
        Clear-Host
        Show-HrnHeader -ModuleTitle (T $ModuleTitleKey)
        $riskIds = @($riskActions | ForEach-Object { [string]$_.Id })
        $pad = Get-HrnMenuPadWidth -ActionIds $riskIds
        for ($idx = 0; $idx -lt $riskActions.Count; $idx++) {
            $number = $idx + 1
            $actionId = [string]$riskActions[$idx].Id
            Write-Host ("{0}) {1}" -f $number, (Format-HrnPaddedMenuLabel -ActionId $actionId -PadWidth $pad))
        }
        Write-Host ("0) {0}" -f (T 'ui.back'))
        Write-Host ("Q) {0}" -f (T 'ui.quit'))
        $shortcutLine = Get-HrnShortcutHint -Keys @('0', 'Q')
        if ($shortcutLine) {
            Write-Host $shortcutLine
        }

        $choice = (Read-Host (T 'ui.menu_prompt')).Trim().ToUpperInvariant()
        if ($choice -eq '0') {
            return
        }
        if ($choice -eq 'Q') {
            exit
        }

        $number = 0
        if ([int]::TryParse($choice, [ref]$number)) {
            if ($number -ge 1 -and $number -le $riskActions.Count) {
                $selected = $riskActions[$number - 1]
                Invoke-HrnModuleAction -ModuleCode $ModuleCode -ModuleTitleKey $ModuleTitleKey -ActionDefinition $selected
                continue
            }
        }

        Write-Host (T 'ui.invalid_choice')
        Start-Sleep -Seconds 1
    }
}

function Show-HrnScaffoldModuleMenu {
    param(
        [Parameter(Mandatory = $true)][string]$ModuleCode,
        [Parameter(Mandatory = $true)][string]$ModuleTitleKey,
        [Parameter(Mandatory = $true)]$ActionDefinitions,
        [string]$DiagActionId,
        [string]$RecommendedSafeActionId
    )

    while ($true) {
        $visibleActions = @($ActionDefinitions)
        if (-not $Script:IntegrityOk) {
            $visibleActions = @($visibleActions | Where-Object { [string]$_.Risk -eq 'READ' })
        }

        if ($visibleActions.Count -eq 0) {
            Clear-Host
            Show-HrnHeader -ModuleTitle (T $ModuleTitleKey)
            Write-Host (T 'ui.not_available')
            Pause-Hrn
            return
        }

        Clear-Host
        Show-HrnHeader -ModuleTitle (T $ModuleTitleKey)
        $actionIds = @($visibleActions | ForEach-Object { [string]$_.Id })
        $pad = Get-HrnMenuPadWidth -ActionIds $actionIds
        for ($idx = 0; $idx -lt $visibleActions.Count; $idx++) {
            $number = $idx + 1
            $actionId = $visibleActions[$idx].Id
            Write-Host ("{0}) {1}" -f $number, (Format-HrnPaddedMenuLabel -ActionId $actionId -PadWidth $pad))
        }
        Write-Host ("0) {0}" -f (T 'ui.back'))
        Write-Host ("Q) {0}" -f (T 'ui.quit'))
        $shortcutKeys = @()
        $diagAction = $null
        if (-not [string]::IsNullOrWhiteSpace($DiagActionId)) {
            $diagAction = Get-HrnActionByIdFromList -ActionDefinitions $visibleActions -ActionId $DiagActionId
        }
        if ($diagAction) {
            $shortcutKeys += 'X'
        }
        $safeAction = $null
        if ($Script:IntegrityOk -and -not [string]::IsNullOrWhiteSpace($RecommendedSafeActionId)) {
            $safeAction = Get-HrnActionByIdFromList -ActionDefinitions $ActionDefinitions -ActionId $RecommendedSafeActionId
        }
        if ($safeAction) {
            $shortcutKeys += 'A'
        }
        if ($Script:IntegrityOk -and ((@($ActionDefinitions | Where-Object { $_.Risk -eq 'RISK' })).Count -gt 0)) {
            $shortcutKeys += 'R'
        }
        $shortcutKeys += @('L', 'H', '0', 'Q')
        $shortcutLine = Get-HrnShortcutHint -Keys $shortcutKeys
        if ($shortcutLine) {
            Write-Host $shortcutLine
        }

        $choice = (Read-Host (T 'ui.menu_prompt')).Trim().ToUpperInvariant()
        if ($choice -eq '0') { return }
        if ($choice -eq 'Q') { exit }
        if ($choice -eq 'X' -and $diagAction) {
            Invoke-HrnModuleAction -ModuleCode $ModuleCode -ModuleTitleKey $ModuleTitleKey -ActionDefinition $diagAction
            continue
        }
        if ($choice -eq 'A') {
            if (-not $Script:IntegrityOk) {
                Write-Host (T 'integrity.readonly_next')
                Start-Sleep -Seconds 1
                continue
            }
            if ($safeAction) {
                Invoke-HrnModuleAction -ModuleCode $ModuleCode -ModuleTitleKey $ModuleTitleKey -ActionDefinition $safeAction
            } else {
                Write-Host (T 'ui.not_available')
                Start-Sleep -Seconds 1
            }
            continue
        }
        if ($choice -eq 'R') {
            if (-not $Script:IntegrityOk) {
                Write-Host (T 'integrity.readonly_next')
                Start-Sleep -Seconds 1
                continue
            }
            Show-HrnScaffoldRiskMenu -ModuleCode $ModuleCode -ModuleTitleKey $ModuleTitleKey -ActionDefinitions $ActionDefinitions
            continue
        }
        if ($choice -eq 'L') {
            Show-HrnLogMenu
            continue
        }
        if ($choice -eq 'H') {
            Show-HrnHelp
            continue
        }

        $number = 0
        if ([int]::TryParse($choice, [ref]$number)) {
            if ($number -ge 1 -and $number -le $visibleActions.Count) {
                $selected = $visibleActions[$number - 1]
                Invoke-HrnModuleAction -ModuleCode $ModuleCode -ModuleTitleKey $ModuleTitleKey -ActionDefinition $selected
                continue
            }
        }

        Write-Host (T 'ui.invalid_choice')
        Start-Sleep -Seconds 1
    }
}

function Show-HrnLogMenu {
    while ($true) {
        Clear-Host
        Show-HrnHeader -ModuleTitle (T 'module.logs.title')
        $actionIds = @('LOG_OPEN_FOLDER', 'LOG_LAST_SUMMARY', 'LOG_EXPORT_LAST')
        $pad = Get-HrnMenuPadWidth -ActionIds $actionIds
        for ($idx = 0; $idx -lt $actionIds.Count; $idx++) {
            $number = $idx + 1
            Write-Host ("{0}) {1}" -f $number, (Format-HrnPaddedMenuLabel -ActionId $actionIds[$idx] -PadWidth $pad))
        }
        Write-Host ("0) {0}" -f (T 'ui.back'))
        Write-Host ("Q) {0}" -f (T 'ui.quit'))
        $shortcutLine = Get-HrnShortcutHint -Keys @('L', 'H', '0', 'Q')
        if ($shortcutLine) {
            Write-Host $shortcutLine
        }

        $choice = (Read-Host (T 'ui.menu_prompt')).Trim().ToUpperInvariant()
        switch ($choice) {
            '1' { Invoke-HrnLogOpenFolder }
            '2' { Invoke-HrnLogLastSummary }
            '3' { Invoke-HrnLogExportLast }
            'L' { Invoke-HrnLogLastSummary }
            'H' { Show-HrnHelp }
            '0' { return }
            'Q' { exit }
            default {
                Write-Host (T 'ui.invalid_choice')
                Start-Sleep -Seconds 1
            }
        }
    }
}

function Invoke-HrnLogOpenFolder {
    $success = $true
    $details = @("{0} {1}" -f (T 'ui.log_path'), $Script:LogDir)
    try {
        Ensure-HrnDir -Path $Script:LogDir
        Invoke-Item -LiteralPath $Script:LogDir
    } catch {
        $success = $false
        $details += $_.Exception.Message
    }

    Show-HrnActionScreen -ModuleTitleKey 'module.logs.title' -ActionId 'LOG_OPEN_FOLDER' -ResultTag 'OK' -DetailLines $details
    Write-HrnActionResultLog -Module 'LOG' -ActionId 'LOG_OPEN_FOLDER' -Risk 'READ' -Success $success -ResultTag 'OK' -NextStep (T 'action.LOG_OPEN_FOLDER.next')
    Exit-HrnIfQuitRequested
}

function Invoke-HrnLogLastSummary {
    $success = $true
    $details = @()
    $lastLog = Get-HrnLatestLogFile
    if (-not $lastLog) {
        $success = $false
        $details += (T 'log.no_logs')
    } else {
        $details += ("{0} {1}" -f (T 'log.last_file'), $lastLog)
        $summaryLines = Get-HrnLastSummaryLines -LogPath $lastLog
        if ($summaryLines.Count -eq 0) {
            $details += (T 'log.no_summary')
        } else {
            $details += $summaryLines
        }
    }

    Show-HrnActionScreen -ModuleTitleKey 'module.logs.title' -ActionId 'LOG_LAST_SUMMARY' -ResultTag 'OK' -DetailLines $details
    Write-HrnActionResultLog -Module 'LOG' -ActionId 'LOG_LAST_SUMMARY' -Risk 'READ' -Success $success -ResultTag 'OK' -NextStep (T 'action.LOG_LAST_SUMMARY.next')
    Exit-HrnIfQuitRequested
}

function Invoke-HrnLogExportLast {
    $success = $true
    $details = @()
    $next = T 'action.LOG_EXPORT_LAST.next'

    if ([string]::IsNullOrWhiteSpace($Script:UsbRoot)) {
        $success = $false
        $details += (T 'export.usb_root_missing')
        $next = (T 'export.usb_root_missing')
        Show-HrnActionScreen -ModuleTitleKey 'module.logs.title' -ActionId 'LOG_EXPORT_LAST' -ResultTag 'OK' -DetailLines $details
        Write-HrnActionResultLog -Module 'LOG' -ActionId 'LOG_EXPORT_LAST' -Risk 'READ' -Success $success -ResultTag 'OK' -NextStep $next
        Exit-HrnIfQuitRequested
        return
    }

    $lastLog = Get-HrnLatestLogFile
    if (-not $lastLog) {
        $success = $false
        $details += (T 'log.no_logs')
        $next = (T 'log.no_logs')
        Show-HrnActionScreen -ModuleTitleKey 'module.logs.title' -ActionId 'LOG_EXPORT_LAST' -ResultTag 'OK' -DetailLines $details
        Write-HrnActionResultLog -Module 'LOG' -ActionId 'LOG_EXPORT_LAST' -Risk 'READ' -Success $success -ResultTag 'OK' -NextStep $next
        Exit-HrnIfQuitRequested
        return
    }

    try {
        $exportDir = Join-Path $Script:UsbRoot (Join-Path 'HrnKit' 'Exports')
        Ensure-HrnDir -Path $exportDir
        $targetPath = Join-Path $exportDir (Split-Path -Leaf $lastLog)
        Copy-Item -LiteralPath $lastLog -Destination $targetPath -Force -ErrorAction Stop
        $details += ("{0} {1}" -f (T 'export.target'), $targetPath)
        $details += (T 'export.done')
        $next = (T 'export.done')
    } catch {
        $success = $false
        if ($_.Exception -is [System.UnauthorizedAccessException]) {
            $details += (T 'export.write_protected')
            $next = (T 'export.write_protected')
        } else {
            $details += $_.Exception.Message
            $next = (T 'export.failed')
        }
    }

    Show-HrnActionScreen -ModuleTitleKey 'module.logs.title' -ActionId 'LOG_EXPORT_LAST' -ResultTag 'OK' -DetailLines $details
    Write-HrnActionResultLog -Module 'LOG' -ActionId 'LOG_EXPORT_LAST' -Risk 'READ' -Success $success -ResultTag 'OK' -NextStep $next
    Exit-HrnIfQuitRequested
}

function Invoke-HrnElevatedTicketMode {
    if (-not $Script:Ticket) {
        Write-Host (T 'admin.resume_failed')
        return
    }

    $actionId = [string]$Script:Ticket.action_id
    $module = [string]$Script:Ticket.module
    $risk = [string]$Script:Ticket.risk

    if (-not $Script:IntegrityOk) {
        Write-HrnActionResultLog -Module $module -ActionId $actionId -Risk $risk -Success $false -ResultTag 'OK' -NextStep (T 'integrity.readonly_next')
        Update-HrnTicket -TicketPath $Script:TicketPath -Status 'failed' -Result 'INTEGRITY_FAIL'
        return
    }

    Update-HrnTicket -TicketPath $Script:TicketPath -Status 'running' -Result 'RUNNING'
    try {
        $result = Invoke-HrnActionById -ActionId $actionId
        $success = $true
        $resultTag = 'OK'
        $next = $null
        if ($result) {
            if ($result.PSObject.Properties.Name -contains 'Success') {
                $success = [bool]$result.Success
            }
            if ($result.PSObject.Properties.Name -contains 'ResultTag' -and $result.ResultTag) {
                $resultTag = [string]$result.ResultTag
            }
            if ($result.PSObject.Properties.Name -contains 'Next' -and $result.Next) {
                $next = [string]$result.Next
            }
        }

        Write-HrnActionResultLog -Module $module -ActionId $actionId -Risk $risk -Success $success -ResultTag $resultTag -NextStep $next
        Update-HrnTicket -TicketPath $Script:TicketPath -Status $(if ($success) { 'completed' } else { 'failed' }) -Result $resultTag
    } catch {
        Write-HrnActionResultLog -Module $module -ActionId $actionId -Risk $risk -Success $false -ResultTag 'OK' -NextStep $_.Exception.Message
        Update-HrnTicket -TicketPath $Script:TicketPath -Status 'failed' -Result $_.Exception.Message
    }
}

function Show-HrnMainMenu {
    while ($true) {
        Clear-Host
        Show-HrnHeader -ModuleTitle (T 'module.main.title')
        Write-Host ("1) {0}" -f (T 'module.net.title'))
        Write-Host ("2) {0}" -f (T 'module.perf.title'))
        Write-Host ("3) {0}" -f (T 'module.storage.title'))
        Write-Host ("4) {0}" -f (T 'module.health.title'))
        Write-Host ("5) {0}" -f (T 'module.apps.title'))
        Write-Host ("6) {0}" -f (T 'module.dev.title'))
        Write-Host ("7) {0}" -f (T 'module.logs.title'))
        Write-Host ("Q) {0}" -f (T 'ui.quit'))
        $shortcutLine = Get-HrnShortcutHint -Keys @('L', 'H', 'Q')
        if ($shortcutLine) {
            Write-Host $shortcutLine
        }

        $choice = (Read-Host (T 'ui.menu_prompt')).Trim().ToUpperInvariant()
        switch ($choice) {
            '1' { Show-HrnNetMenu }
            '2' { Invoke-HrnPerfMenu }
            '3' { Invoke-HrnStorageMenu }
            '4' { Invoke-HrnHealthMenu }
            '5' { Invoke-HrnAppsMenu }
            '6' { Invoke-HrnDevMenu }
            '7' { Show-HrnLogMenu }
            'L' { Show-HrnLogMenu }
            'H' { Show-HrnHelp }
            'A' {
                Write-Host (T 'ui.not_available')
                Start-Sleep -Seconds 1
            }
            'R' {
                Write-Host (T 'ui.not_available')
                Start-Sleep -Seconds 1
            }
            'X' {
                Write-Host (T 'ui.not_available')
                Start-Sleep -Seconds 1
            }
            '0' { }
            'Q' { exit }
            default {
                Write-Host (T 'ui.invalid_choice')
                Start-Sleep -Seconds 1
            }
        }
    }
}

$parsed = Parse-HrnArgs -Args $args
$Script:RunMode = $parsed.mode
$Script:TicketPath = $parsed.ticket
$Script:Ticket = $null

if ($Script:RunMode -eq 'elevated' -and -not [string]::IsNullOrWhiteSpace($Script:TicketPath)) {
    $Script:Ticket = Read-HrnJson -Path $Script:TicketPath
}

$Script:UsbRoot = if ($parsed.usbRoot) {
    $parsed.usbRoot
} elseif ($Script:Ticket -and $Script:Ticket.usb_root) {
    [string]$Script:Ticket.usb_root
} else {
    Get-HrnDefaultUsbRoot -ScriptRoot $Script:ScriptRoot
}

$Script:Lang = if ($parsed.lang) {
    $parsed.lang
} elseif ($Script:Ticket -and $Script:Ticket.lang) {
    [string]$Script:Ticket.lang
} else {
    'tr'
}

$Script:I18n = Load-HrnI18n -Root $Script:ScriptRoot -Lang $Script:Lang
Initialize-HrnUiStyle

$useExistingLog = $false
if ($Script:RunMode -eq 'elevated' -and $Script:Ticket -and $Script:Ticket.log_path) {
    $Script:LogPath = [string]$Script:Ticket.log_path
    $logFolder = Split-Path -Parent $Script:LogPath
    if ($logFolder) {
        Ensure-HrnDir -Path $logFolder
    }
    if (-not (Test-Path -LiteralPath $Script:LogPath)) {
        New-Item -ItemType File -Path $Script:LogPath -Force | Out-Null
    }
    $useExistingLog = $true
} else {
    $Script:LogPath = New-HrnLogFile
}

$integrity = Test-HrnIntegrity -Root $Script:ScriptRoot
$Script:IntegrityOk = [bool]$integrity.Ok
if (-not $Script:IntegrityOk) {
    $Script:RunMode = 'LIMITED_READONLY'
}
if (-not $useExistingLog) {
    Write-HrnLogHeader -Path $Script:LogPath -IntegrityOk $Script:IntegrityOk -IntegrityReason $integrity.Reason
} elseif (-not $Script:IntegrityOk) {
    Add-Content -LiteralPath $Script:LogPath -Value 'INTEGRITY_FAIL' -Encoding UTF8
}

. (Join-Path $Script:ScriptRoot (Join-Path 'modules' 'net.ps1'))
. (Join-Path $Script:ScriptRoot (Join-Path 'modules' 'perf.ps1'))
. (Join-Path $Script:ScriptRoot (Join-Path 'modules' 'storage.ps1'))
. (Join-Path $Script:ScriptRoot (Join-Path 'modules' 'health.ps1'))
. (Join-Path $Script:ScriptRoot (Join-Path 'modules' 'apps.ps1'))
. (Join-Path $Script:ScriptRoot (Join-Path 'modules' 'dev.ps1'))

if ($parsed.mode -eq 'elevated' -and $Script:Ticket) {
    Invoke-HrnElevatedTicketMode
    exit
}

Show-HrnMainMenu

