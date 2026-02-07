Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-HrnHealthActionDefinitions {
    $actions = @(
        [pscustomobject]@{ Id = 'HEALTH_X_DIAG'; Risk = 'READ'; IsDiag = $true; ResultTag = 'HEALTH_NO_CLEAR_SYSTEM_FAULT'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_SYSINFO'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_EVENT_ERRORS_SUMMARY'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_SFC_SCAN'; Risk = 'SAFE'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_DISM_RESTORE'; Risk = 'SAFE'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_DISK_CHECK_REPORT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_SERVICES_REPORT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_UPDATE_TRIAGE'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_UPDATE_SETTINGS_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_UPDATE_RESET_COMPONENTS'; Risk = 'RISK'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'HEALTH_CHKDSK_SCHEDULE'; Risk = 'RISK'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
    )

    return $actions
}

function Get-HrnHealthEventSummary {
    param([int]$Days = 7)

    $since = (Get-Date).AddDays(-1 * $Days)
    $rows = @()
    $sources = @{}
    foreach ($log in @('System', 'Application')) {
        try {
            $events = Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = $since; Level = 1, 2 } -ErrorAction Stop
            $count = @($events).Count
            foreach ($event in $events) {
                if ($event.ProviderName) {
                    if (-not $sources.ContainsKey($event.ProviderName)) {
                        $sources[$event.ProviderName] = 0
                    }
                    $sources[$event.ProviderName]++
                }
            }
            $rows += [pscustomobject]@{ Log = $log; Count = $count }
        } catch {
            $rows += [pscustomobject]@{ Log = $log; Count = 0 }
        }
    }

    $topSources = @($sources.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5 | ForEach-Object {
        [pscustomobject]@{ Source = $_.Key; Count = $_.Value }
    })

    return [pscustomobject]@{
        Rows = $rows
        TopSources = $topSources
    }
}

function Get-HrnHealthServicesState {
    $serviceNames = @('wuauserv', 'bits', 'cryptsvc', 'winmgmt', 'Dhcp', 'Dnscache')
    $rows = @()
    foreach ($name in $serviceNames) {
        try {
            $svc = Get-Service -Name $name -ErrorAction Stop
            $startMode = '-'
            try {
                $wmi = Get-CimInstance -ClassName Win32_Service -Filter ("Name='{0}'" -f $name) -ErrorAction SilentlyContinue
                if ($wmi) {
                    $startMode = [string]$wmi.StartMode
                }
            } catch {
            }
            $rows += [pscustomobject]@{
                Name = $name
                Status = [string]$svc.Status
                StartMode = $startMode
            }
        } catch {
            $rows += [pscustomobject]@{
                Name = $name
                Status = 'Missing'
                StartMode = '-'
            }
        }
    }
    return $rows
}

function Get-HrnHealthUpdateTriageState {
    $services = Get-HrnHealthServicesState | Where-Object { $_.Name -in @('wuauserv', 'bits', 'cryptsvc') }
    $pending = Get-HrnPendingReboot
    $historyDate = $null

    try {
        $hotfix = Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending | Select-Object -First 1
        if ($hotfix -and $hotfix.InstalledOn) {
            $historyDate = [datetime]$hotfix.InstalledOn
        }
    } catch {
    }

    return [pscustomobject]@{
        ServiceRows = $services
        PendingReboot = $pending
        LastUpdateDate = $historyDate
    }
}

function Test-HrnHealthSystemFilesSuspect {
    $logPath = Join-Path $env:windir 'Logs\CBS\CBS.log'
    if (-not (Test-Path -LiteralPath $logPath)) {
        return $false
    }

    try {
        $lines = Get-Content -LiteralPath $logPath -Tail 500 -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($lines -match 'cannot repair member file|corrupt|repair failed') {
            return $true
        }
    } catch {
    }

    return $false
}

