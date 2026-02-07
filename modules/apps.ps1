Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-HrnAppsActionDefinitions {
    $actions = @(
        [pscustomobject]@{ Id = 'APPS_X_DIAG'; Risk = 'READ'; IsDiag = $true; ResultTag = 'APPS_NO_CLEAR_APP_ROOT_CAUSE'; Implemented = $true }
        [pscustomobject]@{ Id = 'APPS_APP_STATUS_SUMMARY'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'APPS_APPS_FEATURES_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'APPS_CRASH_SUMMARY_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'APPS_BROWSER_TRIAGE'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'APPS_WSRESET'; Risk = 'SAFE'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'APPS_CACHE_LOCATIONS_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'APPS_INSTALLER_TRIAGE'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'APPS_WINDOWS_SECURITY_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
    )

    return $actions
}

function Get-HrnAppsCrashCount {
    param([int]$Days = 7)

    $since = (Get-Date).AddDays(-1 * $Days)
    try {
        $events = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $since; Level = 2 } -ErrorAction SilentlyContinue | Where-Object {
            $_.ProviderName -match 'Application Error|Windows Error Reporting'
        }
        return @($events).Count
    } catch {
        return 0
    }
}

function Get-HrnDefaultBrowserProgId {
    try {
        $path = 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\http\UserChoice'
        $value = Get-ItemProperty -LiteralPath $path -Name ProgId -ErrorAction Stop
        return [string]$value.ProgId
    } catch {
        return '-'
    }
}

function Get-HrnAppsInstallerState {
    $serviceState = 'Unknown'
    try {
        $svc = Get-Service -Name 'msiserver' -ErrorAction Stop
        $serviceState = [string]$svc.Status
    } catch {
        $serviceState = 'Missing'
    }

    $drive = Get-HrnCDriveInfo
    $freePct = if ($drive) { [int]$drive.FreePercent } else { 100 }
    $pending = Get-HrnPendingReboot

    return [pscustomobject]@{
        ServiceState = $serviceState
        CFreePercent = $freePct
        PendingReboot = $pending
    }
}

function Get-HrnAppsStoreSuspect {
    $suspect = $false
    $reason = @()
    foreach ($svcName in @('InstallService', 'ClipSVC', 'wuauserv')) {
        try {
            $svc = Get-Service -Name $svcName -ErrorAction Stop
            if ($svc.Status -ne 'Running') {
                $suspect = $true
                $reason += "$svcName=$($svc.Status)"
            }
        } catch {
            $suspect = $true
            $reason += "$svcName=Missing"
        }
    }
    return [pscustomobject]@{
        Suspect = $suspect
        Reason = ($reason -join ', ')
    }
}

