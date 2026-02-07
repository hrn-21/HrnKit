Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-HrnStorageActionDefinitions {
    $actions = @(
        [pscustomobject]@{ Id = 'STORAGE_X_DIAG'; Risk = 'READ'; IsDiag = $true; ResultTag = 'STORAGE_NO_CLEAR_BLOAT'; Implemented = $true }
        [pscustomobject]@{ Id = 'STORAGE_DISK_SUMMARY'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'STORAGE_TEMP_CLEAN'; Risk = 'SAFE'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'STORAGE_RECYCLE_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'STORAGE_BIG_FOLDERS_REPORT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'STORAGE_DOWNLOADS_TOP'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'STORAGE_WINDOWS_CLEAN_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'STORAGE_UPDATE_CACHE_REPORT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'STORAGE_DRIVER_CACHE_REPORT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'STORAGE_WINDOWSOLD_REPORT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
    )

    return $actions
}

function Get-HrnStorageThresholds {
    $global = Get-HrnThresholds
    $s = $global.storage
    return [pscustomobject]@{
        UpdateCacheWarnBytes = ([double]$s.updateCacheWarnMB * 1MB)
        UpdateCacheCritBytes = ([double]$s.updateCacheCritMB * 1MB)
        WindowsOldWarnBytes = ([double]$s.windowsOldWarnMB * 1MB)
        TempWarnBytes = ([double]$s.tempWarnMB * 1MB)
        TempCritBytes = ([double]$s.tempCritMB * 1MB)
        CFreeWarnPercent = [int]$s.lowDiskWarnPct
        CFreeCritPercent = [int]$s.lowDiskCritPct
        DownloadsWarnBytes = ([double]$s.downloadsWarnMB * 1MB)
        DownloadsCritBytes = ([double]$s.downloadsCritMB * 1MB)
        DriverCacheWarnBytes = ([double]$s.driverCacheWarnMB * 1MB)
        DriverCacheCritBytes = ([double]$s.driverCacheCritMB * 1MB)
    }
}

function Get-HrnStorageSeverityByBytes {
    param(
        [Parameter(Mandatory = $true)][double]$Bytes,
        [Parameter(Mandatory = $true)][double]$WarnBytes,
        [Parameter(Mandatory = $true)][double]$CritBytes
    )
    if ($Bytes -ge $CritBytes) { return 'CRIT' }
    if ($Bytes -ge $WarnBytes) { return 'WARN' }
    return 'OK'
}

function Get-HrnStorageSeverityByPercentLow {
    param(
        [Parameter(Mandatory = $true)][int]$Value,
        [Parameter(Mandatory = $true)][int]$WarnBelow,
        [Parameter(Mandatory = $true)][int]$CritBelow
    )
    if ($Value -lt $CritBelow) { return 'CRIT' }
    if ($Value -lt $WarnBelow) { return 'WARN' }
    return 'OK'
}

function Convert-HrnShortPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    $trimmed = $Path
    if ($trimmed.StartsWith($env:USERPROFILE, [System.StringComparison]::InvariantCultureIgnoreCase)) {
        $trimmed = $trimmed.Replace($env:USERPROFILE, '%USERPROFILE%')
    }
    if ($trimmed.Length -gt 100) {
        return ('...' + $trimmed.Substring($trimmed.Length - 100))
    }
    return $trimmed
}

function Get-HrnStorageUserRootTargets {
    $targets = @(
        (Join-Path $env:USERPROFILE 'Downloads')
        (Join-Path $env:USERPROFILE 'Desktop')
        (Join-Path $env:USERPROFILE 'Documents')
        (Join-Path $env:USERPROFILE 'Pictures')
        (Join-Path $env:USERPROFILE 'Videos')
    )

    return @($targets | Where-Object { Test-Path -LiteralPath $_ })
}

function Get-HrnSafeFolderSizeBytes {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return 0.0
    }

    try {
        $sum = Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum
        if ($sum -and $sum.Sum) {
            return [double]$sum.Sum
        }
    } catch {
    }

    return 0.0
}

function Get-HrnStorageTopFolderItems {
    param([Parameter(Mandatory = $true)][string[]]$RootTargets)

    $rows = @()
    foreach ($root in $RootTargets) {
        $rootName = Split-Path -Leaf $root
        try {
            $subFolders = Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue
            foreach ($folder in $subFolders) {
                $size = Get-HrnSafeFolderSizeBytes -Path $folder.FullName
                $rows += [pscustomobject]@{
                    Name = ("{0}\{1}" -f $rootName, $folder.Name)
                    Path = $folder.FullName
                    Bytes = $size
                }
            }
        } catch {
        }
    }

    return @($rows | Sort-Object Bytes -Descending | Select-Object -First 10)
}

function Get-HrnStorageDownloadsTopItems {
    $path = Get-HrnDownloadsPath
    if (-not (Test-Path -LiteralPath $path)) {
        return @()
    }

    try {
        return @(Get-ChildItem -LiteralPath $path -File -Force -ErrorAction SilentlyContinue | Sort-Object Length -Descending | Select-Object -First 20)
    } catch {
        return @()
    }
}