function Invoke-HrnHealthSfcScanCore {
    try {
        $raw = sfc /scannow 2>&1 | Out-String
        $text = $raw.Trim()
        $lower = $text.ToLowerInvariant()

        if ($lower -match 'could not perform|must be an administrator') {
            return [pscustomobject]@{
                Success = $false
                ResultTag = 'HEALTH_SYSTEM_FILES_SUSPECT'
                Outcome = @('SFC için yönetici yetkisi gerekli.')
                Detail = @($text)
            }
        }
        if ($lower -match 'could not repair|unable to fix|cannot repair') {
            return [pscustomobject]@{
                Success = $false
                ResultTag = 'HEALTH_SYSTEM_FILES_UNFIXED'
                Outcome = @('SFC bazı dosyaları onaramadı.')
                Detail = @($text)
            }
        }
        if ($lower -match 'found corrupt files and successfully repaired|successfully repaired') {
            return [pscustomobject]@{
                Success = $true
                ResultTag = 'HEALTH_SYSTEM_FILES_FIXED'
                Outcome = @('SFC bozuk dosyaları onardı.')
                Detail = @($text)
            }
        }

        return [pscustomobject]@{
            Success = $true
            ResultTag = 'HEALTH_NO_CLEAR_SYSTEM_FAULT'
            Outcome = @('SFC bozuk sistem dosyası bulmadı.')
            Detail = @($text)
        }
    } catch {
        return [pscustomobject]@{
            Success = $false
            ResultTag = 'HEALTH_SYSTEM_FILES_SUSPECT'
            Outcome = @('SFC çalıştırılırken hata oluştu.')
            Detail = @($_.Exception.Message)
        }
    }
}

function Invoke-HrnHealthDismRestoreCore {
    try {
        $raw = DISM /Online /Cleanup-Image /RestoreHealth 2>&1 | Out-String
        $text = $raw.Trim()
        $lower = $text.ToLowerInvariant()
        $success = ($lower -match 'operation completed successfully|restore operation completed successfully')

        return [pscustomobject]@{
            Success = $success
            ResultTag = $(if ($success) { 'HEALTH_SYSTEM_FILES_FIXED' } else { 'HEALTH_SYSTEM_FILES_UNFIXED' })
            Outcome = @($(if ($success) { 'DISM onarım işlemi başarıyla tamamlandı.' } else { 'DISM onarımı başarısız oldu.' }))
            Detail = @($text)
        }
    } catch {
        return [pscustomobject]@{
            Success = $false
            ResultTag = 'HEALTH_SYSTEM_FILES_UNFIXED'
            Outcome = @('DISM çalıştırılırken hata oluştu.')
            Detail = @($_.Exception.Message)
        }
    }
}

function Invoke-HrnHealthUpdateResetComponentsCore {
    $svcNames = @('wuauserv', 'bits', 'cryptsvc')
    $details = @()
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $swDist = Join-Path $env:windir 'SoftwareDistribution'
    $catroot = Join-Path $env:windir 'System32\catroot2'
    $swDistNew = "$swDist.old.$stamp"
    $catrootNew = "$catroot.old.$stamp"

    try {
        foreach ($svc in $svcNames) {
            try {
                Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
                $details += "Stop-Service ${svc}: OK"
            } catch {
                $details += "Stop-Service ${svc}: $($_.Exception.Message)"
            }
        }

        if (Test-Path -LiteralPath $swDist) {
            Rename-Item -LiteralPath $swDist -NewName (Split-Path -Leaf $swDistNew) -ErrorAction Stop
            $details += "Renamed $swDist -> $swDistNew"
        }

        if (Test-Path -LiteralPath $catroot) {
            Rename-Item -LiteralPath $catroot -NewName (Split-Path -Leaf $catrootNew) -ErrorAction Stop
            $details += "Renamed $catroot -> $catrootNew"
        }

        foreach ($svc in $svcNames) {
            try {
                Start-Service -Name $svc -ErrorAction Stop
                $details += "Start-Service ${svc}: OK"
            } catch {
                $details += "Start-Service ${svc}: $($_.Exception.Message)"
            }
        }

        return [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Outcome = @('Windows Update bileşenleri sıfırlandı.')
            Detail = $details
        }
    } catch {
        return [pscustomobject]@{
            Success = $false
            ResultTag = 'HEALTH_UPDATE_COMPONENT_SUSPECT'
            Outcome = @('Update bileşen reset işlemi tamamlanamadı.')
            Detail = @($details + $_.Exception.Message)
        }
    }
}

