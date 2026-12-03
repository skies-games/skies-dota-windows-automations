#Requires -RunAsAdministrator
# Install Nebula as a Windows service. Idempotent: installs once, never deletes/re-creates.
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

if (-not (Get-Service $SvcName -EA SilentlyContinue)) {
	$out = & $exePath -service install -config $configPath 2>&1
	if ($LASTEXITCODE -ne 0) {
		throw "nebula -service install failed (exit $LASTEXITCODE):`n$($out -join "`n")"
	}
	Set-Service $SvcName -StartupType Automatic
	sc.exe failure $SvcName reset= 86400 actions= restart/5000/restart/15000/restart/60000 | Out-Null
} else {
	Write-Host "Service $SvcName already installed; leaving it alone"
}

if ((Get-Service $SvcName).Status -ne "Running") { Start-Service $SvcName }
Start-Sleep 3

$svc = Get-CimInstance Win32_Service -Filter "Name='$SvcName'"
Write-Host "service = $($svc.State)  start = $($svc.StartMode)"
Write-Host "path    = $($svc.PathName)"
Get-NetIPAddress -InterfaceAlias nebula1 -AddressFamily IPv4 -EA SilentlyContinue |
	Format-Table IPAddress, PrefixLength -Auto