function Get-HrnStorageUpdateCacheInfo {
    $swDistPath = Join-Path $env:windir 'SoftwareDistribution\Download'
    $doPath = Join-Path $env:ProgramData 'Microsoft\Windows\DeliveryOptimization\Cache'

    $swBytes = Get-HrnSafeFolderSizeBytes -Path $swDistPath
    $doBytes = Get-HrnSafeFolderSizeBytes -Path $doPath
    $total = $swBytes + $doBytes

    return [pscustomobject]@{
        SoftwareDistributionPath = $swDistPath
        DeliveryOptimizationPath = $doPath
        SoftwareDistributionBytes = $swBytes
        DeliveryOptimizationBytes = $doBytes
        TotalBytes = $total
    }
}

function Get-HrnStorageKnownDriverCacheTargets {
    $targets = @(
        'C:\NVIDIA'
        'C:\AMD'
        'C:\Intel'
        (Join-Path $env:ProgramData 'NVIDIA Corporation\Downloader')
    )
    return @($targets | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | Select-Object -Unique)
}

function Get-HrnStorageTopEntriesLines {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [int]$Limit = 10
    )

    $lines = @()
    if (-not (Test-Path -LiteralPath $Path)) {
        $lines += '- (yol bulunamadı)'
        return $lines
    }

    $topFolders = @()
    try {
        $folderRows = @()
        foreach ($dir in @(Get-ChildItem -LiteralPath $Path -Directory -Force -ErrorAction SilentlyContinue)) {
            $folderRows += [pscustomobject]@{
                Path = $dir.FullName
                Bytes = (Get-HrnSafeFolderSizeBytes -Path $dir.FullName)
            }
        }
        $topFolders = @($folderRows | Sort-Object Bytes -Descending | Select-Object -First ([Math]::Max(1, [int]($Limit / 2))))
    } catch {
        $topFolders = @()
    }

    $topFiles = @()
    try {
        $topFiles = @(Get-ChildItem -LiteralPath $Path -File -Recurse -Force -ErrorAction SilentlyContinue | Sort-Object Length -Descending | Select-Object -First ([Math]::Max(1, $Limit - $topFolders.Count)))
    } catch {
        $topFiles = @()
    }

    foreach ($item in $topFolders) {
        $lines += ("Klasör | {0} | {1}" -f (Convert-HrnShortPath -Path $item.Path), (Convert-HrnBytes -Bytes ([double]$item.Bytes)))
    }
    foreach ($file in $topFiles) {
        $lines += ("Dosya | {0} | {1}" -f (Convert-HrnShortPath -Path $file.FullName), (Convert-HrnBytes -Bytes ([double]$file.Length)))
    }

    if ($lines.Count -eq 0) {
        $lines += '- (içerik bulunamadı)'
    }

    return @($lines | Select-Object -First $Limit)
}

function Test-HrnYesNo {
    param([Parameter(Mandatory = $true)][string]$Prompt)

    $answer = (Read-Host $Prompt).Trim().ToUpperInvariant()
    return ($answer -in @('Y', 'YES', 'E', 'EVET'))
}

function Invoke-HrnStorageDriverCacheCleanCore {
    param([Parameter(Mandatory = $true)][string[]]$Targets)

    $limits = Get-HrnStorageThresholds
    $totalBeforeBytes = 0.0
    $totalAfterBytes = 0.0
    $deletedFiles = 0
    $deletedDirs = 0
    $skipped = 0
    $detail = @()

    foreach ($target in @($Targets | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $target)) {
            continue
        }

        $beforeBytes = Get-HrnSafeFolderSizeBytes -Path $target
        $totalBeforeBytes += $beforeBytes

        $items = @()
        try {
            $items = @(Get-ChildItem -LiteralPath $target -Recurse -Force -ErrorAction SilentlyContinue | Sort-Object FullName -Descending)
        } catch {
            $items = @()
        }

        foreach ($item in $items) {
            try {
                Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
                if ($item.PSIsContainer) {
                    $deletedDirs++
                } else {
                    $deletedFiles++
                }
            } catch {
                $skipped++
                $detail += ("Atlandı: {0} | {1}" -f (Convert-HrnShortPath -Path $item.FullName), $_.Exception.Message)
            }
        }

        try {
            if (Test-Path -LiteralPath $target) {
                Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
                $deletedDirs++
            }
        } catch {
            $skipped++
            $detail += ("Atlandı: {0} | {1}" -f (Convert-HrnShortPath -Path $target), $_.Exception.Message)
        }

        $afterBytes = Get-HrnSafeFolderSizeBytes -Path $target
        $totalAfterBytes += $afterBytes
    }

    $savedBytes = [Math]::Max(0, $totalBeforeBytes - $totalAfterBytes)
    $severity = Get-HrnStorageSeverityByBytes -Bytes $totalAfterBytes -WarnBytes $limits.DriverCacheWarnBytes -CritBytes $limits.DriverCacheCritBytes
    $resultTag = if ($severity -eq 'OK') { 'OK' } else { 'STORAGE_DRIVER_INSTALLER_CACHE_SUSPECT' }

    $summary = @(
        ("Silinen: {0} dosya | {1} klasör" -f $deletedFiles, $deletedDirs)
        ("Atlanan: {0} | Kazanım: ~{1}" -f $skipped, (Convert-HrnBytes -Bytes $savedBytes))
    )
    $outcome = Format-HrnSeverityOutcome -Severity $(if ($savedBytes -gt 0) { 'OK' } else { 'WARN' }) -Message (T 'storage.drivercache_clean_outcome')
    $next = if ($severity -eq 'OK') { (T 'storage.drivercache_clean_next_ok') } else { (T 'storage.drivercache_clean_next_warn') }

    $detailLines = @()
    $detailLines += ("Hedefler: {0}" -f (($Targets | ForEach-Object { Convert-HrnShortPath -Path $_ }) -join ', '))
    $detailLines += ("Önce: {0} | Sonra: {1}" -f (Convert-HrnBytes -Bytes $totalBeforeBytes), (Convert-HrnBytes -Bytes $totalAfterBytes))
    if ($detail.Count -gt 0) {
        $detailLines += @($detail | Select-Object -First 10)
    }

    return [pscustomobject]@{
        Success = $true
        ResultTag = $resultTag
        TestSummary = @("Driver cache temizleme")
        Summary = $summary
        Outcome = @($outcome)
        NextSteps = @($next)
        Detail = $detailLines
    }
}

