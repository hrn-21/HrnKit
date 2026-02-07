Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-HrnPerfActionDefinitions {
    $actions = @(
        [pscustomobject]@{ Id = 'PERF_X_DIAG'; Risk = 'READ'; IsDiag = $true; ResultTag = 'PERF_NORMAL_RESOURCES_BUT_HANGS'; Implemented = $true }
        [pscustomobject]@{ Id = 'PERF_FAST_SUMMARY'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'PERF_CPU_TOP'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'PERF_RAM_PRESSURE'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'PERF_DISK_PRESSURE'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'PERF_STARTUP_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'PERF_EVENT_ERRORS_SHORTCUT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'PERF_RESTART_EXPLORER'; Risk = 'SAFE'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'PERF_UPTIME_INFO'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
    )

    return $actions
}

function Invoke-HrnPerfMenu {
    if (Get-Command -Name Show-HrnScaffoldModuleMenu -ErrorAction SilentlyContinue) {
        Show-HrnScaffoldModuleMenu -ModuleCode 'PERF' -ModuleTitleKey 'module.perf.title' -ActionDefinitions (Get-HrnPerfActionDefinitions) -DiagActionId 'PERF_X_DIAG' -RecommendedSafeActionId 'PERF_RESTART_EXPLORER'
    }
}

