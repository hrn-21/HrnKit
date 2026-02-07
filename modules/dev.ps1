Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-HrnDevActionDefinitions {
    $actions = @(
        [pscustomobject]@{ Id = 'DEV_X_DIAG'; Risk = 'READ'; IsDiag = $true; ResultTag = 'DEV_NO_CLEAR_DEVICE_ROOT_CAUSE'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_DEVICE_STATUS_SUMMARY'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_AUDIO_OUTPUT_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_MIC_INPUT_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_CAMERA_PRIVACY_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_MIC_PRIVACY_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_BLUETOOTH_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_USB_TRIAGE'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_DEVICE_MANAGER_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_DRIVER_ERRORS_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'DEV_AUDIO_SERVICES_REFRESH'; Risk = 'SAFE'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
    )

    return $actions
}

function Get-HrnPnpProblemDevices {
    try {
        if (Get-Command -Name Get-PnpDevice -ErrorAction SilentlyContinue) {
            return @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' -or $_.Problem -ne 0 })
        }
    } catch {
    }
    return @()
}

function Test-HrnCapabilityAllowed {
    param([Parameter(Mandatory = $true)][string]$Capability)

    $paths = @(
        ("HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\{0}" -f $Capability),
        ("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\{0}" -f $Capability)
    )

    foreach ($path in $paths) {
        try {
            $item = Get-ItemProperty -LiteralPath $path -Name Value -ErrorAction SilentlyContinue
            if ($item -and $item.Value -and [string]$item.Value -eq 'Deny') {
                return $false
            }
        } catch {
        }
    }

    return $true
}

function Get-HrnDevDriverErrorCount {
    try {
        return @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddDays(-7); Level = 2 } -ErrorAction SilentlyContinue | Where-Object {
            $_.ProviderName -match 'Kernel-PnP|DriverFrameworks|UserPnp'
        }).Count
    } catch {
        return 0
    }
}

function Get-HrnBluetoothDevices {
    try {
        if (Get-Command -Name Get-PnpDevice -ErrorAction SilentlyContinue) {
            return @(Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue)
        }
    } catch {
    }
    return @()
}

function Get-HrnDevAudioDefaultState {
    $playback = $null
    $record = $null
    $hasPlaybackValue = $false
    $hasRecordValue = $false

    try {
        $item = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Multimedia\Sound Mapper' -ErrorAction SilentlyContinue
        if ($item) {
            if ($item.PSObject.Properties.Name -contains 'Playback') {
                $hasPlaybackValue = $true
                $playback = [string]$item.Playback
            }
            if ($item.PSObject.Properties.Name -contains 'Record') {
                $hasRecordValue = $true
                $record = [string]$item.Record
            }
        }
    } catch {
    }

    $devices = @()
    try {
        $devices = @(Get-CimInstance -ClassName Win32_SoundDevice -ErrorAction SilentlyContinue | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_.Name) })
    } catch {
        $devices = @()
    }

    $wrongDefault = $false
    $reason = @()
    if ($devices.Count -gt 0 -and $hasPlaybackValue) {
        if ([string]::IsNullOrWhiteSpace($playback)) {
            $wrongDefault = $true
            $reason += 'PlaybackDefaultMissing'
        } else {
            $playbackMatch = @($devices | Where-Object { [string]$_.Name -like ("*{0}*" -f $playback) })
            if ($playbackMatch.Count -eq 0) {
                $wrongDefault = $true
                $reason += ("PlaybackDefaultNotFound:{0}" -f $playback)
            }
        }
    }

    return [pscustomobject]@{
        WrongDefault = $wrongDefault
        Playback = $(if ($hasPlaybackValue) { $playback } else { '-' })
        Record = $(if ($hasRecordValue) { $record } else { '-' })
        Reason = $(if ($reason.Count -gt 0) { $reason -join ', ' } else { '-' })
    }
}