function Invoke-HrnStorageDriverCacheCleanAction {
    param([Parameter(Mandatory = $true)][string[]]$Targets)

    Invoke-HrnSafeAdminActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_DRIVER_CACHE_REPORT' -Runner {
        Invoke-HrnStorageDriverCacheCleanCore -Targets $Targets
    }
}

function Invoke-HrnStorageWindowsOldCleanupShortcutAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_WINDOWSOLD_REPORT' -Risk 'SAFE' -Runner {
        $opened = $false
        $path = (Get-Command -Name cleanmgr.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        if ($path) {
            $opened = Start-HrnShortcutTarget -Target $path
        }
        if (-not $opened) {
            $opened = Start-HrnShortcutTarget -Target 'ms-settings:storagesense'
        }

        [pscustomobject]@{
            Success = $opened
            ResultTag = 'OK'
            TestSummary = @("Windows.old kaldırma yönlendirmesi")
            Outcome = @($(if ($opened) { "OK: {0}" -f (T 'storage.windowsold_cleanup_note') } else { 'FAIL: Temizleme ekranı açılamadı.' }))
            NextSteps = @((T 'storage.windowsold_cleanup_note'))
            Detail = @("Açıldı: $opened")
        }
    }
}

function Get-HrnStorageDriverCacheInfo {
    $paths = Get-HrnStorageKnownDriverCacheTargets
    $items = @()
    $total = 0.0

    foreach ($path in $paths) {
        $bytes = Get-HrnSafeFolderSizeBytes -Path $path
        if ($bytes -gt 0) {
            $items += [pscustomobject]@{
                Name = $path
                Path = $path
                Bytes = $bytes
            }
            $total += $bytes
        }
    }

    return [pscustomobject]@{
        Items = @($items | Sort-Object Bytes -Descending)
        TotalBytes = $total
        Targets = @($paths)
    }
}

function Get-HrnStorageWindowsOldInfo {
    $path = 'C:\Windows.old'
    $exists = Test-Path -LiteralPath $path
    $bytes = if ($exists) { Get-HrnSafeFolderSizeBytes -Path $path } else { 0.0 }

    return [pscustomobject]@{
        Exists = $exists
        Path = $path
        Bytes = $bytes
    }
}

function Get-HrnStorageSnapshot {
    $drive = Get-HrnCDriveInfo
    $downloadsPath = Get-HrnDownloadsPath
    $downloadsBytes = Get-HrnSafeFolderSizeBytes -Path $downloadsPath
    $update = Get-HrnStorageUpdateCacheInfo
    $driver = Get-HrnStorageDriverCacheInfo
    $windowsOld = Get-HrnStorageWindowsOldInfo

    return [pscustomobject]@{
        CDrive = $drive
        DownloadsPath = $downloadsPath
        DownloadsBytes = $downloadsBytes
        UpdateCache = $update
        DriverCache = $driver
        WindowsOld = $windowsOld
    }
}

function Resolve-HrnStorageDiagTag {
    param([Parameter(Mandatory = $true)]$Snapshot)

    $limits = Get-HrnStorageThresholds
    $freePct = if ($Snapshot.CDrive) { [int]$Snapshot.CDrive.FreePercent } else { 100 }
    if ($freePct -lt $limits.CFreeWarnPercent) {
        return 'STORAGE_LOW_SPACE'
    }

    if ([double]$Snapshot.DownloadsBytes -ge $limits.DownloadsWarnBytes) {
        return 'STORAGE_DOWNLOADS_BLOAT'
    }

    if ([double]$Snapshot.UpdateCache.TotalBytes -ge $limits.UpdateCacheWarnBytes) {
        return 'STORAGE_UPDATE_CACHE_SUSPECT'
    }

    if ([bool]$Snapshot.WindowsOld.Exists -and [double]$Snapshot.WindowsOld.Bytes -ge $limits.WindowsOldWarnBytes) {
        return 'STORAGE_WINDOWSOLD_PRESENT'
    }

    if ([double]$Snapshot.DriverCache.TotalBytes -ge $limits.DriverCacheCritBytes) {
        return 'STORAGE_DRIVER_INSTALLER_CACHE_SUSPECT'
    }

    return 'STORAGE_NO_CLEAR_BLOAT'
}

function Invoke-HrnStorageDiskSummaryAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_DISK_SUMMARY' -Risk 'READ' -Runner {
        $limits = Get-HrnStorageThresholds
        $rows = @()
        $diskCount = 0
        $cFreePct = 100
        try {
            $disks = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction Stop
            foreach ($disk in $disks) {
                $diskCount++
                $total = [double]$disk.Size
                $free = [double]$disk.FreeSpace
                $freePct = if ($total -gt 0) { [int][Math]::Round(($free / $total) * 100, 0) } else { 0 }
                if ($disk.DeviceID -eq 'C:') {
                    $cFreePct = $freePct
                }
                $rows += ("{0} | Free={1} / Total={2} ({3}%)" -f $disk.DeviceID, (Convert-HrnBytes -Bytes $free), (Convert-HrnBytes -Bytes $total), $freePct)
            }
        } catch {
            $rows += ("Disk bilgisi alınamadı: {0}" -f $_.Exception.Message)
        }
        $severity = Get-HrnStorageSeverityByPercentLow -Value $cFreePct -WarnBelow $limits.CFreeWarnPercent -CritBelow $limits.CFreeCritPercent
        $outcome = Format-HrnSeverityOutcome -Severity $severity -Message 'Disk özeti hazır.'
        $next = 'Büyük klasör raporu ile alan kullanımını kontrol edin.'
        if ($severity -eq 'CRIT') {
            $next = 'Boş alan kritik. Temp temizliği ve büyük dosya temizliği uygulayın.'
        } elseif ($severity -eq 'WARN') {
            $next = 'Boş alan düşüyor. Downloads ve cache klasörlerini gözden geçirin.'
        }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = 'Disk Temizleme ekranını aç'
                Handler = { Invoke-HrnStorageWindowsCleanShortcutAction }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = 'Geçici dosyaları temizle'
                Handler = { Invoke-HrnStorageTempCleanExecuteAction }
            }
            $actions += [pscustomobject]@{
                Key = 'X'
                Type = 'SHORTCUT'
                Label = 'Depolama teşhisini çalıştır'
                Handler = { Invoke-HrnStorageXDiagAction }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Severity = $severity
            TestSummary = @("Sürücü sayısı: {0}" -f $diskCount)
            Summary = @("C: boş alan: {0}%" -f $cFreePct) + $rows
            Outcome = @($outcome)
            NextSteps = @($next)
            Detail = $rows
            Actions = $actions
        }
    }
}

function Get-HrnStorageTempInfo {
    $tempPaths = @($env:TEMP, $env:TMP | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) | Select-Object -Unique
    $totalBytes = 0.0
    $totalFiles = 0
    $detail = @()
    $topFiles = @()

    foreach ($path in $tempPaths) {
        if (-not (Test-Path -LiteralPath $path)) {
            continue
        }
        $files = @(Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue)
        $totalFiles += $files.Count
        $sum = $files | Measure-Object -Property Length -Sum
        if ($sum -and $sum.Sum) {
            $totalBytes += [double]$sum.Sum
        }
        $topFiles += @($files | Sort-Object Length -Descending | Select-Object -First 10)
        $detail += ("Temp yolu: {0}" -f (Convert-HrnShortPath -Path $path))
    }

    $topLines = @($topFiles | Sort-Object Length -Descending | Select-Object -First 10 | ForEach-Object {
        "{0} | {1}" -f (Convert-HrnShortPath -Path $_.FullName), (Convert-HrnBytes -Bytes ([double]$_.Length))
    })

    return [pscustomobject]@{
        Paths = $tempPaths
        TotalBytes = $totalBytes
        TotalFiles = $totalFiles
        Detail = @($detail + @('[Top 10 Temp Dosya]') + $topLines)
    }
}

