<#
.SYNOPSIS
    Installs Sync-CodexFirewall.ps1 to C:\ProgramData\CodexFirewallGuard,
    applies the Windows Firewall rules immediately, and registers an automatic
    SYSTEM Scheduled Task that updates the rules on startup, logon, every 5 minutes,
    and whenever an MSIX/AppX package updates (Event ID 400).
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$InstallDir = 'C:\ProgramData\CodexFirewallGuard'
$SourceSync = Join-Path $PSScriptRoot 'Sync-CodexFirewall.ps1'
$TargetSync = Join-Path $InstallDir 'Sync-CodexFirewall.ps1'
$ResultFile = Join-Path $InstallDir 'install-result.txt'
$TaskName   = 'CodexFirewallGuard-Sync'
$RuleGroup  = 'Codex-TunnelOnly-Guard'

if (-not (Test-Path $InstallDir)) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
}

$logLines = New-Object System.Collections.Generic.List[string]
function Record {
    param([string]$Msg)
    $logLines.Add($Msg)
    Write-Output $Msg
}

try {
    Record "=== Codex Firewall Guard Install Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="

    # 1. Copy sync script to ProgramData
    Copy-Item -Path $SourceSync -Destination $TargetSync -Force
    Record "Copied sync script to: $TargetSync"

    # 2. Run sync immediately
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $TargetSync
    if ($LASTEXITCODE -ne 0) {
        throw "Sync-CodexFirewall.ps1 exited with code $LASTEXITCODE"
    }

    $rules = @(Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue)
    Record "Active Firewall Rules in group '$RuleGroup': $($rules.Count)"

    foreach ($r in ($rules | Sort-Object DisplayName)) {
        $appFilter   = $r | Get-NetFirewallApplicationFilter
        $ifaceFilter = $r | Get-NetFirewallInterfaceFilter
        $ifaces = ($ifaceFilter.InterfaceAlias -join ', ')
        Record "  - $($r.DisplayName) | Program=$($appFilter.Program) | Interfaces=[$ifaces]"
    }

    # 3. Register Scheduled Task via Task Scheduler COM API (supports Event + Startup + Logon + 5-min repetition cleanly)
    $service = New-Object -ComObject 'Schedule.Service'
    $service.Connect()
    $rootFolder = $service.GetFolder('\')

    # Remove existing task if present
    try {
        $rootFolder.DeleteTask($TaskName, 0)
        Record "Replaced existing scheduled task: $TaskName"
    } catch {
        # Task did not exist yet
    }

    $taskDef = $service.NewTask(0)
    $taskDef.RegistrationInfo.Description = 'Automatically updates Windows Firewall outbound block rules for OpenAI Codex whenever it updates, forcing all Codex traffic through VPN tunnel.'
    $taskDef.RegistrationInfo.Author = 'CodexFirewallGuard'

    # Principal: NT AUTHORITY\SYSTEM with Highest privileges
    $taskDef.Principal.UserId   = 'NT AUTHORITY\SYSTEM'
    $taskDef.Principal.LogonType = 5  # TASK_LOGON_SERVICE_ACCOUNT
    $taskDef.Principal.RunLevel  = 1  # TASK_RUNLEVEL_HIGHEST

    # Settings
    $taskDef.Settings.Enabled                    = $true
    $taskDef.Settings.Hidden                     = $true
    $taskDef.Settings.DisallowStartIfOnBatteries = $false
    $taskDef.Settings.StopIfGoingOnBatteries     = $false
    $taskDef.Settings.StartWhenAvailable         = $true
    $taskDef.Settings.ExecutionTimeLimit         = 'PT5M'
    $taskDef.Settings.MultipleInstances          = 2  # TASK_INSTANCES_IGNORE_NEW

    # Trigger 1: At Startup (with 30s delay) + Repeat every 5 minutes indefinitely
    $bootTrigger = $taskDef.Triggers.Create(8)  # TASK_TRIGGER_BOOT
    $bootTrigger.Delay = 'PT30S'
    $bootTrigger.Repetition.Interval = 'PT5M'
    $bootTrigger.Repetition.StopAtDurationEnd = $false
    $bootTrigger.Enabled = $true

    # Trigger 2: At Logon (any user)
    $logonTrigger = $taskDef.Triggers.Create(9)  # TASK_TRIGGER_LOGON
    $logonTrigger.Delay = 'PT10S'
    $logonTrigger.Enabled = $true

    # Trigger 3: Time trigger starting now + Repeat every 5 minutes indefinitely (so it works immediately without reboot)
    $timeTrigger = $taskDef.Triggers.Create(1)  # TASK_TRIGGER_TIME
    $timeTrigger.StartBoundary = (Get-Date).AddMinutes(1).ToString('yyyy-MM-ddTHH:mm:ss')
    $timeTrigger.Repetition.Interval = 'PT5M'
    $timeTrigger.Repetition.StopAtDurationEnd = $false
    $timeTrigger.Enabled = $true

    # Trigger 4: Event trigger on AppX package deployment (Event ID 400 = package installed/updated)
    $eventTrigger = $taskDef.Triggers.Create(0)  # TASK_TRIGGER_EVENT
    $eventTrigger.Subscription = @"
<QueryList>
  <Query Id="0" Path="Microsoft-Windows-AppXDeploymentServer/Operational">
    <Select Path="Microsoft-Windows-AppXDeploymentServer/Operational">*[System[(EventID=400)]]</Select>
  </Query>
</QueryList>
"@
    $eventTrigger.Delay = 'PT5S'
    $eventTrigger.Enabled = $true

    # Action: Run Sync-CodexFirewall.ps1 silently
    $action = $taskDef.Actions.Create(0)  # TASK_ACTION_EXEC
    $action.Path = 'powershell.exe'
    $action.Arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$TargetSync`""

    # Register task (6 = TASK_CREATE_OR_UPDATE, 5 = TASK_LOGON_SERVICE_ACCOUNT)
    $rootFolder.RegisterTaskDefinition($TaskName, $taskDef, 6, 'NT AUTHORITY\SYSTEM', $null, 5) | Out-Null
    Record "Registered Scheduled Task: \$TaskName (SYSTEM, Highest, Startup + Logon + Every 5m + AppX Event 400)"

    Record "STATUS: SUCCESS"
} catch {
    Record "STATUS: FAILED"
    Record "ERROR: $($_.Exception.Message)"
    Record $_.ScriptStackTrace
} finally {
    Set-Content -Path $ResultFile -Value $logLines -Encoding UTF8
}
