<#
.SYNOPSIS
  Read-only audit of the automatable controls in the VMware vSphere Security Configuration Guide 7. Makes NO changes: it only reads settings and writes a CSV.
.DESCRIPTION
  Covers ESXi advanced settings, ESXi services, lockdown mode, standard-switch security policy,
  VIB acceptance level, VM advanced settings and VM hardware / Tools versions.
  Controls that need documents, firmware checks or the VAMI are reported as "Manual".
  Run after: Connect-VIServer <vcenter>
.NOTES
  (c) 2026 Ioannis Alexander Konstas. MIT License. Test in a lab first. Not affiliated with VMware or Broadcom.
#>
[CmdletBinding()]
param([string]$OutFile = ".\scg7-audit-$(Get-Date -Format yyyyMMdd-HHmm).csv")

$results = New-Object System.Collections.Generic.List[object]
function Add-Result($Id, $Object, $Setting, $Expected, $Actual, $Result) {
  $results.Add([pscustomobject]@{ GuidelineId = $Id; Object = $Object; Setting = $Setting
                                   Expected = $Expected; Actual = "$Actual"; Result = $Result })
}

# ---- ESXi advanced settings with a fixed desired value (from the guide)
$esxiAdv = @(
  @{Id='esxi-7.account-auto-unlock-time';   Name='Security.AccountUnlockTime';            Want='900'}
  @{Id='esxi-7.account-lockout';            Name='Security.AccountLockFailures';          Want='3'}
  @{Id='esxi-7.account-password-history';   Name='Security.PasswordHistory';              Want='5'}
  @{Id='esxi-7.dcui-timeout';               Name='UserVars.DcuiTimeOut';                  Want='600'}
  @{Id='esxi-7.disable-mob';                Name='Config.HostAgent.plugins.solo.enableMob'; Want='False'}
  @{Id='esxi-7.logs-level';                 Name='Config.HostAgent.log.level';            Want='info'}
  @{Id='esxi-7.network-bpdu';               Name='Net.BlockGuestBPDU';                    Want='1'}
  @{Id='esxi-7.network-dvfilter';           Name='Net.DVFilterBindIpAddress';             Want=''}
  @{Id='esxi-7.shell-interactive-timeout';  Name='UserVars.ESXiShellInteractiveTimeOut';  Want='600'}
  @{Id='esxi-7.shell-timeout';              Name='UserVars.ESXiShellTimeOut';             Want='600'}
  @{Id='esxi-7.shell-warning';              Name='UserVars.SuppressShellWarning';         Want='0'}
  @{Id='esxi-7.tls-protocols';              Name='UserVars.ESXiVPsDisabledProtocols';     Want='sslv3,tlsv1,tlsv1.1'}
  @{Id='esxi-7.transparent-page-sharing';   Name='Mem.ShareForceSalting';                 Want='2'}
  @{Id='esxi-7.vib-trusted-binaries';       Name='VMkernel.Boot.execInstalledOnly';       Want='True'}
)
# Site-specific values: reported for review, not scored
$esxiReview = @(
  @{Id='esxi-7.account-password-policies';  Name='Security.PasswordQualityControl'}
  @{Id='esxi-7.cpu-hyperthread-warning';    Name='UserVars.SuppressHyperthreadWarning'}
  @{Id='esxi-7.lockdown-dcui-access';       Name='DCUI.Access'}
  @{Id='esxi-7.logs-persistent';            Name='Syslog.global.logDir'}
  @{Id='esxi-7.logs-remote';                Name='Syslog.global.logHost'}
)
# Services that the guide wants stopped with startup policy Off (snmpd is site-specific: Review)
$svcOff = @{ 'esxi-7.disable-ssh'='TSM-SSH'; 'esxi-7.shell-disable'='TSM'; 'esxi-7.disable-slp'='slpd'; 'esxi-7.disable-cim'='sfcbd-watchdog' }