function Invoke-HrnStorageTempCleanCore {
    $limits = Get-HrnStorageThresholds
    $tempPaths = @($env:TEMP, $env:TMP | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) | Select-Object -Unique
    $deletedCount = 0
    $skippedCount = 0
    $beforeBytes = 0.0
    $beforeFiles = 0
    $afterBytes = 0.0
    $afterFiles = 0
    $errors = @()

    foreach ($path in $tempPaths) {
        if (-not (Test-Path -LiteralPath $path)) {
            continue
        }

        $beforeItems = @(Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue)
        $beforeFiles += $beforeItems.Count
        $beforeBytes += (($beforeItems | Measure-Object -Property Length -Sum).Sum)

        try {
            $items = Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue
            foreach ($item in $items) {
                try {
                    Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
                    $deletedCount++
                } catch {
                    $skippedCount++
                    $errors += ("{0}: {1}" -f (Convert-HrnShortPath -Path $item.FullName), $_.Exception.Message)
                }
            }
        } catch {
            $errors += ("{0}: {1}" -f (Convert-HrnShortPath -Path $path), $_.Exception.Message)
        }

        $afterItems = @(Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue)
        $afterFiles += $afterItems.Count
        $afterBytes += (($afterItems | Measure-Object -Property Length -Sum).Sum)
    }

    $savedBytes = [Math]::Max(0, $beforeBytes - $afterBytes)
    $severity = Get-HrnStorageSeverityByBytes -Bytes $afterBytes -WarnBytes $limits.TempWarnBytes -CritBytes $limits.TempCritBytes
    $outcomeText = Format-HrnSeverityOutcome -Severity 'OK' -Message 'Temp temizlendi.'
    if ($severity -eq 'WARN') {
        $outcomeText = Format-HrnSeverityOutcome -Severity 'WARN' -Message 'Temp temizlendi, kalan veri hala yüksek.'
    } elseif ($severity -eq 'CRIT') {
        $outcomeText = Format-HrnSeverityOutcome -Severity 'CRIT' -Message 'Temp temizlendi, ancak kalan veri çok yüksek.'
    }

    $remainingTop = @()
    foreach ($path in $tempPaths) {
        if (-not (Test-Path -LiteralPath $path)) {
            continue
        }
        $remainingTop += @(Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue | Sort-Object Length -Descending | Select-Object -First 10)
    }
    $remainingTop = @($remainingTop | Sort-Object Length -Descending | Select-Object -First 10 | ForEach-Object {
        "{0} | {1}" -f (Convert-HrnShortPath -Path $_.FullName), (Convert-HrnBytes -Bytes ([double]$_.Length))
    })

    $summary = @(
        ("Silinen: {0} | Atlanan: {1} | Kazanım: ~{2}" -f $deletedCount, $skippedCount, (Convert-HrnBytes -Bytes $savedBytes))
        ("Önce: {0} dosya / {1} | Sonra: {2} dosya / {3}" -f $beforeFiles, (Convert-HrnBytes -Bytes $beforeBytes), $afterFiles, (Convert-HrnBytes -Bytes $afterBytes))
    )

    $detail = @()
    $detail += ("Temp yolları: {0}" -f (($tempPaths | ForEach-Object { Convert-HrnShortPath -Path $_ }) -join ', '))
    $detail += ("Kalan en büyük 10 dosya:")
    $detail += $remainingTop
    if ($errors.Count -gt 0) {
        $detail += ("Atlanan örnekler:")
        $detail += @($errors | Select-Object -First 10)
    }

    return [pscustomobject]@{
        Success = $true
        ResultTag = 'OK'
        TestSummary = @("Temp temizliği: {0} dosya işlendi" -f ($deletedCount + $skippedCount))
        Summary = $summary
        Outcome = @($outcomeText)
        NextSteps = @("Kilitli dosyalar atlandı (normal).")
        Detail = $detail
    }
}

function Invoke-HrnStorageTempCleanExecuteAction {
    Invoke-HrnSafeActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_TEMP_CLEAN' -Runner {
        Invoke-HrnStorageTempCleanCore
    }
}

function Invoke-HrnStorageTempCleanAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_TEMP_CLEAN' -Risk 'READ' -Runner {
        $limits = Get-HrnStorageThresholds
        $info = Get-HrnStorageTempInfo
        $severity = Get-HrnStorageSeverityByBytes -Bytes ([double]$info.TotalBytes) -WarnBytes $limits.TempWarnBytes -CritBytes $limits.TempCritBytes
        $tag = if ($severity -eq 'OK') { 'OK' } else { 'STORAGE_APPDATA_CACHE_SUSPECT' }

        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SAFE'
                Label = 'Geçici dosyaları temizle'
                Handler = { Invoke-HrnStorageTempCleanExecuteAction }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = @("Temp dosya: {0}" -f $info.TotalFiles)
            Summary = @("Toplam temp boyutu: {0}" -f (Convert-HrnBytes -Bytes ([double]$info.TotalBytes)))
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message $(if ($severity -eq 'OK') { 'Temp boyutu normal, temizleme gerekmiyor.' } else { 'Temp boyutu yüksek.' }))
            NextSteps = @($(if ($severity -eq 'OK') { 'Ek işlem gerekmiyor.' } else { 'A ile güvenli temizlik başlatabilirsiniz.' }))
            Detail = $info.Detail
            Actions = $actions
        }
    }
}

function Invoke-HrnStorageRecycleShortcutAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_RECYCLE_SHORTCUT' -Risk 'READ' -Runner {
        $opened = $false
        try {
            Start-Process -FilePath 'explorer.exe' -ArgumentList 'shell:RecycleBinFolder' -ErrorAction Stop | Out-Null
            $opened = $true
        } catch {
            $opened = $false
        }
        [pscustomobject]@{
            Success = $opened
            ResultTag = 'OK'
            Outcome = @("Geri Dönüşüm Kutusu açıldı.")
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnStorageBigFoldersReportAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_BIG_FOLDERS_REPORT' -Risk 'READ' -Runner {
        $limits = Get-HrnStorageThresholds
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $targets = Get-HrnStorageUserRootTargets
        $rows = Invoke-HrnWithSpinner -Message (T 'ui.working') -ArgumentList @($targets) -ScriptBlock {
            param($RootTargets)
            $resultRows = @()
            foreach ($root in $RootTargets) {
                if (-not (Test-Path -LiteralPath $root)) {
                    continue
                }
                $rootName = Split-Path -Leaf $root
                $subFolders = Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue
                foreach ($folder in $subFolders) {
                    $bytes = 0.0
                    try {
                        $sum = Get-ChildItem -LiteralPath $folder.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum
                        if ($sum -and $sum.Sum) {
                            $bytes = [double]$sum.Sum
                        }
                    } catch {
                    }
                    $resultRows += [pscustomobject]@{
                        Name = ("{0}\{1}" -f $rootName, $folder.Name)
                        Path = $folder.FullName
                        Bytes = $bytes
                    }
                }
            }
            return @($resultRows | Sort-Object Bytes -Descending | Select-Object -First 10)
        }
        $sw.Stop()

        $lines = @()
        foreach ($row in $rows) {
            $lines += ("{0} | {1}" -f (Convert-HrnShortPath -Path $row.Path), (Convert-HrnBytes -Bytes ([double]$row.Bytes)))
        }
        $detailLines = @()
        $detailLines += 'Tarama hedefleri:'
        $detailLines += @($targets | ForEach-Object { Convert-HrnShortPath -Path $_ })
        $detailLines += 'Top 10 klasör:'
        $detailLines += $lines

        $drive = Get-HrnCDriveInfo
        $freePct = if ($drive) { [int]$drive.FreePercent } else { 100 }
        $severity = Get-HrnStorageSeverityByPercentLow -Value $freePct -WarnBelow $limits.CFreeWarnPercent -CritBelow $limits.CFreeCritPercent
        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = 'Disk Temizleme ekranını aç'
                Handler = { Invoke-HrnStorageWindowsCleanShortcutAction }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = 'Geçici dosyaları temizle'
                Handler = { Invoke-HrnStorageTempCleanExecuteAction }
            }
            $actions += [pscustomobject]@{
                Key = 'X'
                Type = 'SHORTCUT'
                Label = 'Depolama teşhisi çalıştır'
                Handler = { Invoke-HrnStorageXDiagAction }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Severity = $severity
            TestSummary = @("En büyük 10 listelendi")
            Summary = @(
                ("Taranan klasör: {0}" -f $targets.Count)
                ("{0}: {1}s" -f (T 'ui.duration_label'), ([Math]::Round($sw.Elapsed.TotalSeconds, 1)))
                ("C: boş alan: {0}%" -f $freePct)
            )
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message 'Büyük klasör raporu hazır.')
            NextSteps = @($(if ($severity -eq 'OK') { 'Büyük klasörlerden başlayarak temizlik planlayın.' } elseif ($severity -eq 'WARN') { 'Disk alanı daralıyor. Disk Temizleme ekranını açın.' } else { 'Kritik alan durumu. Temizlik ve depolama teşhisi önerilir.' }))
            Detail = $detailLines
            Actions = $actions
        }
    }
}

function Invoke-HrnStorageDownloadsTopAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_DOWNLOADS_TOP' -Risk 'READ' -Runner {
        $limits = Get-HrnStorageThresholds
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $downloads = Get-HrnDownloadsPath
        $downloadsTotal = Get-HrnSafeFolderSizeBytes -Path $downloads
        $rows = Invoke-HrnWithSpinner -Message (T 'ui.working') -ScriptBlock {
            param($Path)
            if (-not (Test-Path -LiteralPath $Path)) { return @() }
            return @(Get-ChildItem -LiteralPath $Path -File -Force -ErrorAction SilentlyContinue | Sort-Object Length -Descending | Select-Object -First 20)
        } -ArgumentList @($downloads)
        $sw.Stop()

        $lines = @()
        foreach ($row in $rows) {
            $lines += ("{0} | {1} | {2}" -f (Convert-HrnShortPath -Path $row.FullName), (Convert-HrnBytes -Bytes ([double]$row.Length)), ($row.LastWriteTime.ToString('yyyy-MM-dd HH:mm')))
        }

        $severity = Get-HrnStorageSeverityByBytes -Bytes ([double]$downloadsTotal) -WarnBytes $limits.DownloadsWarnBytes -CritBytes $limits.DownloadsCritBytes
        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = 'Disk Temizleme ekranını aç'
                Handler = { Invoke-HrnStorageWindowsCleanShortcutAction }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'S'
                Type = 'SAFE'
                Label = 'Geçici dosyaları temizle'
                Handler = { Invoke-HrnStorageTempCleanExecuteAction }
            }
            $actions += [pscustomobject]@{
                Key = 'X'
                Type = 'SHORTCUT'
                Label = 'Depolama teşhisi çalıştır'
                Handler = { Invoke-HrnStorageXDiagAction }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Severity = $severity
            TestSummary = @("En büyük 10 dosya listelendi")
            Summary = @(
                ("Taranan klasör: {0}" -f (Convert-HrnShortPath -Path $downloads))
                ("{0}: {1}s" -f (T 'ui.duration_label'), ([Math]::Round($sw.Elapsed.TotalSeconds, 1)))
                ("Downloads toplam: {0}" -f (Convert-HrnBytes -Bytes ([double]$downloadsTotal)))
            )
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message 'Downloads raporu hazır.')
            NextSteps = @($(if ($severity -eq 'OK') { 'En büyük dosyaları gözden geçirip gereksiz olanları kaldırın.' } elseif ($severity -eq 'WARN') { 'Downloads boyutu artmış. Temizlik ekranını açın.' } else { 'Downloads çok büyük. Temizlik + depolama teşhisi önerilir.' }))
            Detail = @("Tarama hedefi:", (Convert-HrnShortPath -Path $downloads), "Top 10 dosya:") + @($lines | Select-Object -First 10)
            Actions = $actions
        }
    }
}

