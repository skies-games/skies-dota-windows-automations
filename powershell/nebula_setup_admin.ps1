#Requires -RunAsAdministrator
# Install Nebula as a real Windows service (replaces the old scheduled task).
$ErrorActionPreference = "Stop"
$nebulaDir = "C:\Users\$env:username\Desktop\nebula"
$exePath = Join-Path $nebulaDir "nebula.exe"
$configPath = Join-Path $nebulaDir "config.yaml"
$SvcName = "Nebula"

if (-not (Test-Path $exePath)) { throw "Missing $exePath" }
if (-not (Test-Path $configPath)) { throw "Missing $configPath" }

# Fail fast on a bad config rather than installing a service that crash-loops.
& $exePath -test -config $configPath
if ($LASTEXITCODE -ne 0) { throw "nebula -test failed (exit $LASTEXITCODE); not installing" }

# Drop the old scheduled-task approach if present (two managers fight over one socket).
foreach ($t in "Nebula", "StartNebulaDelayed") {
	$task = Get-ScheduledTask -TaskName $t -EA SilentlyContinue
	if ($task) {
		Stop-ScheduledTask -TaskName $t -EA SilentlyContinue
		Unregister-ScheduledTask -TaskName $t -Confirm:$false
		Write-Host "Removed scheduled task $t"
	}
}

Get-Service $SvcName -EA SilentlyContinue | ForEach-Object {
	Write-Host "Reinstalling existing service $SvcName"
	Stop-Service $SvcName -Force -EA SilentlyContinue
	& $exePath -service uninstall | Out-Null
	Start-Sleep 2
}

& $exePath -service install -config "`"$configPath`""
if ($LASTEXITCODE -ne 0) { throw "nebula -service install failed (exit $LASTEXITCODE)" }

Set-Service $SvcName -StartupType Automatic

# Restart on crash instead of dying silently.
sc.exe failure $SvcName reset= 86400 actions= restart/5000/restart/15000/restart/60000 | Out-Null

Start-Service $SvcName
Start-Sleep 5

$svc = Get-CimInstance Win32_Service -Filter "Name='$SvcName'"
Write-Host "service = $($svc.State)  start = $($svc.StartMode)"
Write-Host "path    = $($svc.PathName)"
Get-NetIPAddress -InterfaceAlias nebula1 -AddressFamily IPv4 -EA SilentlyContinue |
	Format-Table IPAddress, PrefixLength -Auto