foreach ($h in Get-VMHost) {
  foreach ($c in $esxiAdv) {
    $v = (Get-AdvancedSetting -Entity $h -Name $c.Name -ErrorAction SilentlyContinue).Value
    $ok = ("$v".Trim().ToLower() -replace '\s','') -eq ($c.Want.ToLower() -replace '\s','')
    Add-Result $c.Id $h.Name $c.Name $c.Want $v ($(if ($ok) {'Pass'} else {'Fail'}))
  }
  foreach ($c in $esxiReview) {
    $v = (Get-AdvancedSetting -Entity $h -Name $c.Name -ErrorAction SilentlyContinue).Value
    $r = 'Review'
    if ($c.Id -eq 'esxi-7.cpu-hyperthread-warning' -and "$v" -eq '1') { $r = 'Review (warning suppressed: ask for risk acceptance)' }
    if ($c.Id -eq 'esxi-7.logs-remote' -and [string]::IsNullOrWhiteSpace("$v")) { $r = 'Fail (no remote log host)' }
    if ($c.Id -eq 'esxi-7.logs-persistent' -and "$v" -match '/tmp|scratch/log$') { $r = 'Review (confirm /scratch is persistent)' }
    Add-Result $c.Id $h.Name $c.Name 'Site-specific' $v $r
  }
  $svcs = Get-VMHostService -VMHost $h
  foreach ($k in $svcOff.Keys) {
    $s = $svcs | Where-Object Key -eq $svcOff[$k]
    $ok = $s -and -not $s.Running -and $s.Policy -eq 'off'
    Add-Result $k $h.Name "service $($svcOff[$k])" 'Stopped, Policy off' "Running=$($s.Running) Policy=$($s.Policy)" ($(if ($ok) {'Pass'} else {'Fail'}))
  }
  $s = $svcs | Where-Object Key -eq 'snmpd'
  Add-Result 'esxi-7.disable-snmp' $h.Name 'service snmpd' 'Site-specific (off if unused)' "Running=$($s.Running) Policy=$($s.Policy)" 'Review'
  $ntp = $svcs | Where-Object Key -eq 'ntpd'
  $srv = @(Get-VMHostNtpServer -VMHost $h)
  $r = if ($ntp.Running -and $ntp.Policy -eq 'on' -and $srv.Count -ne 2 -and $srv.Count -ge 1) { if ($srv.Count -ge 4) {'Pass'} else {'Review (guide recommends 4+)'} } else { 'Fail' }
  Add-Result 'esxi-7.timekeeping' $h.Name 'NTP' '4+ sources, never 2; ntpd running, policy on' "$($srv -join ', ') | Running=$($ntp.Running) Policy=$($ntp.Policy)" $r

  $mode = ($h | Get-View).Config.LockdownMode
  Add-Result 'esxi-7.lockdown-mode' $h.Name 'LockdownMode' 'lockdownNormal' $mode ($(if ($mode -eq 'lockdownNormal') {'Pass'} else {'Fail'}))
  $hav = Get-View -Id ($h | Get-View).ConfigManager.HostAccessManager
  Add-Result 'esxi-7.lockdown-exception-users' $h.Name 'Exception users' 'Valid and necessary' (($hav.QueryLockdownExceptions()) -join ', ') 'Review'

  $esxcli = Get-EsxCli -VMHost $h -V2
  $lvl = $esxcli.software.acceptance.get.Invoke()
  Add-Result 'esxi-7.vib-acceptance-level-supported' $h.Name 'Host acceptance level' 'PartnerSupported or higher' $lvl ($(if ($lvl -eq 'CommunitySupported') {'Fail'} else {'Pass'}))
  $bad = $esxcli.software.vib.list.Invoke() | Where-Object { $_.AcceptanceLevel -notin 'VMwareCertified','VMwareAccepted','PartnerSupported' }
  Add-Result 'esxi-7.vib-acceptance-level-supported' $h.Name 'Installed VIBs below PartnerSupported' 'None' (($bad | ForEach-Object Name) -join ', ') ($(if ($bad) {'Fail'} else {'Pass'}))

  foreach ($fw in Get-VMHostFirewallException -VMHost $h | Where-Object Enabled) {
    if ($fw.ExtensionData.AllowedHosts.AllIP) { Add-Result 'esxi-7.firewall-restrict-access' $h.Name "firewall $($fw.Name)" 'Restricted to management networks' 'AllIP' 'Review' }
  }
  foreach ($vs in Get-VirtualSwitch -VMHost $h -Standard) {
    $p = $vs | Get-SecurityPolicy
    Add-Result 'esxi-7.network-reject-forged-transmit-standardswitch' $h.Name "vSwitch $($vs.Name)" 'Reject' $(if ($p.ForgedTransmits) {'Accept'} else {'Reject'}) ($(if ($p.ForgedTransmits) {'Fail'} else {'Pass'}))
    Add-Result 'esxi-7.network-reject-mac-changes-standardswitch'       $h.Name "vSwitch $($vs.Name)" 'Reject' $(if ($p.MacChanges) {'Accept'} else {'Reject'}) ($(if ($p.MacChanges) {'Fail'} else {'Pass'}))
    Add-Result 'esxi-7.network-reject-promiscuous-mode-standardswitch'  $h.Name "vSwitch $($vs.Name)" 'Reject' $(if ($p.AllowPromiscuous) {'Accept'} else {'Reject'}) ($(if ($p.AllowPromiscuous) {'Fail'} else {'Pass'}))
  }
  foreach ($pg in Get-VirtualPortGroup -VMHost $h -Standard) {
    $p = $pg | Get-SecurityPolicy
    $over = @(); if (-not $p.ForgedTransmitsInherited) { $over += 'ForgedTransmits' }; if (-not $p.MacChangesInherited) { $over += 'MacChanges' }; if (-not $p.AllowPromiscuousInherited) { $over += 'Promiscuous' }
    if ($over) { Add-Result 'esxi-7.network-reject-*-standardswitch' $h.Name "port group $($pg.Name)" 'Inherit from switch' ("overrides: " + ($over -join ', ')) 'Review' }
  }
  Add-Result 'esxi-7.updates / esxi-7.supported' $h.Name 'Version / build' 'Current and in general support' "$($h.Version) build $($h.Build)" 'Review (vSphere 7 general support ended 2 Oct 2025)'
}