function Invoke-HrnStorageWindowsCleanShortcutAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_WINDOWS_CLEAN_SHORTCUT' -Risk 'READ' -Runner {
        $opened = $false
        $path = (Get-Command -Name cleanmgr.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        if ($path) {
            $opened = Start-HrnShortcutTarget -Target $path
        }
        if (-not $opened) {
            $opened = Start-HrnShortcutTarget -Target 'ms-settings:storagesense'
        }

        [pscustomobject]@{
            Success = $opened
            ResultTag = 'OK'
            Outcome = @("Windows temizleme ekranı açıldı.")
            Detail = @("Açıldı: $opened")
        }
    }
}

function Invoke-HrnStorageUpdateCacheReportAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_UPDATE_CACHE_REPORT' -Risk 'READ' -Runner {
        $limits = Get-HrnStorageThresholds
        $info = Get-HrnStorageUpdateCacheInfo
        $severity = Get-HrnStorageSeverityByBytes -Bytes ([double]$info.TotalBytes) -WarnBytes $limits.UpdateCacheWarnBytes -CritBytes $limits.UpdateCacheCritBytes
        $tag = if ($severity -eq 'OK') { 'OK' } else { 'STORAGE_UPDATE_CACHE_SUSPECT' }
        $next = 'Update cache boyutu normal. Ek işleme gerek yok.'
        if ($severity -eq 'WARN') {
            $next = 'Disk Temizleme veya Storage Sense ile cache temizliğini değerlendirin.'
        } elseif ($severity -eq 'CRIT') {
            $next = 'Önce Disk Temizleme deneyin; sorun sürerse HEALTH_UPDATE_RESET_COMPONENTS (RISK) düşünün.'
        }
        $detail = @()
        $detail += ("SoftwareDistribution: {0} ({1})" -f $info.SoftwareDistributionPath, (Convert-HrnBytes -Bytes $info.SoftwareDistributionBytes))
        $detail += @((Get-HrnStorageTopEntriesLines -Path $info.SoftwareDistributionPath) | ForEach-Object { "  $_" })
        $detail += ("Delivery Optimization: {0} ({1})" -f $info.DeliveryOptimizationPath, (Convert-HrnBytes -Bytes $info.DeliveryOptimizationBytes))
        $detail += @((Get-HrnStorageTopEntriesLines -Path $info.DeliveryOptimizationPath) | ForEach-Object { "  $_" })
        $actions = @()
        if ($severity -eq 'WARN' -or $severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'storage.updatecache_action_safe')
                Handler = { Invoke-HrnStorageWindowsCleanShortcutAction }
            }
        }
        if ($severity -eq 'CRIT') {
            $actions += [pscustomobject]@{
                Key = 'R'
                Type = 'RISK'
                Label = (T 'storage.updatecache_action_risk')
                Handler = {
                    $confirm = Test-HrnYesNo -Prompt (T 'storage.updatecache_redirect_prompt')
                    if (-not $confirm) {
                        return 'STAY'
                    }
                    Invoke-HrnHealthUpdateResetComponentsAction
                }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = @("Update cache raporu")
            Summary = @(
                ("Toplam: {0}" -f (Convert-HrnBytes -Bytes $info.TotalBytes))
                ("{0} | {1}" -f (Convert-HrnShortPath -Path $info.SoftwareDistributionPath), (Convert-HrnBytes -Bytes $info.SoftwareDistributionBytes))
                ("{0} | {1}" -f (Convert-HrnShortPath -Path $info.DeliveryOptimizationPath), (Convert-HrnBytes -Bytes $info.DeliveryOptimizationBytes))
            )
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message 'Update cache raporu hazır.')
            NextSteps = @($next)
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnStorageDriverCacheReportAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_DRIVER_CACHE_REPORT' -Risk 'READ' -Runner {
        $limits = Get-HrnStorageThresholds
        $info = Get-HrnStorageDriverCacheInfo
        $severity = Get-HrnStorageSeverityByBytes -Bytes ([double]$info.TotalBytes) -WarnBytes $limits.DriverCacheWarnBytes -CritBytes $limits.DriverCacheCritBytes
        $tag = if ($severity -eq 'OK') { 'OK' } else { 'STORAGE_DRIVER_INSTALLER_CACHE_SUSPECT' }
        $lines = @()
        foreach ($item in $info.Items) {
            $lines += ("{0} | {1}" -f $item.Name, (Convert-HrnBytes -Bytes ([double]$item.Bytes)))
        }
        $next = 'İndirilenler ve kurulum dosyalarını gözden geçirin.'
        if ($severity -eq 'OK') {
            $next = 'Belirgin driver cache baskısı yok.'
        }
        $detail = @()
        foreach ($item in $info.Items) {
            $detail += ("Hedef: {0} ({1})" -f (Convert-HrnShortPath -Path $item.Path), (Convert-HrnBytes -Bytes ([double]$item.Bytes)))
            $detail += @((Get-HrnStorageTopEntriesLines -Path $item.Path) | ForEach-Object { "  $_" })
        }
        if ($detail.Count -eq 0) {
            $detail += '- Hedef klasör bulunamadı.'
        }

        $cleanTargets = @($info.Items | ForEach-Object { [string]$_.Path } | Select-Object -Unique)
        $actions = @()
        if (($severity -eq 'WARN' -or $severity -eq 'CRIT') -and $cleanTargets.Count -gt 0) {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SAFE'
                Label = (T 'storage.drivercache_action_safe')
                Handler = {
                    $targetText = ($cleanTargets | ForEach-Object { Convert-HrnShortPath -Path $_ }) -join ', '
                    $ok = Test-HrnYesNo -Prompt ((T 'storage.drivercache_clean_prompt') -f $targetText)
                    if (-not $ok) {
                        return 'STAY'
                    }
                    Invoke-HrnStorageDriverCacheCleanAction -Targets $cleanTargets
                }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = @("Driver cache raporu")
            Summary = @("Toplam tahmini cache: {0}" -f (Convert-HrnBytes -Bytes $info.TotalBytes)) + @($lines | Select-Object -First 2)
            Outcome = @(Format-HrnSeverityOutcome -Severity $severity -Message 'Driver cache raporu hazır.')
            NextSteps = @($next)
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnStorageWindowsOldReportAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_WINDOWSOLD_REPORT' -Risk 'READ' -Runner {
        $limits = Get-HrnStorageThresholds
        $info = Get-HrnStorageWindowsOldInfo
        $severity = 'OK'
        if ($info.Exists) {
            $severity = Get-HrnStorageSeverityByBytes -Bytes ([double]$info.Bytes) -WarnBytes $limits.WindowsOldWarnBytes -CritBytes ($limits.WindowsOldWarnBytes * 3)
        }
        $tag = if ($info.Exists) { 'STORAGE_WINDOWSOLD_PRESENT' } else { 'OK' }
        $outcome = if ($info.Exists) { Format-HrnSeverityOutcome -Severity $severity -Message 'Windows.old klasörü bulundu.' } else { Format-HrnSeverityOutcome -Severity 'OK' -Message 'Windows.old klasörü bulunmadı.' }
        $next = if ($info.Exists) { 'Disk Temizleme ile Windows.old kaldırılabilir.' } else { 'Ek işlem gerekmiyor.' }
        $detail = @("Path: {0}" -f $info.Path, "SizeBytes: {0}" -f [int64]$info.Bytes)
        if ($info.Exists) {
            $detail += @((Get-HrnStorageTopEntriesLines -Path $info.Path) | ForEach-Object { "  $_" })
        }

        $actions = @()
        if ($info.Exists -and $severity -ne 'OK') {
            $actions += [pscustomobject]@{
                Key = 'A'
                Type = 'SHORTCUT'
                Label = (T 'storage.windowsold_action_safe')
                Handler = { Invoke-HrnStorageWindowsOldCleanupShortcutAction }
            }
        }

        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Severity = $severity
            TestSummary = @("Windows.old: {0}" -f $(if ($info.Exists) { 'Var' } else { 'Yok' }))
            Summary = @(
                ("Yol: {0}" -f $info.Path)
                ("Boyut: {0}" -f (Convert-HrnBytes -Bytes $info.Bytes))
            )
            Outcome = @($outcome)
            NextSteps = @($next)
            Detail = $detail
            Actions = $actions
        }
    }
}

