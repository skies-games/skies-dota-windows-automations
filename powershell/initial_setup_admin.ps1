#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Bot host admin bootstrap: set floger password + Windows auto-logon.

.NOTES
  Run elevated. Auto-logon writes DefaultPassword in Winlogon (plain text) —
  acceptable for these lab bots; use Sysinternals Autologon for LSA secrets
  if you need stronger storage later.
#>

$ErrorActionPreference = "Stop"
$user = "floger"

$pass = Read-Host "Please, enter the desired password for '$user'"
if ([string]::IsNullOrWhiteSpace($pass)) {
	throw "Password cannot be empty."
}

Write-Host "Setting password for $user ..."
net user $user $pass
if ($LASTEXITCODE -ne 0) {
	throw "net user failed (exit $LASTEXITCODE). Does account '$user' exist?"
}

$winlogon = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
Write-Host "Enabling auto-logon for $user ..."
Set-ItemProperty -Path $winlogon -Name "AutoAdminLogon" -Value "1" -Type String
Set-ItemProperty -Path $winlogon -Name "DefaultUserName" -Value $user -Type String
Set-ItemProperty -Path $winlogon -Name "DefaultPassword" -Value $pass -Type String
# Domain-joined → AD domain; workgroup → computer name (Domain=="WORKGROUP" is not a logon domain).
$cs = Get-CimInstance Win32_ComputerSystem
$domainName = if ($cs.PartOfDomain) { $cs.Domain } else { $env:COMPUTERNAME }
Set-ItemProperty -Path $winlogon -Name "DefaultDomainName" -Value $domainName -Type String
# Clear "users must enter password" style leftovers if present.
Remove-ItemProperty -Path $winlogon -Name "AutoLogonCount" -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "Done. Reboot to test auto-logon (no password prompt)."
Write-Host "  shutdown /r /t 0"