function Invoke-HrnAppsFeaturesShortcutAction {
    Invoke-HrnActionRunner -Module 'APPS' -ModuleTitleKey 'module.apps.title' -ActionId 'APPS_APPS_FEATURES_SHORTCUT' -Risk 'READ' -Runner {
        $opened = Start-HrnShortcutTarget -Target 'ms-settings:appsfeatures'
        [pscustomobject]@{
            Success = $opened
            ResultTag = 'OK'
            Outcome = @('Uygulamalar ve Özellikler açıldı.')
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnAppsCrashSummaryShortcutAction {
    Invoke-HrnActionRunner -Module 'APPS' -ModuleTitleKey 'module.apps.title' -ActionId 'APPS_CRASH_SUMMARY_SHORTCUT' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $warnLimit = [int]$thresholds.apps.crashWarn
        $critLimit = [int]$thresholds.apps.crashCrit

        $since = (Get-Date).AddDays(-7)
        $events = Invoke-HrnWithSpinner -Message (T 'ui.working') -ArgumentList @($since) -ScriptBlock {
            param($Since)
            try {
                return @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $Since; Level = 2 } -ErrorAction SilentlyContinue | Where-Object {
                    $_.ProviderName -match 'Application Error|Windows Error Reporting'
                })
            } catch {
                return @()
            }
        }

        $count = @($events).Count
        $tag = if ($count -ge $warnLimit) { 'APPS_REPEATED_APP_CRASH' } else { 'OK' }
        $severity = 'OK'
        if ($count -ge $critLimit) {
            $severity = 'CRIT'
        } elseif ($count -ge $warnLimit) {
            $severity = 'WARN'
        }

        $providerTop = @($events | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 10)
        $eventIdTop = @($events | Group-Object Id | Sort-Object Count -Descending | Select-Object -First 5)
        $samples = @($events | Sort-Object TimeCreated -Descending | Select-Object -First 5)
        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'apps.crash_action_reliability')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'perfmon.exe' -ArgumentList '/rel'
                    return 'STAY'
                }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = (T 'apps.crash_action_wsreset')
                Handler = { Invoke-HrnAppsWsresetAction }
            }
            $actions += [pscustomobject]@{
                Key = 'F'
                Type = 'SHORTCUT'
                Label = (T 'apps.crash_action_apps_features')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'ms-settings:appsfeatures'
                    return 'STAY'
                }
            }
        }

        $detail = @()
        $detail += '[Top Providers]'
        foreach ($item in $providerTop) {
            $detail += ("{0} | Count={1}" -f $item.Name, $item.Count)
        }
        $detail += '[Top EventId]'
        foreach ($item in $eventIdTop) {
            $detail += ("EventId={0} | Count={1}" -f $item.Name, $item.Count)
        }
        $detail += '[Son 5 Örnek]'
        foreach ($item in $samples) {
            $msg = ''
            try { $msg = [string]$item.Message } catch {}
            $msg = ($msg -replace "(`r|`n)+", ' ').Trim()
            if ($msg.Length -gt 120) {
                $msg = $msg.Substring(0, 120) + '...'
            }
            $detail += ("{0} | {1} | Id={2} | {3}" -f $item.TimeCreated.ToString('yyyy-MM-dd HH:mm'), $item.ProviderName, $item.Id, $msg)
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = @("7 gün app crash: $count")
            Summary = @("Eşikler: >=$warnLimit WARN, >=$critLimit CRIT")
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message (T 'apps.crash_opened'))
            NextSteps = @($(if ($severity -eq 'OK') { 'Belirgin çökme yoğunluğu görünmüyor.' } else { 'Top EventId ve Provider kayıtlarını uygulama bazında inceleyin.' }))
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnAppsBrowserTriageAction {
    Invoke-HrnActionRunner -Module 'APPS' -ModuleTitleKey 'module.apps.title' -ActionId 'APPS_BROWSER_TRIAGE' -Risk 'READ' -Runner {
        $progId = Get-HrnDefaultBrowserProgId
        $proxy = Get-HrnProxyState
        $proxyText = if ($proxy.Enabled) {
            "Açık ({0}) {1}" -f $proxy.Source, $proxy.Server
        } else {
            'Kapalı'
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $(if ($proxy.Enabled) { 'APPS_NETWORK_DEPENDENCY_SUSPECT' } else { 'OK' })
            TestSummary = @("Varsayılan tarayıcı: $progId | Proxy: $proxyText")
            Outcome = @('Farklı tarayıcıyla test ederek uygulama mı ağ mı ayrıştırın.')
            Detail = @(
                ("TEMP: {0}" -f $env:TEMP)
                ("LOCALAPPDATA: {0}" -f $env:LOCALAPPDATA)
                ("APPDATA: {0}" -f $env:APPDATA)
            )
        }
    }
}

function Invoke-HrnAppsWsresetAction {
    Invoke-HrnSafeActionRunner -Module 'APPS' -ModuleTitleKey 'module.apps.title' -ActionId 'APPS_WSRESET' -Runner {
        try {
            Show-HrnProgressBar -Percent 0 -Message (T 'ui.working')
            $proc = Start-Process -FilePath 'wsreset.exe' -PassThru -ErrorAction Stop
            $completed = $proc.WaitForExit(90000)
            Show-HrnProgressBar -Percent 100 -Message (T 'ui.working')
            Clear-HrnInlineStatus

            [pscustomobject]@{
                Success = $completed
                ResultTag = $(if ($completed) { 'OK' } else { 'APPS_STORE_COMPONENT_SUSPECT' })
                TestSummary = @("WSReset bekleme: 90sn")
                Outcome = @($(if ($completed) { 'OK: WSReset tamamlandı.' } else { 'WARN: WSReset zaman aşımına uğradı.' }))
                NextSteps = @($(if ($completed) { 'Store davranışını tekrar test edin.' } else { 'Store bileşeni şüpheli; APPS_X_DIAG ile devam edin.' }))
                Detail = @("ExitCode: $($proc.ExitCode)", "Ham çıktı: wsreset.exe konsol çıktısı üretmedi.")
            }
        } catch {
            Clear-HrnInlineStatus
            [pscustomobject]@{
                Success = $false
                ResultTag = 'APPS_STORE_COMPONENT_SUSPECT'
                TestSummary = @("WSReset başlatılamadı")
                Outcome = @('FAIL: WSReset çalıştırılamadı.')
                NextSteps = @('Detay için log dosyasını açın.')
                Detail = @($_.Exception.Message)
            }
        }
    }
}