function Invoke-HrnHealthChkdskScheduleCore {
    try {
        $raw = cmd.exe /c "echo Y|chkdsk C: /F" 2>&1 | Out-String
        $text = $raw.Trim()
        $lower = $text.ToLowerInvariant()
        $scheduled = ($lower -match 'will be checked the next time|next time the system restarts|has been scheduled')
        return [pscustomobject]@{
            Success = $scheduled
            ResultTag = $(if ($scheduled) { 'OK' } else { 'HEALTH_DISK_ERRORS_SUSPECT' })
            Outcome = @($(if ($scheduled) { 'CHKDSK sonraki yeniden başlatmaya planlandı.' } else { 'CHKDSK planlanamadı.' }))
            Detail = @($text)
        }
    } catch {
        return [pscustomobject]@{
            Success = $false
            ResultTag = 'HEALTH_DISK_ERRORS_SUSPECT'
            Outcome = @('CHKDSK planlama sırasında hata oluştu.')
            Detail = @($_.Exception.Message)
        }
    }
}

function Invoke-HrnHealthSysInfoAction {
    Invoke-HrnActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_SYSINFO' -Risk 'READ' -Runner {
        $rows = @()
        try {
            $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
            $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
            $memGb = [math]::Round(([double]$os.TotalVisibleMemorySize / 1MB), 1)
            $rows += "OS: $($os.Caption) Build $($os.BuildNumber)"
            $rows += "CPU: $($cpu.Name)"
            $rows += "RAM: $memGb GB"
        } catch {
            $rows += "Sistem özeti alınamadı: $($_.Exception.Message)"
        }
        [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Outcome = @('Sistem özeti hazır.')
            Detail = $rows
        }
    }
}

