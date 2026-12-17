<#
.SYNOPSIS
    Cleanly removes all CodexFirewallGuard Windows Firewall rules, the scheduled task,
    and C:\ProgramData\CodexFirewallGuard. Run as Administrator.
#>
[CmdletBinding()]
param()

$RuleGroup  = 'Codex-TunnelOnly-Guard'
$TaskName   = 'CodexFirewallGuard-Sync'
$InstallDir = 'C:\ProgramData\CodexFirewallGuard'

Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue

if (Test-Path $InstallDir) {
    Remove-Item -Path $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output "CodexFirewallGuard has been completely removed."