function Invoke-HrnAppsCacheLocationsShortcutAction {
    Invoke-HrnActionRunner -Module 'APPS' -ModuleTitleKey 'module.apps.title' -ActionId 'APPS_CACHE_LOCATIONS_SHORTCUT' -Risk 'READ' -Runner {
        $choice = Read-HrnSimpleChoice -Title (T 'apps.cache_open_title') -Options @(
            (T 'apps.cache_choice_temp')
            (T 'apps.cache_choice_localappdata')
            (T 'apps.cache_choice_appdata')
        )

        if ($null -eq $choice) {
            return [pscustomobject]@{
                Success = $false
                ResultTag = 'OK'
                Outcome = @((T 'ui.cancelled'))
                Detail = @((T 'ui.cancelled'))
            }
        }

        $targetPath = $env:TEMP
        switch ($choice) {
            1 { $targetPath = $env:TEMP }
            2 { $targetPath = $env:LOCALAPPDATA }
            3 { $targetPath = $env:APPDATA }
        }

        $opened = $false
        if (-not [string]::IsNullOrWhiteSpace($targetPath)) {
            $opened = Start-HrnShortcutTarget -Target 'explorer.exe' -ArgumentList $targetPath
        }

        [pscustomobject]@{
            Success = $opened
            ResultTag = 'OK'
            Outcome = @((T 'apps.cache_opened'))
            Detail = @("Hedef: $targetPath", "Açıldı: $opened")
        }
    }
}

