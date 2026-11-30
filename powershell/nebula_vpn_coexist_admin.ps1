#Requires -RunAsAdministrator
# Laptop only: pin Nebula underlay /32s on physical uplink so OpenVPN /1 does not steal them.
param(
	[string]$UplinkAlias = "",
	[string]$Lighthouse = "94.159.114.153",
	[string[]]$ExtraUnderlay = @(),
	[switch]$Prune,
	[string]$LogPath = "$env:ProgramData\NebulaVpnCoexist\coexist.log"
)
$ErrorActionPreference = "Stop"
$StateDir = Split-Path $LogPath
New-Item -ItemType Directory -Force -Path $StateDir -EA SilentlyContinue | Out-Null

function Say($m) {
	$line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m"
	Write-Host $line
	Add-Content $LogPath $line -EA SilentlyContinue
}

function Test-Ipv4([string]$Ip) {
	$Ip -match '^(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)$'
}

function Get-Uplink {
	param([string]$Prefer)
	$routes = @(Get-NetRoute -AddressFamily IPv4 -DestinationPrefix "0.0.0.0/0" -EA SilentlyContinue |
		? { $_.NextHop -ne "0.0.0.0" -and $_.InterfaceAlias -notmatch "tun_|nebula|OpenVPN|TAP|Wintun" })
	if ($Prefer) {
		$hit = $routes | ? InterfaceAlias -eq $Prefer | Select -First 1
		if ($hit) { return $hit }
	}
	$phys = $routes | ? InterfaceAlias -match "^(Ethernet|Wi-Fi|WLAN)" | Sort RouteMetric | Select -First 1
	if ($phys) { return $phys }
	$routes | Sort RouteMetric | Select -First 1
}

function Get-PublicIpv4sFromNebula {
	$found = [System.Collections.Generic.List[string]]::new()
	$rx = [regex]'(?<![\d.])(\d{1,3}(?:\.\d{1,3}){3}):\d+\b'
	$lines = @()
	foreach ($f in @(
			"C:\ProgramData\vpverst\nebula_service_out.log",
			"C:\ProgramData\vpverst\nebula_out.log"
		)) {
		if (Test-Path $f) { $lines += @(Get-Content $f -Tail 2000 -EA SilentlyContinue) }
	}
	# Live view: peer underlays as the lighthouse currently reports them.
	$lines += @(Get-WinEvent -FilterHashtable @{
			LogName = "Application"; StartTime = (Get-Date).AddHours(-2)
		} -EA SilentlyContinue | ? { $_.ProviderName -match "nebula" } | % Message)
	foreach ($line in $lines) {
		if ($line -notmatch "udpAddrs=") { continue }
		foreach ($m in $rx.Matches($line)) {
			$ip = $m.Groups[1].Value
			if (-not (Test-Ipv4 $ip)) { continue }
			if ($ip -match "^(10\.|127\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|0\.)") { continue }
			if (-not $found.Contains($ip)) { $found.Add($ip) }
		}
	}
	@($found)
}

$up = Get-Uplink $UplinkAlias
if (-not $up) { throw "No uplink default route (Ethernet/Wi-Fi)" }
$UplinkAlias = $up.InterfaceAlias
$gw = $up.NextHop

$ips = @(
	@($Lighthouse) + @($ExtraUnderlay) + @(Get-PublicIpv4sFromNebula) |
		% { ("$_").Trim() -replace "/\d+$", "" } |
		? { $_ -and (Test-Ipv4 $_) } |
		Select -Unique
)
if ($ips.Count -eq 0) { throw "No valid underlay IPs to bypass" }

Write-Host "Uplink=$UplinkAlias gw=$gw"
Write-Host "Bypass: $($ips -join ', ')"

# Optional: drop persistent /32s no longer seen in the live window (-Prune).
# Off by default — a peer that's idle (no handshakes) also drops out of the window,
# so pruning on a timer can delete a pin that is still carrying a working session.
if ($Prune) {
	$want = @($ips | % { "$_/32" })
	@(Get-NetRoute -AddressFamily IPv4 -PolicyStore PersistentStore -EA SilentlyContinue |
		? { $_.DestinationPrefix -match "/32$" -and $want -notcontains $_.DestinationPrefix }) |
		% {
			Say "DROP stale $($_.DestinationPrefix) via $($_.NextHop)"
			Remove-NetRoute -DestinationPrefix $_.DestinationPrefix -PolicyStore PersistentStore -Confirm:$false -EA SilentlyContinue
		}
}

foreach ($ip in $ips) {
	$prefix = "$ip/32"
	$existing = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix $prefix -PolicyStore ActiveStore -EA SilentlyContinue |
		? { $_.NextHop -eq $gw -and $_.InterfaceAlias -eq $UplinkAlias -and $_.RouteMetric -le 1 }
	if ($existing) {
		Say "OK   $prefix on $UplinkAlias"
	} else {
		New-NetRoute -DestinationPrefix $prefix -InterfaceAlias $UplinkAlias -NextHop $gw `
			-RouteMetric 1 -PolicyStore ActiveStore -EA SilentlyContinue | Out-Null
		Say "ADD  $prefix via $gw on $UplinkAlias"
	}
	# Persistent copy — only when missing. `route -p add` on an existing /32 makes a
	# duplicate that survives later Remove-NetRoute calls.
	$persist = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix $prefix -PolicyStore PersistentStore -EA SilentlyContinue
	if (-not $persist) {
		New-NetRoute -DestinationPrefix $prefix -NextHop $gw -RouteMetric 1 -PolicyStore PersistentStore -EA SilentlyContinue | Out-Null
	}
	$via = try { (Find-NetRoute -RemoteIPAddress $ip | Select -First 1).InterfaceAlias } catch { "(no route)" }
	Say "  path $ip -> $via"
}

try { Set-NetConnectionProfile -InterfaceAlias "nebula1" -NetworkCategory Private -EA SilentlyContinue } catch {}
Say "Done. Nebula underlay on $UplinkAlias; OpenVPN keeps the rest."
