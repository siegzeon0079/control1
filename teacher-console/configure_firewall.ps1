#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Configures Windows Defender Firewall rules for the Classroom Management Teacher Console.
.DESCRIPTION
    Opens inbound TCP 8000 (WebSocket + Web UI) and inbound/outbound UDP 5353 (mDNS/Bonjour)
    on Private and Domain network profiles. Pass -Remove to delete the rules.
#>
param(
    [switch]$Remove,
    [int]$Port = 8000
)

$ErrorActionPreference = "Stop"

$ruleTcpIn  = "ClassroomConsole TCP $Port (Inbound)"
$ruleMdnsIn = "ClassroomConsole mDNS UDP 5353 (Inbound)"
$ruleMdnsOut = "ClassroomConsole mDNS UDP 5353 (Outbound)"

function Remove-RuleIfExists([string]$Name) {
    netsh advfirewall firewall delete rule name="$Name" | Out-Null
}

if ($Remove) {
    Write-Host "Removing ClassroomConsole firewall rules..." -ForegroundColor Yellow
    Remove-RuleIfExists $ruleTcpIn
    Remove-RuleIfExists $ruleMdnsIn
    Remove-RuleIfExists $ruleMdnsOut
    Write-Host "Firewall rules removed." -ForegroundColor Green
    exit 0
}

Write-Host "Configuring Windows Defender Firewall rules for ClassroomConsole..." -ForegroundColor Cyan

Remove-RuleIfExists $ruleTcpIn
Remove-RuleIfExists $ruleMdnsIn
Remove-RuleIfExists $ruleMdnsOut

netsh advfirewall firewall add rule name="$ruleTcpIn" dir=in action=allow protocol=TCP localport=$Port profile=private,domain | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to add TCP $Port inbound rule." }

netsh advfirewall firewall add rule name="$ruleMdnsIn" dir=in action=allow protocol=UDP localport=5353 profile=private,domain | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to add UDP 5353 inbound rule." }

netsh advfirewall firewall add rule name="$ruleMdnsOut" dir=out action=allow protocol=UDP remoteport=5353 profile=private,domain | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to add UDP 5353 outbound rule." }

Write-Host "Successfully added rules for TCP $Port and mDNS UDP 5353 (Private/Domain profiles)." -ForegroundColor Green