# ---- VM advanced settings. Absent = default; "AbsentOk" means the default already meets the guide.
$vmAdv = @(
  @{Id='vm-7.disable-console-copy';            Name='isolation.tools.copy.disable';       Want='TRUE';    AbsentOk=$true}
  @{Id='vm-7.disable-console-paste';           Name='isolation.tools.paste.disable';      Want='TRUE';    AbsentOk=$true}
  @{Id='vm-7.disable-disk-shrinking-shrink';   Name='isolation.tools.diskShrink.disable'; Want='TRUE';    AbsentOk=$true}
  @{Id='vm-7.disable-disk-shrinking-wiper';    Name='isolation.tools.diskWiper.disable';  Want='TRUE';    AbsentOk=$true}
  @{Id='vm-7.disable-non-essential-3d-features'; Name='mks.enable3d';                     Want='FALSE';   AbsentOk=$true}
  @{Id='vm-7.limit-setinfo-size';              Name='tools.setInfo.sizeLimit';            Want='1048576'; AbsentOk=$true}
  @{Id='vm-7.restrict-host-info';              Name='tools.guestlib.enableHostInfo';      Want='FALSE';   AbsentOk=$true}
  @{Id='vm-7.limit-console-connections';       Name='RemoteDisplay.maxConnections';       Want='1';       AbsentOk=$false}
  @{Id='vm-7.log-retention';                   Name='log.keepOld';                        Want='10';      AbsentOk=$false}
  @{Id='vm-7.log-rotation-size';               Name='log.rotateSize';                     Want='2048000'; AbsentOk=$false}
  @{Id='vm-7.vmrc-lock';                       Name='tools.guest.desktop.autolock';       Want='TRUE';    AbsentOk=$false}
)
foreach ($vm in Get-VM) {
  $all = Get-AdvancedSetting -Entity $vm
  foreach ($c in $vmAdv) {
    $s = $all | Where-Object Name -eq $c.Name
    if (-not $s) { $r = if ($c.AbsentOk) {'Pass (default)'} else {'Fail (not set)'}; Add-Result $c.Id $vm.Name $c.Name $c.Want '<absent>' $r; continue }
    Add-Result $c.Id $vm.Name $c.Name $c.Want $s.Value ($(if ("$($s.Value)".ToUpper() -eq $c.Want.ToUpper()) {'Pass'} else {'Fail'}))
  }
  foreach ($s in $all | Where-Object { $_.Name -like 'pciPassthru*.present' -and "$($_.Value)" -eq 'TRUE' }) { Add-Result 'vm-7.pci-passthrough' $vm.Name $s.Name 'Approved need only' $s.Value 'Review' }
  foreach ($s in $all | Where-Object Name -like 'ethernet*.filter*.name*') { Add-Result 'vm-7.verify-network-filter' $vm.Name $s.Name 'Only with dvfilter product' $s.Value 'Review' }
  foreach ($s in $all | Where-Object Name -eq 'sched.mem.pshare.salt') { Add-Result 'vm-7.transparentpagesharing-inter-vm-enabled' $vm.Name $s.Name 'Intended grouping only' $s.Value 'Review' }
  foreach ($s in $all | Where-Object Name -eq 'svga.vgaOnly') { Add-Result 'vm-7.enable-vga-only-mode (deprecated)' $vm.Name $s.Name 'Remove' $s.Value 'Review (remove with VM powered off)' }
  $mig = $vm.ExtensionData.Config.MigrateEncryption
  Add-Result 'vm-7.vmotion-encrypted' $vm.Name 'MigrateEncryption' 'required' $mig ($(if ($mig -eq 'required') {'Pass'} else {'Fail'}))
  $hw = $vm.ExtensionData.Config.Version; $n = [int]($hw -replace '\D','')
  Add-Result 'guest-7.virtual-hardware' $vm.Name 'Hardware version' 'vmx-11 or newer' $hw ($(if ($n -ge 11) {'Pass'} else {'Fail'}))
  Add-Result 'guest-7.tools-updates' $vm.Name 'VMware Tools' 'Current / supported' "$($vm.Guest.ToolsVersion) $($vm.ExtensionData.Guest.ToolsVersionStatus2)" 'Review'
}

