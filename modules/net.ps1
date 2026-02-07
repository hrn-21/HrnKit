Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-HrnNetActionDefinitions {
    $actions = @(
        [pscustomobject]@{ Id = 'NET_PING_PACK'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'NET_X_DIAG'; Risk = 'READ'; IsDiag = $true; ResultTag = 'NET_OK_BUT_WEB_FAIL'; Implemented = $true }
        [pscustomobject]@{ Id = 'NET_IPCONFIG_ALL'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'NET_RENEW_IP'; Risk = 'SAFE'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'NET_FLUSH_DNS'; Risk = 'SAFE'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'NET_NSLOOKUP'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'NET_TRACERT'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'NET_PROXY_CHECK'; Risk = 'READ'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'NET_PROXY_SET_DIRECT'; Risk = 'SAFE'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
        [pscustomobject]@{ Id = 'NET_STACK_RESET'; Risk = 'RISK'; IsDiag = $false; ResultTag = 'OK'; Implemented = $true }
    )

    return $actions
}

function Test-HrnIcmpQuiet {
    param(
        [Parameter(Mandatory = $true)][string]$Target,
        [int]$TimeoutSeconds = 2
    )

    try {
        # Windows PowerShell 5.1 uyumu için -TimeoutSeconds kullanılmıyor.
        $result = Test-Connection -ComputerName $Target -Count 1 -Quiet -ErrorAction Stop
        if ($result -is [System.Array]) {
            if (($result | Where-Object { $_ -eq $true } | Select-Object -First 1)) {
                return $true
            }
        } elseif ([bool]$result) {
            return $true
        }
    } catch {
    }

    try {
        $ping = New-Object System.Net.NetworkInformation.Ping
        $reply = $ping.Send($Target, [int]($TimeoutSeconds * 1000))
        if ($reply -and $reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
            return $true
        }
    } catch {
    }

    return $false
}

function Test-HrnDnsResolution {
    param([Parameter(Mandatory = $true)][string]$Name)

    try {
        Resolve-DnsName -Name $Name -Type A -ErrorAction Stop | Out-Null
        return $true
    } catch {
        try {
            $output = nslookup $Name 2>$null
            if ($output -match 'Address') {
                return $true
            }
        } catch {
        }
        return $false
    }
}

function Get-HrnProxyState {
    $state = [ordered]@{
        Enabled = $false
        Source = 'None'
        Server = $null
    }

    try {
        $winhttp = netsh winhttp show proxy 2>$null
        if ($winhttp -and ($winhttp -notmatch 'Direct access')) {
            $state.Enabled = $true
            $state.Source = 'WinHTTP'
            $proxyLine = ($winhttp | Select-String -Pattern 'Proxy Server' -SimpleMatch | Select-Object -First 1).Line
            if ($proxyLine) {
                $state.Server = $proxyLine.Trim()
            }
        }
    } catch {
    }

    try {
        $ie = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        if ($ie -and $ie.ProxyEnable -eq 1) {
            $state.Enabled = $true
            $state.Source = 'IE'
            $state.Server = $ie.ProxyServer
        }
    } catch {
    }

    return $state
}

function Get-HrnNetState {
    param(
        [string]$Domain = 'www.cloudflare.com',
        [scriptblock]$ProgressCallback
    )

    $state = [ordered]@{
        Domain = $Domain
        HasAdapter = $false
        HasIPv4 = $false
        InterfaceIndex = $null
        IpAddress = $null
        Gateway = $null
        GatewayIfAlias = $null
        GatewayMetric = $null
        DnsServers = @()
        PingGateway = $false
        PingPublic = $false
        DnsResolved = $false
        DomainPing = $false
        ProxyEnabled = $false
        ProxySource = 'None'
        ProxyServer = $null
        RawOutputs = @()
        Error = $null
    }

    try {
        if ($ProgressCallback) {
            & $ProgressCallback 0 'start'
        }

        $configs = Get-NetIPConfiguration -ErrorAction Stop
        $active = $configs | Where-Object { $_.NetAdapter -and $_.NetAdapter.Status -eq 'Up' }
        if (-not $active) {
            if ($ProgressCallback) {
                & $ProgressCallback 100 'done'
            }
            return $state
        }

        $state.HasAdapter = $true
        $withIpv4 = @($active | Where-Object { $_.IPv4Address -and $_.IPv4Address.IPAddress })
        $withGateway = @($active | Where-Object { $_.IPv4DefaultGateway -and $_.IPv4DefaultGateway.NextHop })
        $nic = $null
        $gatewayMetric = $null

        if ($withGateway.Count -gt 0) {
            $scored = foreach ($cfg in $withGateway) {
                $metric = 2147483647
                try {
                    $ifMetric = Get-NetIPInterface -InterfaceIndex $cfg.InterfaceIndex -AddressFamily IPv4 -ErrorAction Stop | Select-Object -First 1
                    if ($ifMetric -and $ifMetric.InterfaceMetric -ne $null) {
                        $metric = [int]$ifMetric.InterfaceMetric
                    }
                } catch {
                }
                [pscustomobject]@{
                    Config = $cfg
                    Metric = $metric
                }
            }
            $best = $scored | Sort-Object Metric, @{ Expression = { $_.Config.InterfaceAlias } } | Select-Object -First 1
            if ($best) {
                $nic = $best.Config
                $gatewayMetric = $best.Metric
            }
        }

        if (-not $nic) {
            if ($withIpv4.Count -gt 0) {
                $nic = $withIpv4 | Select-Object -First 1
            } else {
                $nic = $active | Select-Object -First 1
            }
        }

        if ($nic.IPv4Address -and $nic.IPv4Address.IPAddress) {
            $state.HasIPv4 = $true
            $state.IpAddress = $nic.IPv4Address.IPAddress
        }
        if ($nic.InterfaceIndex) {
            $state.InterfaceIndex = [int]$nic.InterfaceIndex
        }
        if ($nic.DnsServer -and $nic.DnsServer.ServerAddresses) {
            $state.DnsServers = @($nic.DnsServer.ServerAddresses | ForEach-Object { [string]$_ })
        }

        if ($nic.IPv4DefaultGateway -and $nic.IPv4DefaultGateway.NextHop) {
            $state.Gateway = $nic.IPv4DefaultGateway.NextHop
            $state.GatewayIfAlias = $nic.InterfaceAlias
            if ($gatewayMetric -eq $null) {
                try {
                    $ifMetric = Get-NetIPInterface -InterfaceIndex $nic.InterfaceIndex -AddressFamily IPv4 -ErrorAction Stop | Select-Object -First 1
                    if ($ifMetric -and $ifMetric.InterfaceMetric -ne $null) {
                        $gatewayMetric = [int]$ifMetric.InterfaceMetric
                    }
                } catch {
                }
            }
            $state.GatewayMetric = $gatewayMetric
        }

        if ($state.Gateway) {
            $state.PingGateway = Test-HrnIcmpQuiet -Target $state.Gateway
            $state.RawOutputs += ("icmp {0} => {1}" -f $state.Gateway, $(if ($state.PingGateway) { 'OK' } else { 'FAIL' }))
        }
        if ($ProgressCallback) {
            & $ProgressCallback 33 'gateway'
        }

        $state.PingPublic = Test-HrnIcmpQuiet -Target '1.1.1.1'
        $state.RawOutputs += ("icmp 1.1.1.1 => {0}" -f $(if ($state.PingPublic) { 'OK' } else { 'FAIL' }))
        if ($ProgressCallback) {
            & $ProgressCallback 66 'public'
        }
        $state.DnsResolved = Test-HrnDnsResolution -Name $Domain
        $state.RawOutputs += ("dns {0} => {1}" -f $Domain, $(if ($state.DnsResolved) { 'OK' } else { 'FAIL' }))
        $state.DomainPing = Test-HrnIcmpQuiet -Target $Domain
        $state.RawOutputs += ("icmp {0} => {1}" -f $Domain, $(if ($state.DomainPing) { 'OK' } else { 'FAIL' }))

        $proxy = Get-HrnProxyState
        $state.ProxyEnabled = [bool]$proxy.Enabled
        $state.ProxySource = $proxy.Source
        $state.ProxyServer = $proxy.Server
        if ($ProgressCallback) {
            & $ProgressCallback 100 'done'
        }
    } catch {
        $state.Error = $_.Exception.Message
        if ($ProgressCallback) {
            & $ProgressCallback 100 'done'
        }
    }

    return $state
}

function Resolve-HrnNetDiagTag {
    param([Parameter(Mandatory = $true)]$State)

    if (-not $State.HasAdapter) {
        return 'NET_NO_ACTIVE_ADAPTER'
    }
    if (-not $State.HasIPv4) {
        return 'NET_DHCP_NO_IP'
    }
    if (-not $State.Gateway) {
        return 'NET_LOCAL_LINK_FAIL'
    }
    if (-not $State.PingGateway) {
        return 'NET_LOCAL_LINK_FAIL'
    }
    if (-not $State.PingPublic) {
        return 'NET_WAN_OR_ISP_FAIL'
    }
    if (-not $State.DnsResolved) {
        return 'NET_DNS_FAIL'
    }
    if ($State.ProxyEnabled -and -not $State.DomainPing) {
        return 'NET_PROXY_SUSPECT'
    }
    if (-not $State.DomainPing) {
        return 'NET_CAPTIVE_PORTAL_SUSPECT'
    }

    return 'NET_OK_BUT_WEB_FAIL'
}

function Resolve-HrnNetPingPackTag {
    param([Parameter(Mandatory = $true)]$State)

    if (-not $State.HasAdapter) {
        return 'NET_NO_ACTIVE_ADAPTER'
    }
    if (-not $State.HasIPv4) {
        return 'NET_DHCP_NO_IP'
    }

    # Domain reachability for ping-pack uses DNS success as primary signal.
    $domainOk = [bool]$State.DnsResolved
    if (-not $domainOk -and $State.DomainPing) {
        $domainOk = $true
    }

    if ($State.PingPublic -and $domainOk) {
        return 'OK'
    }

    # Bazı ağlarda 1.1.1.1 ICMP engellenebilir; domain ping başarılıysa yanlış alarm üretme.
    if ((-not $State.PingPublic) -and $State.DomainPing) {
        return 'OK'
    }

    if (-not $State.PingPublic) {
        if (-not $State.PingGateway) {
            return 'NET_LOCAL_LINK_FAIL'
        }
        return 'NET_WAN_OR_ISP_FAIL'
    }

    if (-not $domainOk) {
        return 'NET_DNS_FAIL'
    }

    return 'OK'
}

function Get-HrnNetRecommendedSafeAction {
    param([Parameter(Mandatory = $true)][string]$ResultTag)

    if ($ResultTag -eq 'NET_DHCP_NO_IP' -or $ResultTag -eq 'NET_LOCAL_LINK_FAIL') {
        return 'NET_RENEW_IP'
    }
    if ($ResultTag -eq 'NET_DNS_FAIL') {
        return 'NET_FLUSH_DNS'
    }
    if ($ResultTag -eq 'NET_PROXY_SUSPECT') {
        return 'NET_PROXY_SET_DIRECT'
    }

    return $null
}

function Invoke-HrnNetFlushDns {
    try {
        $output = ipconfig /flushdns 2>&1 | Out-String
        return [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Detail = $output.Trim()
        }
    } catch {
        return [pscustomobject]@{
            Success = $false
            ResultTag = 'NET_DNS_FAIL'
            Detail = $_.Exception.Message
        }
    }
}

function Invoke-HrnNetNslookup {
    param([string]$Domain = 'www.cloudflare.com')

    try {
        $output = nslookup $Domain 2>&1
        $joined = ($output | Out-String).Trim()
        $hasError = $joined -match '(timed out|can''t find|Non-existent domain|NXDOMAIN)'
        $resultTag = if ($hasError) { 'NET_DNS_FAIL' } else { 'OK' }
        return [pscustomobject]@{
            Success = -not $hasError
            ResultTag = $resultTag
            Detail = $joined
        }
    } catch {
        return [pscustomobject]@{
            Success = $false
            ResultTag = 'NET_DNS_FAIL'
            Detail = $_.Exception.Message
        }
    }
}

function Invoke-HrnNetTracert {
    param(
        [string]$Target = '1.1.1.1',
        [int]$MaxHops = 12
    )

    try {
        $output = tracert -d -h $MaxHops $Target 2>&1 | Out-String
        $joined = $output.Trim()
        $hasError = $joined -match '(Unable to resolve|could not find host|Destination host unreachable|General failure|timed out)'
        $resultTag = if ($hasError) { 'NET_WAN_OR_ISP_FAIL' } else { 'OK' }
        return [pscustomobject]@{
            Success = -not $hasError
            ResultTag = $resultTag
            Detail = $joined
        }
    } catch {
        return [pscustomobject]@{
            Success = $false
            ResultTag = 'NET_WAN_OR_ISP_FAIL'
            Detail = $_.Exception.Message
        }
    }
}

function Invoke-HrnNetProxyCheck {
    try {
        $proxy = Get-HrnProxyState
        $tag = if ($proxy.Enabled) { 'NET_PROXY_SUSPECT' } else { 'OK' }
        $detail = if ($proxy.Enabled) {
            "Enabled ({0}) {1}" -f $proxy.Source, $proxy.Server
        } else {
            'Direct'
        }

        return [pscustomobject]@{
            Success = $true
            ResultTag = $tag
            Detail = $detail
        }
    } catch {
        return [pscustomobject]@{
            Success = $false
            ResultTag = 'NET_PROXY_SUSPECT'
            Detail = $_.Exception.Message
        }
    }
}

function Invoke-HrnNetProxySetDirect {
    $details = @()
    $success = $true

    try {
        $path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
        Set-ItemProperty -Path $path -Name ProxyEnable -Value 0 -ErrorAction Stop
        Remove-ItemProperty -Path $path -Name ProxyServer -ErrorAction SilentlyContinue
        $details += 'IE proxy disabled'
    } catch {
        $success = $false
        $details += "IE: $($_.Exception.Message)"
    }

    try {
        $null = netsh winhttp reset proxy 2>&1
        $details += 'WinHTTP direct'
    } catch {
        $success = $false
        $details += "WinHTTP: $($_.Exception.Message)"
    }

    return [pscustomobject]@{
        Success = $success
        ResultTag = $(if ($success) { 'OK' } else { 'NET_PROXY_SUSPECT' })
        Detail = ($details -join ' | ')
    }
}

function Invoke-HrnNetStackReset {
    $details = @()

    try {
        $winsock = netsh winsock reset 2>&1 | Out-String
        $details += $winsock.Trim()
        $ipReset = netsh int ip reset 2>&1 | Out-String
        $details += $ipReset.Trim()

        return [pscustomobject]@{
            Success = $true
            ResultTag = 'OK'
            Detail = ($details -join ' | ')
        }
    } catch {
        return [pscustomobject]@{
            Success = $false
            ResultTag = 'NET_LOCAL_LINK_FAIL'
            Detail = $_.Exception.Message
        }
    }
}