function Invoke-HrnHealthEventErrorsSummaryAction {
    Invoke-HrnActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_EVENT_ERRORS_SUMMARY' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $systemWarn = [int]$thresholds.health.systemErrWarn
        $systemCrit = [int]$thresholds.health.systemErrCrit
        $appWarn = [int]$thresholds.health.appErrWarn
        $appCrit = [int]$thresholds.health.appErrCrit
        $since = (Get-Date).AddDays(-7)
        $rows = @()
        $providerByLog = @{}
        $idByLog = @{}
        $sourceEventByLog = @{}
        $allExamples = @()

        Show-HrnProgressBar -Percent 0 -Message (T 'ui.working')
        try {
            $logs = @('System', 'Application')
            for ($i = 0; $i -lt $logs.Count; $i++) {
                $log = $logs[$i]
                $percent = [int](10 + (($i * 80) / [Math]::Max(1, $logs.Count)))
                Show-HrnProgressBar -Percent $percent -Message (T 'ui.working')
                try {
                    $events = @(Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = $since; Level = 1, 2 } -ErrorAction Stop)
                    $rows += [pscustomobject]@{ Log = $log; Count = $events.Count }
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
                    $allExamples += @($events | Sort-Object TimeCreated -Descending | Select-Object -First 3 | ForEach-Object {
                        $msg = ''
                        try { $msg = [string]$_.Message } catch {}
                        $msg = ($msg -replace "(`r|`n)+", ' ').Trim()
                        if ($msg.Length -gt 120) { $msg = $msg.Substring(0, 120) + '...' }
                        [pscustomobject]@{
                            Log = $log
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
            Show-HrnProgressBar -Percent 95 -Message (T 'ui.working')
        } finally {
            Show-HrnProgressBar -Percent 100 -Message (T 'ui.working')
            Clear-HrnInlineStatus
        }

        $rowsAll = @($rows)
        $systemCount = [int]((@($rowsAll | Where-Object { $_.Log -eq 'System' } | ForEach-Object { [int]$_.Count }) | Measure-Object -Sum).Sum)
        $appCount = [int]((@($rowsAll | Where-Object { $_.Log -eq 'Application' } | ForEach-Object { [int]$_.Count }) | Measure-Object -Sum).Sum)
        $severity = 'OK'
        if ($systemCount -gt $systemCrit -or $appCount -gt $appCrit) {
            $severity = 'CRIT'
        } elseif ($systemCount -gt $systemWarn -or $appCount -gt $appWarn) {
            $severity = 'WARN'
        }

        $resultTag = if ($severity -eq 'OK') { 'HEALTH_NO_CLEAR_SYSTEM_FAULT' } else { 'HEALTH_DRIVER_ERRORS_SUSPECT' }
        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'health.event_action_open')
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
                Label = (T 'health.event_action_diag')
                Handler = { Invoke-HrnHealthXDiagAction }
            }
        }

        $detail = @()
        foreach ($logName in @('System', 'Application')) {
            $providers = @($providerByLog[$logName])
            $eventIds = @($idByLog[$logName])
            $sourceEvent = @($sourceEventByLog[$logName])
            $detail += ("[{0}] Top Providers" -f $logName)
            foreach ($item in @($providers | Select-Object -First 10)) {
                $detail += ("{0} | Count={1}" -f $item.Provider, $item.Count)
            }
            $detail += ("[{0}] Top EventId" -f $logName)
            foreach ($item in @($eventIds | Select-Object -First 5)) {
                $detail += ("EventId={0} | Count={1}" -f $item.Id, $item.Count)
            }
            $detail += ("[{0}] Top Source+EventId" -f $logName)
            foreach ($item in @($sourceEvent | Select-Object -First 10)) {
                $detail += ("{0} | Id={1} | Count={2}" -f $item.Provider, $item.Id, $item.Count)
            }
        }
        $detail += '[Son 5 Örnek]'
        foreach ($item in @($allExamples | Sort-Object Time -Descending | Select-Object -First 5)) {
            $detail += ("{0} | {1} | Id={2} | {3}" -f $item.Time, $item.Provider, $item.Id, $item.Message)
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $resultTag
            Severity = $severity
            TestSummary = @("7 gün: System=$systemCount | Application=$appCount")
            Summary = @("Eşikler: System>$systemWarn WARN, >$systemCrit CRIT | Application>$appWarn WARN, >$appCrit CRIT")
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message 'Event hata özeti oluşturuldu.')
            NextSteps = @($(if ($severity -eq 'OK') { 'Belirgin hata yoğunluğu yok, izlemeye devam edin.' } else { 'Yoğun hata kaynaklarını EventId/Provider bazında inceleyin.' }))
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnHealthSfcScanAction {
    Invoke-HrnSafeAdminActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_SFC_SCAN' -Runner {
        Show-HrnProgressBar -Percent 0 -Message (T 'ui.working')
        try {
            Invoke-HrnHealthSfcScanCore
        } finally {
            Show-HrnProgressBar -Percent 100 -Message (T 'ui.working')
            Clear-HrnInlineStatus
        }
    }
}

function Invoke-HrnHealthDismRestoreAction {
    Invoke-HrnSafeAdminActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_DISM_RESTORE' -Runner {
        Show-HrnProgressBar -Percent 0 -Message (T 'ui.working')
        try {
            Invoke-HrnHealthDismRestoreCore
        } finally {
            Show-HrnProgressBar -Percent 100 -Message (T 'ui.working')
            Clear-HrnInlineStatus
        }
    }
}

function Invoke-HrnHealthDiskCheckReportAction {
    Invoke-HrnActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_DISK_CHECK_REPORT' -Risk 'READ' -Runner {
        try {
            $raw = chkdsk C: 2>&1 | Out-String
            $lower = $raw.ToLowerInvariant()
            $hasIssue = ($lower -match 'bad sectors|errors found|corrupt')
            [pscustomobject]@{
                Success = $true
                ResultTag = $(if ($hasIssue) { 'HEALTH_DISK_ERRORS_SUSPECT' } else { 'OK' })
                TestSummary = @("CHKDSK raporu alındı.")
                Outcome = @($(if ($hasIssue) { 'Diskte hata şüphesi bulundu.' } else { 'Diskte belirgin hata görünmedi.' }))
                Detail = @($raw.Trim())
            }
        } catch {
            [pscustomobject]@{
                Success = $false
                ResultTag = 'HEALTH_DISK_ERRORS_SUSPECT'
                Outcome = @('CHKDSK raporu alınamadı.')
                Detail = @($_.Exception.Message)
            }
        }
    }
}

