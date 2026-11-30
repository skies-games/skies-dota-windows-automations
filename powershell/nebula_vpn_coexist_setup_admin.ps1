#Requires -RunAsAdministrator
# Register the Nebula/OpenVPN coexist pin task (boot + every -IntervalMin).
param(
	[int]$IntervalMin = 5,
	[string]$TaskName = "NebulaVpnCoexist"
)
$ErrorActionPreference = "Stop"
$Dir = $PSScriptRoot
$Ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$Script = Join-Path $Dir "nebula_vpn_coexist_admin.ps1"
$LogDir = "$env:ProgramData\NebulaVpnCoexist"

if (-not (Test-Path $Script)) { throw "Missing $Script" }
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

$action = New-ScheduledTaskAction -Execute $Ps `
	-Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Script`"" `
	-WorkingDirectory $Dir

$boot = New-ScheduledTaskTrigger -AtStartup
$boot.Delay = "PT1M"
$repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
	-RepetitionInterval (New-TimeSpan -Minutes $IntervalMin)

$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
	-StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)

# SYSTEM: the coexist script needs admin for New-NetRoute and has no user profile.
$prin = New-ScheduledTaskPrincipal -UserId SYSTEM -LogonType ServiceAccount -RunLevel Highest

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $boot, $repeat `
	-Settings $settings -Principal $prin -Force | Out-Null
Write-Host "Registered $TaskName ($Script) every ${IntervalMin}m + at boot"

Start-ScheduledTask $TaskName
Start-Sleep 5
Get-ScheduledTaskInfo $TaskName | Select-Object LastRunTime, LastTaskResult |
	Format-List | Out-String -Width 120
if (Test-Path (Join-Path $LogDir "coexist.log")) {
	Get-Content (Join-Path $LogDir "coexist.log") -Tail 15
}
