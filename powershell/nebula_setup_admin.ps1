#Requires -RunAsAdministrator
# Install/start Nebula Windows service. Idempotent.
# -Force : uninstall + reinstall (use when binary/config path changed or install is wedged)
param([switch]$Force)
$ErrorActionPreference = "Stop"

$nebulaDir = "C:\Users\$env:USERNAME\Desktop\nebula"
$exePath = Join-Path $nebulaDir "nebula.exe"
$configPath = Join-Path $nebulaDir "config.yaml"

function Get-NebulaService {
	# Name is case-insensitive on Windows; try both for CIM filters.
	Get-Service -Name "Nebula", "nebula" -EA SilentlyContinue | Select-Object -First 1
}

function Invoke-Nebula([string[]]$NebulaArgs) {
	$p = Start-Process -FilePath $exePath -ArgumentList $NebulaArgs -WorkingDirectory $nebulaDir `
		-Wait -PassThru -NoNewWindow -RedirectStandardOutput "$env:TEMP\nebula_out.txt" `
		-RedirectStandardError "$env:TEMP\nebula_err.txt"
	$stdout = @(Get-Content "$env:TEMP\nebula_out.txt" -EA SilentlyContinue)
	$stderr = @(Get-Content "$env:TEMP\nebula_err.txt" -EA SilentlyContinue)
	[pscustomobject]@{
		ExitCode = $p.ExitCode
		Out      = @($stdout + $stderr) -join "`n"
	}
}

if (-not (Test-Path $exePath)) { throw "Missing $exePath" }
if (-not (Test-Path $configPath)) { throw "Missing $configPath" }

# Drop console orphans that hold the Wintun/TAP adapter and break service start.
Get-Process nebula -EA SilentlyContinue | Stop-Process -Force -EA SilentlyContinue
Start-Sleep 1

$test = Invoke-Nebula @("-test", "-config", $configPath)
if ($test.ExitCode -ne 0) {
	throw "nebula -test failed (exit $($test.ExitCode)); not installing`n$($test.Out)"
}
Write-Host "config OK"

$svc = Get-NebulaService
if ($Force -and $svc) {
	Write-Host "Force: uninstalling $($svc.Name)"
	$u = Invoke-Nebula @("-service", "uninstall")
	# uninstall may return non-zero if already gone; also try sc delete
	sc.exe delete $($svc.Name) | Out-Null
	Start-Sleep 2
	$svc = Get-NebulaService
}

if (-not $svc) {
	Write-Host "Installing service..."
	$inst = Invoke-Nebula @("-service", "install", "-config", $configPath)
	if ($inst.ExitCode -ne 0) {
		# Already-exists: treat as OK and continue to start.
		if ($inst.Out -match "already exists|exists") {
			Write-Host "Service already registered; continuing"
		} else {
			throw "nebula -service install failed (exit $($inst.ExitCode))`n$($inst.Out)"
		}
	}
	$svc = Get-NebulaService
	if (-not $svc) { throw "Install reported OK but service not found" }
} else {
	Write-Host "Service $($svc.Name) already installed; not reinstalling (pass -Force to rebuild)"
}

$name = $svc.Name
sc.exe config $name start= delayed-auto | Out-Null
sc.exe failure $name reset= 86400 actions= restart/5000/restart/15000/restart/60000 | Out-Null

$svc.Refresh()
if ($svc.Status -ne "Running") {
	Start-Service $name
	Start-Sleep 3
	$svc.Refresh()
}

$cim = Get-CimInstance Win32_Service -Filter "Name='$name'"
$delayed = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$name" -EA SilentlyContinue).DelayedAutostart
Write-Host "service = $($svc.Status)  start = $($cim.StartMode)  delayed=$delayed"
Write-Host "path    = $($cim.PathName)"
Get-NetIPAddress -InterfaceAlias nebula1 -AddressFamily IPv4 -EA SilentlyContinue |
	Format-Table IPAddress, PrefixLength -AutoSize
if (-not (Get-NetIPAddress -InterfaceAlias nebula1 -AddressFamily IPv4 -EA SilentlyContinue)) {
	Write-Warning "nebula1 has no IPv4 yet - check Application log / sc query $name"
}
