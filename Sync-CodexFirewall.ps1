<#
.SYNOPSIS
    Keeps Windows Firewall outbound block rules synchronized for OpenAI Codex
    so Codex can NEVER connect directly over physical/Iranian internet adapters
    and is forced to communicate only through VPN/tunnel interfaces (e.g. throne-tun).
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$RuleGroup = 'Codex-TunnelOnly-Guard'
$LogDir    = 'C:\ProgramData\CodexFirewallGuard'
$LogFile   = Join-Path $LogDir 'sync.log'

if (-not (Test-Path $LogDir)) {
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
}

function Write-Log {
    param([string]$Message)
    $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    Add-Content -Path $LogFile -Value "[$ts] $Message" -Encoding UTF8
}

function Get-ShortHash {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text.ToLowerInvariant())
        $hash  = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash).Replace('-', '').Substring(0, 12))
    } finally {
        $sha.Dispose()
    }
}

try {
    # 1. Discover direct/physical interfaces to BLOCK (exclude all VPN/TUN/virtual tunnel adapters)
    $tunnelPattern = 'sing-tun|throne-tun|wintun|wireguard|tap-windows|openvpn|tailscale|zerotier|hyper-v|vethernet|loopback|clash|nekoray|v2ray|amnezia|warp|cloudflare'

    $blockedInterfaces = New-Object System.Collections.Generic.List[string]

    $physicalAdapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue
    foreach ($adapter in $physicalAdapters) {
        if ($adapter.Name -notmatch $tunnelPattern -and $adapter.InterfaceDescription -notmatch $tunnelPattern) {
            if (-not $blockedInterfaces.Contains($adapter.Name)) {
                $blockedInterfaces.Add($adapter.Name)
            }
        }
    }

    # Also block Bluetooth Network Connection if present (in case of Bluetooth tethering)
    $btAdapters = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
        $_.InterfaceDescription -match 'Bluetooth Device \(Personal Area Network\)'
    }
    foreach ($bt in $btAdapters) {
        if (-not $blockedInterfaces.Contains($bt.Name)) {
            $blockedInterfaces.Add($bt.Name)
        }
    }

    if ($blockedInterfaces.Count -eq 0) {
        $blockedInterfaces.Add('Wi-Fi')
        $blockedInterfaces.Add('Ethernet')
    }

    $blockedArray = @($blockedInterfaces | Sort-Object -Unique)
    $ifaceSignature = ($blockedArray -join ', ')

    # 2. Discover all Codex executables across MSIX WindowsApps and user profile folders
    $exeSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    # 2a. MSIX package(s) (works both as Admin and as NT AUTHORITY\SYSTEM via -AllUsers)
    $pkgs = Get-AppxPackage -AllUsers -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue
    foreach ($pkg in $pkgs) {
        if ($pkg.InstallLocation -and (Test-Path $pkg.InstallLocation)) {
            Get-ChildItem -Path $pkg.InstallLocation -Filter '*.exe' -Recurse -File -ErrorAction SilentlyContinue |
                ForEach-Object { [void]$exeSet.Add($_.FullName) }
        }
    }

    # Fallback direct scan of WindowsApps in case Get-AppxPackage misses a staged version
    Get-ChildItem -Path 'C:\Program Files\WindowsApps' -Directory -Filter 'OpenAI.Codex_*' -ErrorAction SilentlyContinue |
        ForEach-Object {
            Get-ChildItem -Path $_.FullName -Filter '*.exe' -Recurse -File -ErrorAction SilentlyContinue |
                ForEach-Object { [void]$exeSet.Add($_.FullName) }
        }

    # 2b. Per-user dynamic Codex binaries (LocalAppData\OpenAI\Codex and primary runtime node.exe)
    $userProfiles = Get-ChildItem -Path 'C:\Users' -Directory -ErrorAction SilentlyContinue
    foreach ($profile in $userProfiles) {
        $localCodex = Join-Path $profile.FullName 'AppData\Local\OpenAI\Codex'
        if (Test-Path $localCodex) {
            Get-ChildItem -Path $localCodex -Filter '*.exe' -Recurse -File -ErrorAction SilentlyContinue |
                ForEach-Object { [void]$exeSet.Add($_.FullName) }
        }

        $runtimeNode = Join-Path $profile.FullName '.cache\codex-runtimes\codex-primary-runtime\dependencies\node\bin\node.exe'
        if (Test-Path $runtimeNode) {
            [void]$exeSet.Add($runtimeNode)
        }
    }

    # Build desired map: RuleName -> FullPath
    $desiredRules = @{}
    foreach ($exePath in $exeSet) {
        $hash = Get-ShortHash -Text "$exePath|$ifaceSignature"
        $ruleName = "CodexBlock_$hash"
        $desiredRules[$ruleName] = $exePath
    }

    # 3. Diff against existing rules in our group
    $existingRules = @(Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue)
    $existingByName = @{}
    foreach ($r in $existingRules) {
        $existingByName[$r.Name] = $r
    }

    $removedCount = 0
    foreach ($r in $existingRules) {
        if (-not $desiredRules.ContainsKey($r.Name)) {
            Remove-NetFirewallRule -Name $r.Name -ErrorAction SilentlyContinue
            $removedCount++
        }
    }

    $addedCount = 0
    foreach ($kvp in $desiredRules.GetEnumerator()) {
        $ruleName = $kvp.Key
        $exePath  = $kvp.Value

        if (-not $existingByName.ContainsKey($ruleName)) {
            $exeName = Split-Path -Path $exePath -Leaf
            $parent  = Split-Path -Path (Split-Path -Path $exePath -Parent) -Leaf
            $display = "Codex Block Direct Internet - $exeName ($parent)"
            $desc    = "Blocks $exePath on direct interfaces [$ifaceSignature] so Codex only uses VPN tunnel."

            New-NetFirewallRule `
                -Name $ruleName `
                -DisplayName $display `
                -Description $desc `
                -Group $RuleGroup `
                -Direction Outbound `
                -Action Block `
                -Profile Any `
                -Protocol Any `
                -Program $exePath `
                -InterfaceAlias $blockedArray `
                -Enabled True | Out-Null

            $addedCount++
        }
    }

    if ($addedCount -gt 0 -or $removedCount -gt 0) {
        Write-Log "Synced rules: total=$($desiredRules.Count), added=$addedCount, removed=$removedCount, blockedInterfaces=[$ifaceSignature]"
    }

    # Trim log if it grows beyond 200 KB
    if ((Test-Path $LogFile) -and ((Get-Item $LogFile).Length -gt 204800)) {
        $tail = Get-Content -Path $LogFile -Tail 200
        Set-Content -Path $LogFile -Value $tail -Encoding UTF8
    }
} catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    throw
}
