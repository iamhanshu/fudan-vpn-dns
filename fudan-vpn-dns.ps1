param([ValidateSet('install','uninstall','watch')][string]$Action='install')
$ErrorActionPreference='Stop'
$Label='fudan-vpn-dns'
$Tag='managed by com.iamhanshu.fudan-vpn-dns'
$Base=Join-Path $env:ProgramData $Label
$Dest=Join-Path $Base 'fudan-vpn-dns.ps1'
$Servers=@('202.120.224.6','202.120.224.26')
$Namespace=@('fudan.edu.cn','.fudan.edu.cn')
function OwnRules { Get-DnsClientNrptRule | Where-Object { $_.Comment -eq $Tag } }
function ClearRules { $r=@(OwnRules); if($r.Count){ $r | ForEach-Object { Remove-DnsClientNrptRule -Name $_.Name -Force }; Clear-DnsClientCache } }
function Watch {
 $active=$false
 try {
  $route=Find-NetRoute -RemoteIPAddress $Servers[0] | Where-Object { $_.PSObject.Properties['DestinationPrefix'] } | Select-Object -First 1
  if($route){ $active= [bool](Get-NetIPAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '10.230.*' }) }
 } catch { return }
 if(!$active){ ClearRules; return }
 $own=@(OwnRules)
 if($own.Count){ return }
 $conflict=Get-DnsClientNrptRule | Where-Object { @($_.Namespace | Where-Object { $_ -in $Namespace }).Count -gt 0 }
 if($conflict){ return }
 Add-DnsClientNrptRule -Namespace $Namespace -NameServers $Servers -Comment $Tag -DisplayName 'Fudan VPN DNS' | Out-Null
 Clear-DnsClientCache
}
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if(!$admin){ throw 'Run PowerShell as Administrator.' }
if($Action -eq 'watch'){
 while($true){ try { Watch } catch { Write-Warning $_ }; Start-Sleep -Seconds 5 }
}
if(Get-ScheduledTask -TaskName $Label -ErrorAction SilentlyContinue){ Stop-ScheduledTask -TaskName $Label -ErrorAction SilentlyContinue; Unregister-ScheduledTask -TaskName $Label -Confirm:$false }
if($Action -eq 'uninstall'){
 ClearRules
 if(Test-Path $Dest){ Remove-Item -LiteralPath $Dest -Force }
 if((Test-Path $Base) -and !(Get-ChildItem -LiteralPath $Base -Force)){ Remove-Item -LiteralPath $Base }
 Write-Host 'Uninstalled.'; exit
}
if(!(Test-Path $Base)){ New-Item -ItemType Directory -Path $Base | Out-Null }
if((Get-Item -LiteralPath $Base).Attributes -band [IO.FileAttributes]::ReparsePoint){ throw 'Unsafe installation directory.' }
& icacls.exe $Base /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
if($LASTEXITCODE -ne 0){ throw 'Failed to secure installation directory.' }
if($PSCommandPath -ne $Dest){ if(Test-Path $Dest){ Remove-Item -LiteralPath $Dest -Force }; Copy-Item -LiteralPath $PSCommandPath -Destination $Dest -Force }
$exe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$taskAction=New-ScheduledTaskAction -Execute $exe -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$Dest+'" watch')
$trigger=New-ScheduledTaskTrigger -AtStartup
$principal=New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName $Label -Action $taskAction -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName $Label
Write-Host 'Installed.'