function Invoke-HrnAppsInstallerTriageAction {
    Invoke-HrnActionRunner -Module 'APPS' -ModuleTitleKey 'module.apps.title' -ActionId 'APPS_INSTALLER_TRIAGE' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $diskWarn = [int]$thresholds.storage.lowDiskWarnPct
        $diskCrit = [int]$thresholds.storage.lowDiskCritPct
        $state = Get-HrnAppsInstallerState
        $tag = 'OK'
        $severity = 'OK'
        if ($state.CFreePercent -lt $diskCrit) {
            $tag = 'APPS_LOW_DISK_SPACE'
            $severity = 'CRIT'
        } elseif ($state.CFreePercent -lt $diskWarn) {
            $tag = 'APPS_LOW_DISK_SPACE'
            $severity = 'WARN'
        } elseif ($state.PendingReboot -or $state.ServiceState -eq 'Missing' -or $state.ServiceState -eq 'Stopped') {
            $severity = 'WARN'
        }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'apps.installer_action_apps_features')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'ms-settings:appsfeatures'
                    return 'STAY'
                }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = (T 'apps.installer_action_wsreset')
                Handler = { Invoke-HrnAppsWsresetAction }
            }
        }

        $detail = @(
            ("Windows Installer: {0}" -f $state.ServiceState)
            ("C: boş alan: {0}%" -f $state.CFreePercent)
            ("Pending reboot: {0}" -f $(if ($state.PendingReboot) { 'Evet' } else { 'Hayır' }))
        )
        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = @("Installer triage tamamlandı.")
            Summary = @("Eşik: C boş <$diskWarn% WARN, <$diskCrit% CRIT")
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message $(if ($state.PendingReboot) { 'Bekleyen yeniden başlatma var.' } else { 'Kurulum triage tamamlandı.' }))
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnAppsWindowsSecurityShortcutAction {
    Invoke-HrnActionRunner -Module 'APPS' -ModuleTitleKey 'module.apps.title' -ActionId 'APPS_WINDOWS_SECURITY_SHORTCUT' -Risk 'READ' -Runner {
        $opened = Start-HrnShortcutTarget -Target 'ms-settings:windowsdefender'
        if (-not $opened) {
            $opened = Start-HrnShortcutTarget -Target 'windowsdefender:'
        }
        [pscustomobject]@{
            Success = $opened
            ResultTag = 'OK'
            Outcome = @('Windows Güvenliği açıldı.')
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnAppsAppStatusSummaryAction {
    Invoke-HrnActionRunner -Module 'APPS' -ModuleTitleKey 'module.apps.title' -ActionId 'APPS_APP_STATUS_SUMMARY' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $diskWarn = [int]$thresholds.storage.lowDiskWarnPct
        $diskCrit = [int]$thresholds.storage.lowDiskCritPct
        $crashWarn = [int]$thresholds.apps.crashWarn
        $crashCrit = [int]$thresholds.apps.crashCrit
        $crashes = Get-HrnAppsCrashCount -Days 7
        $store = Get-HrnAppsStoreSuspect
        $installer = Get-HrnAppsInstallerState
        $tag = 'OK'
        $severity = 'OK'
        if ($installer.CFreePercent -lt $diskCrit) {
            $tag = 'APPS_LOW_DISK_SPACE'
            $severity = 'CRIT'
        } elseif ($installer.CFreePercent -lt $diskWarn) {
            $tag = 'APPS_LOW_DISK_SPACE'
            $severity = 'WARN'
        } elseif ($crashes -ge $crashCrit) {
            $tag = 'APPS_REPEATED_APP_CRASH'
            $severity = 'CRIT'
        } elseif ($crashes -ge $crashWarn) {
            $tag = 'APPS_REPEATED_APP_CRASH'
            $severity = 'WARN'
        } elseif ($store.Suspect) {
            $tag = 'APPS_STORE_COMPONENT_SUSPECT'
            $severity = 'WARN'
        }

        $actions = @()
        if ($severity -eq 'WARN') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'apps.status_action_reliability')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'perfmon.exe' -ArgumentList '/rel'
                    return 'STAY'
                }
            }
        } elseif ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = (T 'apps.status_action_wsreset')
                Handler = { Invoke-HrnAppsWsresetAction }
            }
            $actions += [pscustomobject]@{
                Key = 'F'
                Type = 'SHORTCUT'
                Label = (T 'apps.status_action_apps_features')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'ms-settings:appsfeatures'
                    return 'STAY'
                }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = @("Crash(7g)=$crashes | StoreSuspect=$($store.Suspect) | CFree=$($installer.CFreePercent)%")
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message 'Uygulama durumu özeti hazır.')
            Detail = @("Store reason: $($store.Reason)")
            Actions = $actions
        }
    }
}

function Invoke-HrnAppsXDiagAction {
    Invoke-HrnActionRunner -Module 'APPS' -ModuleTitleKey 'module.apps.title' -ActionId 'APPS_X_DIAG' -Risk 'READ' -Runner {
        $drive = Get-HrnCDriveInfo
        $freePct = if ($drive) { [int]$drive.FreePercent } else { 100 }
        $crashes = Get-HrnAppsCrashCount -Days 7
        $store = Get-HrnAppsStoreSuspect
        $net = Get-HrnNetState
        $networkIssue = (-not $net.PingPublic) -or (-not $net.DnsResolved)

        $tag = 'APPS_NO_CLEAR_APP_ROOT_CAUSE'
        if ($freePct -lt 15) {
            $tag = 'APPS_LOW_DISK_SPACE'
        } elseif ($crashes -ge 5) {
            $tag = 'APPS_REPEATED_APP_CRASH'
        } elseif ($store.Suspect) {
            $tag = 'APPS_STORE_COMPONENT_SUSPECT'
        } elseif ($networkIssue) {
            $tag = 'APPS_NETWORK_DEPENDENCY_SUSPECT'
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            TestSummary = @("C boş=$freePct% | Crash(7g)=$crashes | StoreSuspect=$($store.Suspect) | NetIssue=$networkIssue")
            Detail = @("Store detail: $($store.Reason)")
        }
    } -ShowDiag
}

function Invoke-HrnAppsMenu {
    if (Get-Command -Name Show-HrnScaffoldModuleMenu -ErrorAction SilentlyContinue) {
        Show-HrnScaffoldModuleMenu -ModuleCode 'APPS' -ModuleTitleKey 'module.apps.title' -ActionDefinitions (Get-HrnAppsActionDefinitions) -DiagActionId 'APPS_X_DIAG' -RecommendedSafeActionId 'APPS_WSRESET'
    }
}