function Invoke-HrnStorageXDiagAction {
    Invoke-HrnActionRunner -Module 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionId 'STORAGE_X_DIAG' -Risk 'READ' -Runner {
        $snapshot = Get-HrnStorageSnapshot
        $tag = Resolve-HrnStorageDiagTag -Snapshot $snapshot
        $cFree = if ($snapshot.CDrive) { "{0}%" -f [int]$snapshot.CDrive.FreePercent } else { '-' }
        $downloads = Convert-HrnBytes -Bytes $snapshot.DownloadsBytes
        $updateCache = Convert-HrnBytes -Bytes $snapshot.UpdateCache.TotalBytes
        $driverCache = Convert-HrnBytes -Bytes $snapshot.DriverCache.TotalBytes
        $windowsOld = if ($snapshot.WindowsOld.Exists) { Convert-HrnBytes -Bytes $snapshot.WindowsOld.Bytes } else { 'Yok' }
        [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            TestSummary = @("C: boş=$cFree | Downloads=$downloads | UpdateCache=$updateCache | DriverCache=$driverCache | Windows.old=$windowsOld")
            Summary = @("Storage X_DIAG tek tag üretti: $tag")
            Outcome = @(Format-HrnSeverityOutcome -Severity (Get-HrnResultSeverity -ResultTag $tag -Success $true) -Message (T ("result.{0}.status" -f $tag)))
            NextSteps = @((T ("result.{0}.next" -f $tag)))
            Detail = @(
                ("Downloads: {0}" -f $snapshot.DownloadsPath)
                ("Update cache: {0}" -f $snapshot.UpdateCache.SoftwareDistributionPath)
            )
        }
    } -ShowDiag
}

function Invoke-HrnStorageMenu {
    if (Get-Command -Name Show-HrnScaffoldModuleMenu -ErrorAction SilentlyContinue) {
        Show-HrnScaffoldModuleMenu -ModuleCode 'STORAGE' -ModuleTitleKey 'module.storage.title' -ActionDefinitions (Get-HrnStorageActionDefinitions) -DiagActionId 'STORAGE_X_DIAG' -RecommendedSafeActionId 'STORAGE_TEMP_CLEAN'
    }
}