function Invoke-HrnHealthServicesReportAction {
    Invoke-HrnActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_SERVICES_REPORT' -Risk 'READ' -Runner {
        $rows = Get-HrnHealthServicesState
        $problemRows = @($rows | Where-Object { $_.Status -ne 'Running' -or $_.StartMode -eq 'Disabled' })
        $warn = $problemRows.Count
        $severity = 'OK'
        if ($warn -ge 3) {
            $severity = 'CRIT'
        } elseif ($warn -gt 0) {
            $severity = 'WARN'
        }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'health.services_action_open')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'services.msc'
                    return 'STAY'
                }
            }
        }

        $detail = @()
        foreach ($row in $rows) {
            $detail += ("{0} | Status={1} | StartMode={2}" -f $row.Name, $row.Status, $row.StartMode)
        }

        $testSummary = @("Kritik servis uyarısı: $warn")
        if ($warn -gt 0) {
            $idx = 1
            foreach ($row in $problemRows) {
                $testSummary += ("{0}) {1} | Status={2} | StartMode={3}" -f $idx, $row.Name, $row.Status, $row.StartMode)
                $idx++
            }
        } else {
            $testSummary += 'Kritik servislerde sorun görünmüyor.'
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $(if ($warn -gt 0) { 'HEALTH_UPDATE_COMPONENT_SUSPECT' } else { 'OK' })
            Severity = $severity
            TestSummary = $testSummary
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message 'Kritik servis raporu oluşturuldu.')
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnHealthUpdateTriageAction {
    Invoke-HrnActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_UPDATE_TRIAGE' -Risk 'READ' -Runner {
        $triage = Get-HrnHealthUpdateTriageState
        $issueLines = @()
        if ($triage.PendingReboot) {
            $issueLines += 'Pending reboot: Evet'
        }
        foreach ($svcName in @('wuauserv', 'bits', 'cryptsvc')) {
            $svc = @($triage.ServiceRows | Where-Object { $_.Name -eq $svcName } | Select-Object -First 1)
            if ($svc.Count -gt 0 -and $svc[0].Status -ne 'Running') {
                $issueLines += ("{0} | Status={1} | StartMode={2}" -f $svc[0].Name, $svc[0].Status, $svc[0].StartMode)
            }
        }
        $issues = $issueLines.Count
        $severity = 'OK'
        if ($issues -ge 2) {
            $severity = 'CRIT'
        } elseif ($issues -gt 0) {
            $severity = 'WARN'
        }
        $tag = if ($issues -gt 0) { 'HEALTH_UPDATE_COMPONENT_SUSPECT' } else { 'OK' }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'health.update_action_settings')
                Handler = { Invoke-HrnHealthUpdateSettingsShortcutAction }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'R'
                Type = 'RISK'
                Label = (T 'health.update_action_reset')
                Handler = { Invoke-HrnHealthUpdateResetComponentsAction }
            }
        }

        $detail = @()
        foreach ($row in $triage.ServiceRows) {
            $detail += ("{0} | Status={1} | StartMode={2}" -f $row.Name, $row.Status, $row.StartMode)
        }
        $detail += ("Pending reboot: {0}" -f $(if ($triage.PendingReboot) { 'Evet' } else { 'Hayır' }))
        $detail += ("Son update tarihi: {0}" -f $(if ($triage.LastUpdateDate) { $triage.LastUpdateDate.ToString('yyyy-MM-dd') } else { '-' }))

        $testSummary = @("Update triage issues: $issues")
        if ($issues -gt 0) {
            $idx = 1
            foreach ($issue in $issueLines) {
                $testSummary += ("{0}) {1}" -f $idx, $issue)
                $idx++
            }
        } else {
            $testSummary += 'Update triage bulgusu yok.'
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = $testSummary
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message $(if ($issues -gt 0) { 'Update bileşenlerinde şüpheli durum var.' } else { 'Update bileşenleri normal görünüyor.' }))
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnHealthUpdateSettingsShortcutAction {
    Invoke-HrnActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_UPDATE_SETTINGS_SHORTCUT' -Risk 'READ' -Runner {
        $opened = Start-HrnShortcutTarget -Target 'ms-settings:windowsupdate'
        [pscustomobject]@{
            Success = $opened
            ResultTag = 'OK'
            Outcome = @('Windows Update ayarları açıldı.')
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnHealthUpdateResetComponentsAction {
    Invoke-HrnRiskActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_UPDATE_RESET_COMPONENTS' -Runner {
        Show-HrnProgressBar -Percent 0 -Message (T 'ui.working')
        try {
            Invoke-HrnHealthUpdateResetComponentsCore
        } finally {
            Show-HrnProgressBar -Percent 100 -Message (T 'ui.working')
            Clear-HrnInlineStatus
        }
    }
}

function Invoke-HrnHealthChkdskScheduleAction {
    Invoke-HrnRiskActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_CHKDSK_SCHEDULE' -Runner {
        Invoke-HrnHealthChkdskScheduleCore
    }
}