function Get-HrnUsbProblemCount {
    try {
        if (Get-Command -Name Get-PnpDevice -ErrorAction SilentlyContinue) {
            return @(Get-PnpDevice -Class USB -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' -or $_.Problem -ne 0 }).Count
        }
    } catch {
    }
    return 0
}

function Invoke-HrnDevAudioServicesRefreshCore {
    $details = @()
    $ok = $true
    foreach ($svc in @('AudioSrv', 'AudioEndpointBuilder')) {
        try {
            Restart-Service -Name $svc -Force -ErrorAction Stop
            $details += "$svc restarted"
        } catch {
            $ok = $false
            $details += "${svc}: $($_.Exception.Message)"
        }
    }

    return [pscustomobject]@{
        Success = $ok
        ResultTag = $(if ($ok) { 'OK' } else { 'DEV_DRIVER_ERROR_TRACE' })
        Outcome = @($(if ($ok) { 'Ses servisleri yenilendi.' } else { 'Ses servisleri yenilenemedi.' }))
        Detail = $details
    }
}

function Invoke-HrnDevDeviceManagerShortcutAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_DEVICE_MANAGER_SHORTCUT' -Risk 'READ' -Runner {
        $opened = Start-HrnShortcutTarget -Target 'devmgmt.msc'
        [pscustomobject]@{
            Success = $opened
            ResultTag = 'OK'
            Outcome = @('Aygıt Yöneticisi açıldı.')
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnDevDeviceStatusSummaryAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_DEVICE_STATUS_SUMMARY' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $warnLimit = [int]$thresholds.dev.problemDevicesWarn
        $critLimit = [int]$thresholds.dev.problemDevicesCrit
        $rows = Get-HrnPnpProblemDevices
        $severity = 'OK'
        if ($rows.Count -ge $critLimit) {
            $severity = 'CRIT'
        } elseif ($rows.Count -ge $warnLimit) {
            $severity = 'WARN'
        }

        $hasAudioIssue = @($rows | Where-Object { $_.Class -match 'Audio|Sound|MEDIA' }).Count -gt 0
        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'dev.device_action_manager')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'devmgmt.msc'
                    return 'STAY'
                }
            }
        }
        if ($severity -eq 'CRIT' -and $hasAudioIssue) {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = (T 'dev.device_action_audio_refresh')
                Handler = { Invoke-HrnDevAudioServicesRefreshAction }
            }
        }

        $detail = @($rows | Select-Object -First 10 | ForEach-Object {
            "{0} | Class={1} | Status={2} | Problem={3}" -f $_.FriendlyName, $_.Class, $_.Status, $_.Problem
        })
        [pscustomobject]@{
            Success = $true
            ResultTag = $(if ($rows.Count -gt 0) { 'DEV_DRIVER_ERROR_TRACE' } else { 'OK' })
            Severity = $severity
            TestSummary = @("Problemli aygıt sayısı: $($rows.Count)")
            Summary = @("Eşikler: >=$warnLimit WARN, >=$critLimit CRIT")
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message 'Aygıt durumu özeti hazır.')
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnDevAudioOutputShortcutAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_AUDIO_OUTPUT_SHORTCUT' -Risk 'READ' -Runner {
        $opened = Start-HrnShortcutTarget -Target 'ms-settings:sound'
        $devices = @()
        try {
            $devices = @(Get-CimInstance -ClassName Win32_SoundDevice -ErrorAction SilentlyContinue | Select-Object -First 5)
        } catch {
        }
        $detail = @($devices | ForEach-Object { "{0} | Status={1}" -f $_.Name, $_.Status })
        [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Outcome = @('Ses ayarları açıldı.')
            Detail = @("Açıldı: $opened") + $detail
        }
    }
}

function Invoke-HrnDevMicInputShortcutAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_MIC_INPUT_SHORTCUT' -Risk 'READ' -Runner {
        $choice = Read-HrnSimpleChoice -Title (T 'dev.mic_open_title') -Options @(
            (T 'dev.mic_choice_sound')
            (T 'dev.mic_choice_privacy')
        )

        if ($null -eq $choice) {
            return [pscustomobject]@{
                Success = $false
                ResultTag = 'OK'
                Outcome = @((T 'ui.cancelled'))
                Detail = @((T 'ui.cancelled'))
            }
        }

        $target = 'ms-settings:sound'
        $targetName = (T 'dev.mic_choice_sound')
        if ($choice -eq 2) {
            $target = 'ms-settings:privacy-microphone'
            $targetName = (T 'dev.mic_choice_privacy')
        }

        $opened = Start-HrnShortcutTarget -Target $target
        $allowed = Test-HrnCapabilityAllowed -Capability 'microphone'
        [pscustomobject]@{
            Success = $opened
            ResultTag = $(if ($allowed) { 'OK' } else { 'DEV_MIC_PRIVACY_BLOCK' })
            TestSummary = @("Mikrofon gizlilik izni: {0}" -f $(if ($allowed) { 'Açık' } else { 'Kapalı' }))
            Outcome = @('Mikrofon ayarları açıldı.')
            Detail = @("Açılan: $targetName", "Açıldı: $opened")
        }
    }
}

