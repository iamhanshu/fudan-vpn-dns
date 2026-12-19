param([ValidateSet('install','uninstall','watch')][string]$Action='install')
$ErrorActionPreference='Stop'
$Label='fudan-vpn-dns'
$Tag='managed by com.iamhanshu.fudan-vpn-dns'
$ProgramFiles=[Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
$Base=Join-Path $ProgramFiles $Label
$Dest=Join-Path $Base 'fudan-vpn-dns.ps1'
$Servers=@('202.120.224.6','202.120.224.26')
$Namespace=@('fudan.edu.cn','.fudan.edu.cn')
$AdminSid=[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$SystemSid=[Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$Trusted=@($AdminSid.Value,$SystemSid.Value)
$script:RouteKey=''
$script:ProbeAt=[datetime]::MinValue
$script:ProbeOK=$false
function OwnRules { Get-DnsClientNrptRule | Where-Object { $_.Comment -eq $Tag } }
function ClearRules {
 $r=@(OwnRules)
 if($r.Count){ $r | ForEach-Object { Remove-DnsClientNrptRule -Name $_.Name -Force }; Clear-DnsClientCache }
}
function SameSet($a,$b){ (($a | Sort-Object -Unique) -join '|') -eq (($b | Sort-Object -Unique) -join '|') }
function RouteInfo([string]$Server){
 $r=Find-NetRoute -RemoteIPAddress $Server | Where-Object { $_.PSObject.Properties['DestinationPrefix'] } | Select-Object -First 1
 if(!$r){ return }
 $i=[int]$r.InterfaceIndex
 $a=Get-NetAdapter -InterfaceIndex $i -IncludeHidden -ErrorAction SilentlyContinue | Select-Object -First 1
 $n=Get-NetIPInterface -InterfaceIndex $i -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
 if(!$n -or $n.ConnectionState -ne 'Connected'){ return }
 $type=if($a){ [int]$a.InterfaceType }else{ 0 }
 $description=if($a){ "$($a.Name) $($a.InterfaceDescription)" }else{ "$($n.InterfaceAlias)" }
 $tunnel=($type -in @(23,131)) -or (($description -match 'Sangfor|EasyConnect|aTrust|VPN|Tunnel|TAP|TUN|WireGuard|Wintun') -and (!$a -or !$a.HardwareInterface))
 if(!$tunnel){ return }
 $ips=@(Get-NetIPAddress -InterfaceIndex $i -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.AddressState -in @('Preferred','Deprecated') } | Select-Object -ExpandProperty IPAddress | Sort-Object)
 if(!$ips.Count){ return }
 [pscustomobject]@{ Index=$i; Key=($i.ToString()+'|'+$r.NextHop+'|'+($ips -join ',')) }
}
function Probe {
 foreach($s in $Servers){
  try {
   $answer=@(Resolve-DnsName -Name 'icourse.fudan.edu.cn.' -Server $s -Type A -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop | Where-Object { $_.Type -eq 'A' -and $_.IPAddress })
   if($answer.Count){ return $true }
  } catch {}
 }
 return $false
}
function Watch {
 try { $a=RouteInfo $Servers[0]; $b=RouteInfo $Servers[1] } catch { $a=$null; $b=$null }
 if(!$a -or !$b -or $a.Index -ne $b.Index){ $script:RouteKey=''; $script:ProbeOK=$false; ClearRules; return }
 $key=$a.Key+';'+$b.Key
 $now=[datetime]::UtcNow
 $age=($now-$script:ProbeAt).TotalSeconds
 if($key -ne $script:RouteKey -or $age -lt 0 -or $age -ge 60 -or (!$script:ProbeOK -and $age -ge 10)){
  $script:ProbeOK=Probe; $script:ProbeAt=[datetime]::UtcNow; $script:RouteKey=$key
 }
 if(!$script:ProbeOK){ ClearRules; return }
 $all=@(Get-DnsClientNrptRule)
 $own=@($all | Where-Object { $_.Comment -eq $Tag })
 $conflict=@($all | Where-Object { $_.Comment -ne $Tag -and @($_.Namespace | Where-Object { $_ -eq 'fudan.edu.cn' -or $_ -eq '.fudan.edu.cn' -or $_ -like '*.fudan.edu.cn' }).Count -gt 0 })
 if($conflict.Count){ ClearRules; return }
 if($own.Count -eq 1 -and (SameSet $own[0].Namespace $Namespace) -and (SameSet $own[0].NameServers $Servers)){ return }
 if($own.Count){ ClearRules }
 Add-DnsClientNrptRule -Namespace $Namespace -NameServers $Servers -Comment $Tag -DisplayName 'Fudan VPN DNS' | Out-Null
 Clear-DnsClientCache
}
function SecureDirectory {
 if(!(Test-Path -LiteralPath $Base)){
  $acl=[Security.AccessControl.DirectorySecurity]::new()
  $acl.SetOwner($AdminSid)
  $acl.SetAccessRuleProtection($true,$false)
  foreach($sid in @($AdminSid,$SystemSid)){
   $rule=[Security.AccessControl.FileSystemAccessRule]::new($sid,[Security.AccessControl.FileSystemRights]::FullControl,([Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit),[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow)
   $acl.AddAccessRule($rule)
  }
  [IO.Directory]::CreateDirectory($Base,$acl) | Out-Null
 }
 $item=Get-Item -LiteralPath $Base -Force
 if(!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){ throw 'Unsafe installation directory.' }
 $acl=Get-Acl -LiteralPath $Base
 if(($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $Trusted) -or !$acl.AreAccessRulesProtected){ throw 'Unsafe installation directory permissions.' }
 $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
 foreach($rule in $rules){ if($rule.IdentityReference.Value -notin $Trusted -or $rule.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow){ throw 'Unexpected installation directory ACL.' } }
 foreach($sid in $Trusted){
  if(!@($rules | Where-Object { $_.IdentityReference.Value -eq $sid -and ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::FullControl) -eq [Security.AccessControl.FileSystemRights]::FullControl -and ($_.InheritanceFlags -band [Security.AccessControl.InheritanceFlags]::ObjectInherit) -and !($_.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) }).Count){ throw 'Missing required installation directory ACL.' }
 }
}
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if(!$admin){ throw 'Run Windows PowerShell as Administrator.' }
if($Action -eq 'watch'){
 while($true){ try { Watch } catch { Write-Warning $_; try { ClearRules } catch { Write-Warning $_ } }; Start-Sleep -Seconds 5 }
}
if($Action -eq 'install'){
 SecureDirectory
 $bytes=[IO.File]::ReadAllBytes($PSCommandPath)
}
if(Get-ScheduledTask -TaskName $Label -ErrorAction SilentlyContinue){
 Stop-ScheduledTask -TaskName $Label -ErrorAction SilentlyContinue
 Unregister-ScheduledTask -TaskName $Label -Confirm:$false
}
if($Action -eq 'uninstall'){
 ClearRules
 if(Test-Path -LiteralPath $Base){
  SecureDirectory
  if(Test-Path -LiteralPath $Dest){ Remove-Item -LiteralPath $Dest -Force }
  if(!(Get-ChildItem -LiteralPath $Base -Force)){ Remove-Item -LiteralPath $Base }
 }
 Write-Host 'Uninstalled.'; exit
}
$tmp=Join-Path $Base ([guid]::NewGuid().ToString()+'.tmp')
try {
 [IO.File]::WriteAllBytes($tmp,$bytes)
 if(Test-Path -LiteralPath $Dest){ Remove-Item -LiteralPath $Dest -Force }
 Move-Item -LiteralPath $tmp -Destination $Dest
} finally { if(Test-Path -LiteralPath $tmp){ Remove-Item -LiteralPath $tmp -Force } }
$exe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$taskAction=New-ScheduledTaskAction -Execute $exe -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$Dest+'" watch')
$trigger=New-ScheduledTaskTrigger -AtStartup
$principal=New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName $Label -Action $taskAction -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName $Label
Write-Host 'Installed.'