# ---- Controls that need documents, the VAMI, BMC/firmware or the guest OS
$manual = 'esxi-7.ad-auth-proxy','esxi-7.ad-enable','esxi-7.hardware-secure-boot','esxi-7.hardware-tpm','esxi-7.hardware-updates',
  'esxi-7.iscsi-mutual-chap','esxi-7.network-isolation-hardware-management','esxi-7.network-isolation-management',
  'esxi-7.network-isolation-vmotion','esxi-7.network-isolation-vsan','esxi-7.network-out-of-band-management',
  'vcenter-7.administration-sso-lockout-policy-max-attempts','vcenter-7.administration-sso-lockout-policy-unlock-time',
  'vcenter-7.administration-sso-password-policy','vcenter-7.network-isolation-management','vcenter-7.network-reject-forged-transmit-dvportgroup',
  'vcenter-7.network-reject-mac-changes-dvportgroup','vcenter-7.network-reject-promiscuous-mode-dvportgroup','vcenter-7.network-restrict-discovery-protocol',
  'vcenter-7.network-restrict-netflow-usage','vcenter-7.network-restrict-port-level-overrides','vcenter-7.network-restrict-port-mirroring',
  'vcenter-7.supported','vcenter-7.vami-access-dcli','vcenter-7.vami-access-ssh','vcenter-7.vami-administration-password-expiration',
  'vcenter-7.vami-backup','vcenter-7.vami-firewall','vcenter-7.vami-networking-settings','vcenter-7.vami-syslog','vcenter-7.vami-time','vcenter-7.vami-updates',
  'guest-7.remove-unnecessary-devices','guest-7.secure-boot','guest-7.tools-disable-appinfo','guest-7.tools-prevent-recustomization'
foreach ($m in $manual) { Add-Result $m '-' '-' 'See article' '' 'Manual' }

$results | Export-Csv -NoTypeInformation -Path $OutFile
$results | Group-Object Result | Sort-Object Name | Format-Table Name, Count -AutoSize
Write-Host "Written: $OutFile"