function Invoke-HrnHealthXDiagAction {
    Invoke-HrnActionRunner -Module 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionId 'HEALTH_X_DIAG' -Risk 'READ' -Runner {
        $systemFilesSuspect = Test-HrnHealthSystemFilesSuspect
        $diskReport = Invoke-HrnHealthDiskCheckReportActionNoUi
        $driverEvents = 0
        try {
            $driverEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddDays(-7); Level = 2 } -ErrorAction SilentlyContinue | Where-Object {
                $_.ProviderName -match 'Kernel-PnP|DriverFrameworks|Disk|Ntfs'
            }).Count
        } catch {
            $driverEvents = 0
        }
        $update = Get-HrnHealthUpdateTriageState
        $updateSuspect = $update.PendingReboot -or (@($update.ServiceRows | Where-Object { $_.Status -ne 'Running' }).Count -gt 0)

        $tag = 'HEALTH_NO_CLEAR_SYSTEM_FAULT'
        if ($systemFilesSuspect) {
            $tag = 'HEALTH_SYSTEM_FILES_SUSPECT'
        } elseif ($diskReport.HasIssue) {
            $tag = 'HEALTH_DISK_ERRORS_SUSPECT'
        } elseif ($driverEvents -gt 0) {
            $tag = 'HEALTH_DRIVER_ERRORS_SUSPECT'
        } elseif ($updateSuspect) {
            $tag = 'HEALTH_UPDATE_COMPONENT_SUSPECT'
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            TestSummary = @("SFC şüphe={0} | Disk hata={1} | Driver event={2} | Update şüphe={3}" -f $systemFilesSuspect, $diskReport.HasIssue, $driverEvents, $updateSuspect)
            Detail = @()
        }
    } -ShowDiag
}

function Invoke-HrnHealthDiskCheckReportActionNoUi {
    try {
        $raw = chkdsk C: 2>&1 | Out-String
        $lower = $raw.ToLowerInvariant()
        $hasIssue = ($lower -match 'bad sectors|errors found|corrupt')
        return [pscustomobject]@{
            HasIssue = $hasIssue
            Output = $raw.Trim()
        }
    } catch {
        return [pscustomobject]@{
            HasIssue = $false
            Output = $_.Exception.Message
        }
    }
}

function Invoke-HrnHealthMenu {
    if (Get-Command -Name Show-HrnScaffoldModuleMenu -ErrorAction SilentlyContinue) {
        Show-HrnScaffoldModuleMenu -ModuleCode 'HEALTH' -ModuleTitleKey 'module.health.title' -ActionDefinitions (Get-HrnHealthActionDefinitions) -DiagActionId 'HEALTH_X_DIAG' -RecommendedSafeActionId 'HEALTH_SFC_SCAN'
    }
}