function Invoke-HrnDevCameraPrivacyShortcutAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_CAMERA_PRIVACY_SHORTCUT' -Risk 'READ' -Runner {
        $opened = Start-HrnShortcutTarget -Target 'ms-settings:privacy-webcam'
        $allowed = Test-HrnCapabilityAllowed -Capability 'webcam'
        [pscustomobject]@{
            Success = $true
            ResultTag = $(if ($allowed) { 'OK' } else { 'DEV_CAM_PRIVACY_BLOCK' })
            TestSummary = @("Kamera gizlilik izni: {0}" -f $(if ($allowed) { 'Açık' } else { 'Kapalı' }))
            Outcome = @('Kamera gizlilik ayarları açıldı.')
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnDevMicPrivacyShortcutAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_MIC_PRIVACY_SHORTCUT' -Risk 'READ' -Runner {
        $opened = Start-HrnShortcutTarget -Target 'ms-settings:privacy-microphone'
        $allowed = Test-HrnCapabilityAllowed -Capability 'microphone'
        [pscustomobject]@{
            Success = $true
            ResultTag = $(if ($allowed) { 'OK' } else { 'DEV_MIC_PRIVACY_BLOCK' })
            TestSummary = @("Mikrofon gizlilik izni: {0}" -f $(if ($allowed) { 'Açık' } else { 'Kapalı' }))
            Outcome = @('Mikrofon gizlilik ayarı açıldı.')
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnDevBluetoothShortcutAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_BLUETOOTH_SHORTCUT' -Risk 'READ' -Runner {
        $opened = Start-HrnShortcutTarget -Target 'ms-settings:bluetooth'
        $devices = Get-HrnBluetoothDevices
        $present = ($devices.Count -gt 0)
        [pscustomobject]@{
            Success = $true
            ResultTag = $(if ($present) { 'OK' } else { 'DEV_BLUETOOTH_OFF_OR_MISSING' })
            TestSummary = @("Bluetooth aygıt/adaptör sayısı: $($devices.Count)")
            Outcome = @('Bluetooth ayarları açıldı.')
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnDevUsbTriageAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_USB_TRIAGE' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $warnLimit = [int]$thresholds.dev.problemDevicesWarn
        $critLimit = [int]$thresholds.dev.problemDevicesCrit
        $problemCount = Get-HrnUsbProblemCount
        $severity = 'OK'
        if ($problemCount -ge $critLimit) {
            $severity = 'CRIT'
        } elseif ($problemCount -ge $warnLimit) {
            $severity = 'WARN'
        }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'dev.usb_action_manager')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'devmgmt.msc'
                    return 'STAY'
                }
            }
        }

        $detail = @()
        try {
            if (Get-Command -Name Get-PnpDevice -ErrorAction SilentlyContinue) {
                $problemDevices = @(Get-PnpDevice -Class USB -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' -or $_.Problem -ne 0 } | Select-Object -First 10)
                foreach ($dev in $problemDevices) {
                    $detail += ("{0} | Class={1} | Status={2} | Problem={3}" -f $dev.FriendlyName, $dev.Class, $dev.Status, $dev.Problem)
                }
            }
        } catch {
            $detail += $_.Exception.Message
        }
        [pscustomobject]@{
            Success = $true
            ResultTag = $(if ($problemCount -gt 0) { 'DEV_USB_DEVICE_ENUM_FAIL' } else { 'OK' })
            Severity = $severity
            TestSummary = @("Problemli USB aygıt sayısı: $problemCount")
            Summary = @("Eşikler: >=$warnLimit WARN, >=$critLimit CRIT")
            Outcome = @($(if ($problemCount -gt 0) { 'WARN: USB triage problemli aygıt buldu.' } else { 'OK: USB triage problem bulmadı.' }))
            NextSteps = @($(if ($problemCount -gt 0) { 'USB port/kablo/driver durumunu problemli aygıt listesiyle eşleştirin.' } else { 'Ek işlem gerekmiyor.' }))
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnDevDriverErrorsShortcutAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_DRIVER_ERRORS_SHORTCUT' -Risk 'READ' -Runner {
        $thresholds = Get-HrnThresholds
        $warnLimit = [int]$thresholds.dev.problemDevicesWarn
        $critLimit = [int]$thresholds.dev.problemDevicesCrit
        $rows = Invoke-HrnWithSpinner -Message (T 'ui.working') -ScriptBlock {
            try {
                return @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddDays(-7); Level = 2 } -ErrorAction SilentlyContinue | Where-Object {
                    $_.ProviderName -match 'Kernel-PnP|DriverFrameworks|UserPnp'
                } | Select-Object -First 20)
            } catch {
                return @()
            }
        }
        $eventRows = @($rows)
        $count = $eventRows.Count
        $severity = 'OK'
        if ($count -ge $critLimit) {
            $severity = 'CRIT'
        } elseif ($count -ge $warnLimit) {
            $severity = 'WARN'
        }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'dev.driver_action_manager')
                Handler = {
                    $null = Start-HrnShortcutTarget -Target 'devmgmt.msc'
                    return 'STAY'
                }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = (T 'dev.driver_action_audio_refresh')
                Handler = { Invoke-HrnDevAudioServicesRefreshAction }
            }
        }

        $providerTop = @($eventRows | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 10)
        $eventIdTop = @($eventRows | Group-Object Id | Sort-Object Count -Descending | Select-Object -First 5)
        $problemDevices = @(Get-HrnPnpProblemDevices | Select-Object -First 10)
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
        foreach ($ev in @($eventRows | Select-Object -First 5)) {
            $msg = ''
            try { $msg = [string]$ev.Message } catch {}
            $msg = ($msg -replace "(`r|`n)+", ' ').Trim()
            if ($msg.Length -gt 120) {
                $msg = $msg.Substring(0, 120) + '...'
            }
            $detail += ("{0} | {1} | Id={2} | {3}" -f $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm'), $ev.ProviderName, $ev.Id, $msg)
        }
        $detail += '[Problemli Cihazlar]'
        foreach ($dev in $problemDevices) {
            $detail += ("{0} | Class={1} | Status={2} | Problem={3}" -f $dev.FriendlyName, $dev.Class, $dev.Status, $dev.Problem)
        }
        [pscustomobject]@{
            Success = $true
            ResultTag = $(if ($count -gt 0) { 'DEV_DRIVER_ERROR_TRACE' } else { 'OK' })
            Severity = $severity
            TestSummary = @("Son 7 gün driver error: $count")
            Outcome = @($(if ($count -gt 0) { 'WARN: Driver hata izi bulundu.' } else { 'OK: Driver hata izi bulunmadı.' }))
            NextSteps = @($(if ($count -gt 0) { 'Top Provider/EventId kayıtlarına göre sürücü güncelleme veya geri alma uygulayın.' } else { 'Ek işlem gerekmiyor.' }))
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnDevAudioServicesRefreshAction {
    Invoke-HrnSafeAdminActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_AUDIO_SERVICES_REFRESH' -Runner {
        Invoke-HrnDevAudioServicesRefreshCore
    }
}

function Invoke-HrnDevXDiagAction {
    Invoke-HrnActionRunner -Module 'DEV' -ModuleTitleKey 'module.dev.title' -ActionId 'DEV_X_DIAG' -Risk 'READ' -Runner {
        $micAllowed = Test-HrnCapabilityAllowed -Capability 'microphone'
        $camAllowed = Test-HrnCapabilityAllowed -Capability 'webcam'
        $audioDefault = Get-HrnDevAudioDefaultState
        $btCount = @(Get-HrnBluetoothDevices).Count
        $usbProblem = Get-HrnUsbProblemCount
        $driverErrors = Get-HrnDevDriverErrorCount

        $tag = 'DEV_NO_CLEAR_DEVICE_ROOT_CAUSE'
        if (-not $micAllowed) {
            $tag = 'DEV_MIC_PRIVACY_BLOCK'
        } elseif (-not $camAllowed) {
            $tag = 'DEV_CAM_PRIVACY_BLOCK'
        } elseif ($audioDefault.WrongDefault) {
            $tag = 'DEV_WRONG_DEFAULT_AUDIO'
        } elseif ($btCount -eq 0) {
            $tag = 'DEV_BLUETOOTH_OFF_OR_MISSING'
        } elseif ($usbProblem -gt 0) {
            $tag = 'DEV_USB_DEVICE_ENUM_FAIL'
        } elseif ($driverErrors -gt 0) {
            $tag = 'DEV_DRIVER_ERROR_TRACE'
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            TestSummary = @("Mic=$micAllowed | Cam=$camAllowed | AudioDefaultIssue=$($audioDefault.WrongDefault) | BT=$btCount | USBproblem=$usbProblem | DriverErr=$driverErrors")
            Detail = @(
                ("Playback default: {0}" -f $audioDefault.Playback)
                ("Record default: {0}" -f $audioDefault.Record)
                ("Audio default reason: {0}" -f $audioDefault.Reason)
            )
        }
    } -ShowDiag
}

function Invoke-HrnDevMenu {
    if (Get-Command -Name Show-HrnScaffoldModuleMenu -ErrorAction SilentlyContinue) {
        Show-HrnScaffoldModuleMenu -ModuleCode 'DEV' -ModuleTitleKey 'module.dev.title' -ActionDefinitions (Get-HrnDevActionDefinitions) -DiagActionId 'DEV_X_DIAG' -RecommendedSafeActionId 'DEV_AUDIO_SERVICES_REFRESH'
    }
}

