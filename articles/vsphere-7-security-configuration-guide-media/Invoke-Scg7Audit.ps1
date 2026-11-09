<#
.SYNOPSIS
  Audit VMware vSphere 7 (ESXi, vCenter, VMs) against the vSphere 7 Security Configuration Guide baseline.
  Read-only. It never changes vSphere: it reads configuration and writes a report folder (CSV, HTML, JSON).
.DESCRIPTION
  An independent audit tool written for the article at https://ikonstas70.github.io/articles/vsphere-7-security-configuration-guide.
  Values come from the public VMware vSphere 7 Security Configuration Guide (Broadcom, github.com/vmware/vcf-security-and-compliance-guidelines); the code, logic and wording are original.
  What it adds beyond a checklist:
   - Profiles: -Framework Baseline | STIG | PCI. This vSphere 7 edition has the Baseline profile only: the vSphere 7 guide
     carries no STIG or PCI mappings.
   - Feature detection: controls that apply only when a feature is in use (SSH, iSCSI, standard or distributed
     switches, Active Directory, TPM) are marked N/A when the feature is absent instead of failing.
   - Exceptions: -ExceptionsFile exceptions.csv (ScgId,Object,Reason,ApprovedBy,Expires). Approved, unexpired
     exceptions are reported as Excepted, with the original result kept alongside.
   - Drift: -PreviousResults <old results.csv> marks each finding New, Fixed, Regressed, Changed or Same.
   - Scoring: results are weighted by implementation priority and summarised per host, VM and vCenter.
   - Evidence: who ran it, from where, when (UTC), against which vCenter version and build, which PowerCLI,
     and a SHA-256 of this script, written to evidence.json and shown in the HTML report.
.EXAMPLE
  Connect-VIServer vc01.example.com
  .\Invoke-Scg7Audit.ps1 -Framework STIG -ExceptionsFile .\exceptions.csv -PreviousResults .\last\results.csv
.NOTES
  (c) 2026 Ioannis Alexander Konstas, IT Solutions USA, Corp. MIT License. Not affiliated with VMware or Broadcom.
  Test in a lab first and run it with a read-only vSphere role. Results support, and do not replace, auditor judgement.
#>
[CmdletBinding()]
param(
  [ValidateSet('Baseline')][string]$Framework = 'Baseline',
  [string]$OutDir = (Join-Path (Get-Location) ("scg-audit-" + (Get-Date -Format 'yyyyMMdd-HHmm'))),
  [string]$ExceptionsFile,
  [string]$PreviousResults,
  [string[]]$Cluster,
  [switch]$SkipVMs
)
$ErrorActionPreference = 'Continue'
$started = (Get-Date).ToUniversalTime()
if (-not $global:DefaultVIServer) { throw 'Connect to vCenter first: Connect-VIServer <name>' }

# ---------------------------------------------------------------- catalog (generated from the guide's values)
$Meta = @{
  'esxi-7.account-auto-unlock-time' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.account-lockout' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.account-password-history' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.account-password-policies' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.ad-auth-proxy' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.ad-enable' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.cpu-hyperthread-warning' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.dcui-timeout' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.disable-cim' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.disable-mob' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.disable-slp' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.disable-snmp' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.disable-ssh' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.firewall-restrict-access' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.hardware-secure-boot' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.hardware-tpm' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.hardware-updates' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.iscsi-mutual-chap' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.lockdown-dcui-access' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.lockdown-exception-users' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.lockdown-mode' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.logs-level' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.logs-persistent' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.logs-remote' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.network-bpdu' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.network-dvfilter' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.network-isolation-hardware-management' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.network-isolation-management' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.network-isolation-vmotion' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.network-isolation-vsan' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.network-out-of-band-management' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.network-reject-forged-transmit-standardswitch' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.network-reject-mac-changes-standardswitch' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.network-reject-promiscuous-mode-standardswitch' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.shell-disable' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.shell-interactive-timeout' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.shell-timeout' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.shell-warning' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.supported' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.timekeeping' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.tls-protocols' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.transparent-page-sharing' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.updates' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'esxi-7.vib-acceptance-level-supported' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'esxi-7.vib-trusted-binaries' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.administration-sso-lockout-policy-max-attempts' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.administration-sso-lockout-policy-unlock-time' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.administration-sso-password-policy' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.network-isolation-management' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.network-reject-forged-transmit-dvportgroup' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vcenter-7.network-reject-mac-changes-dvportgroup' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vcenter-7.network-reject-promiscuous-mode-dvportgroup' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vcenter-7.network-restrict-discovery-protocol' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vcenter-7.network-restrict-netflow-usage' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vcenter-7.network-restrict-port-level-overrides' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vcenter-7.network-restrict-port-mirroring' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vcenter-7.supported' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.vami-access-dcli' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.vami-access-ssh' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.vami-administration-password-expiration' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.vami-backup' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.vami-firewall' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.vami-networking-settings' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vcenter-7.vami-syslog' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vcenter-7.vami-time' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vcenter-7.vami-updates' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vm-7.disable-console-copy' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.disable-console-paste' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.disable-disk-shrinking-shrink' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.disable-disk-shrinking-wiper' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.disable-non-essential-3d-features' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.limit-console-connections' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vm-7.limit-setinfo-size' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.log-retention' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vm-7.log-rotation-size' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vm-7.pci-passthrough' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.restrict-host-info' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.transparentpagesharing-inter-vm-enabled' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.verify-network-filter' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'vm-7.vmotion-encrypted' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vm-7.vmrc-lock' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'guest-7.remove-unnecessary-devices' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'guest-7.secure-boot' = @{ P = 'Standard'; Stig = ''; Pci = '' }
  'guest-7.tools-disable-appinfo' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'guest-7.tools-prevent-recustomization' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'guest-7.tools-updates' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'guest-7.virtual-hardware' = @{ P = 'Hardening'; Stig = ''; Pci = '' }
  'vm-7.enable-vga-only-mode' = @{ P = 'Standard'; Stig = ''; Pci = '' }
}
$HostAdv = @(
  @{ Id = 'esxi-7.account-auto-unlock-time'; Name = 'Security.AccountUnlockTime'; Base = '900'; Cmp = 'eq' }
  @{ Id = 'esxi-7.account-lockout'; Name = 'Security.AccountLockFailures'; Base = '3'; Cmp = 'le' }
  @{ Id = 'esxi-7.account-password-history'; Name = 'Security.PasswordHistory'; Base = '5'; Cmp = 'ge' }
  @{ Id = 'esxi-7.dcui-timeout'; Name = 'UserVars.DcuiTimeOut'; Base = '600'; Cmp = 'le-nonzero' }
  @{ Id = 'esxi-7.disable-mob'; Name = 'Config.HostAgent.plugins.solo.enableMob'; Base = 'False'; Cmp = 'eq' }
  @{ Id = 'esxi-7.logs-level'; Name = 'Config.HostAgent.log.level'; Base = 'Info'; Cmp = 'eq' }
  @{ Id = 'esxi-7.network-bpdu'; Name = 'Net.BlockGuestBPDU'; Base = '1'; Cmp = 'eq' }
  @{ Id = 'esxi-7.network-dvfilter'; Name = 'Net.DVFilterBindIpAddress'; Base = ''; Cmp = 'eq' }
  @{ Id = 'esxi-7.shell-interactive-timeout'; Name = 'UserVars.ESXiShellInteractiveTimeOut'; Base = '600'; Cmp = 'le-nonzero' }
  @{ Id = 'esxi-7.shell-timeout'; Name = 'UserVars.ESXiShellTimeOut'; Base = '600'; Cmp = 'le-nonzero' }
  @{ Id = 'esxi-7.shell-warning'; Name = 'UserVars.SuppressShellWarning'; Base = '0'; Cmp = 'eq' }
  @{ Id = 'esxi-7.tls-protocols'; Name = 'UserVars.ESXiVPsDisabledProtocols'; Base = 'sslv3,tlsv1,tlsv1.1'; Cmp = 'eq' }
  @{ Id = 'esxi-7.transparent-page-sharing'; Name = 'Mem.ShareForceSalting'; Base = '2'; Cmp = 'eq' }
  @{ Id = 'esxi-7.vib-trusted-binaries'; Name = 'VMkernel.Boot.execInstalledOnly'; Base = 'True'; Cmp = 'eq' }
)
$HostReview = @(
  @{ Id = 'esxi-7.account-password-policies'; Name = 'Security.PasswordQualityControl' }
  @{ Id = 'esxi-7.cpu-hyperthread-warning'; Name = 'UserVars.SuppressHyperthreadWarning' }
  @{ Id = 'esxi-7.lockdown-dcui-access'; Name = 'DCUI.Access' }
  @{ Id = 'esxi-7.logs-persistent'; Name = 'Syslog.global.logDir' }
  @{ Id = 'esxi-7.logs-remote'; Name = 'Syslog.global.logHost' }
)
$VcAdv = @()
$VmAdv = @(
  @{ Id = 'vm-7.disable-console-copy'; Name = 'isolation.tools.copy.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-7.disable-console-paste'; Name = 'isolation.tools.paste.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-7.disable-disk-shrinking-shrink'; Name = 'isolation.tools.diskShrink.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-7.disable-disk-shrinking-wiper'; Name = 'isolation.tools.diskWiper.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-7.disable-non-essential-3d-features'; Name = 'mks.enable3d'; Base = 'FALSE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-7.limit-console-connections'; Name = 'RemoteDisplay.maxConnections'; Base = '1'; Cmp = 'eq'; AbsentOk = $false }
  @{ Id = 'vm-7.limit-setinfo-size'; Name = 'tools.setInfo.sizeLimit'; Base = '1048576'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-7.log-retention'; Name = 'log.keepOld'; Base = '10'; Cmp = 'eq'; AbsentOk = $false }
  @{ Id = 'vm-7.log-rotation-size'; Name = 'log.rotateSize'; Base = '2048000'; Cmp = 'eq'; AbsentOk = $false }
  @{ Id = 'vm-7.restrict-host-info'; Name = 'tools.guestlib.enableHostInfo'; Base = 'FALSE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-7.vmrc-lock'; Name = 'tools.guest.desktop.autolock'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $false }
)
$VdsIds = @('vcenter-7.network-reject-forged-transmit-dvportgroup', 'vcenter-7.network-reject-mac-changes-dvportgroup', 'vcenter-7.network-reject-promiscuous-mode-dvportgroup', 'vcenter-7.network-restrict-discovery-protocol', 'vcenter-7.network-restrict-netflow-usage', 'vcenter-7.network-restrict-port-level-overrides', 'vcenter-7.network-restrict-port-mirroring')
$ExtraDevices = 'VirtualFloppy|VirtualSerialPort|VirtualParallelPort|VirtualUSBController|VirtualUSBXHCIController|VirtualHdAudioCard|VirtualEnsoniq1371|VirtualAHCIController|VirtualCdrom'
$Manual = @('esxi-7.hardware-updates', 'esxi-7.network-isolation-hardware-management', 'esxi-7.network-isolation-management', 'esxi-7.network-isolation-vmotion', 'esxi-7.network-isolation-vsan', 'esxi-7.network-out-of-band-management', 'vcenter-7.administration-sso-lockout-policy-max-attempts', 'vcenter-7.administration-sso-lockout-policy-unlock-time', 'vcenter-7.administration-sso-password-policy', 'vcenter-7.network-isolation-management', 'vcenter-7.vami-access-dcli', 'vcenter-7.vami-access-ssh', 'vcenter-7.vami-administration-password-expiration', 'vcenter-7.vami-backup', 'vcenter-7.vami-firewall', 'vcenter-7.vami-networking-settings', 'vcenter-7.vami-syslog', 'vcenter-7.vami-time', 'guest-7.tools-disable-appinfo', 'guest-7.tools-prevent-recustomization')

# ---------------------------------------------------------------- engine
$Results = New-Object System.Collections.Generic.List[object]
$Weight = @{ 'P0' = 5; 'Advanced' = 4; 'P1' = 3; 'P2' = 1; 'Hardening' = 3; 'Standard' = 1 }

function Get-Meta([string]$Id) { if ($Meta.ContainsKey($Id)) { $Meta[$Id] } else { @{ P = 'P2'; Stig = ''; Pci = '' } } }
function Get-Expected($c) {
  if ($Framework -eq 'STIG' -and $c.ContainsKey('Stig') -and "$($c.Stig)" -ne '') { return $c.Stig }
  if ($Framework -eq 'PCI'  -and $c.ContainsKey('Pci')  -and "$($c.Pci)"  -ne '') { return $c.Pci }
  return $c.Base
}
function ConvertTo-Norm($v) { ("$v".Trim().Trim('"').ToLower() -replace '\s', '') }
function Test-Value($actual, $expected, [string]$cmp) {
  $a = ConvertTo-Norm $actual; $e = ConvertTo-Norm $expected
  switch ($cmp) {
    'ge'        { $n = 0.0; if ([double]::TryParse($a, [ref]$n)) { return $n -ge [double]$e } ; return $false }
    'le'        { $n = 0.0; if ([double]::TryParse($a, [ref]$n)) { return $n -le [double]$e } ; return $false }
    'le-nonzero'{ $n = 0.0; if ([double]::TryParse($a, [ref]$n)) { return ($n -gt 0) -and ($n -le [double]$e) } ; return $false }
    default     { return $a -eq $e }
  }
}
function Add-Result {
  param([string]$Id, [string]$Object, [string]$Scope, [string]$Setting, $Expected, $Actual, [string]$Status, [string]$Note = '')
  $m = Get-Meta $Id
  $Results.Add([pscustomobject]@{
    ScgId = $Id; Priority = $m.P; Scope = $Scope; Object = $Object; Setting = $Setting
    Expected = "$Expected"; Actual = "$Actual"; Status = $Status; OriginalStatus = $Status; Note = $Note
    DisaStig = $m.Stig; PciDss = $m.Pci; Exception = ''; Drift = '' })
}
function Test-Setting($c, [string]$Object, [string]$Scope, $Actual, [bool]$Present = $true) {
  $exp = Get-Expected $c
  if (-not $Present -and $c.AbsentOk) { Add-Result $c.Id $Object $Scope $c.Name "$exp (or undefined)" '<undefined>' 'Pass' 'Product default applies'; return }
  if (-not $Present) { Add-Result $c.Id $Object $Scope $c.Name $exp '<undefined>' 'Fail' 'Setting not present'; return }
  $cmp = if ($c.Cmp) { $c.Cmp } else { 'eq' }
  Add-Result $c.Id $Object $Scope $c.Name $exp $Actual $(if (Test-Value $Actual $exp $cmp) { 'Pass' } else { 'Fail' })
}
function Get-AdvMap($Entity) { $h = @{}; Get-AdvancedSetting -Entity $Entity -ErrorAction SilentlyContinue | ForEach-Object { $h[$_.Name] = $_.Value }; $h }
function Get-PF([bool]$ok) { if ($ok) { 'Pass' } else { 'Fail' } }

# ---------------------------------------------------------------- scope
$vc = $global:DefaultVIServer
$hosts = if ($Cluster) { Get-Cluster -Name $Cluster | Get-VMHost } else { Get-VMHost }
$vms = if ($SkipVMs) { @() } elseif ($Cluster) { Get-Cluster -Name $Cluster | Get-VM } else { Get-VM }
Write-Host ("Auditing {0} host(s), {1} VM(s) on {2} with profile {3}" -f @($hosts).Count, @($vms).Count, $vc.Name, $Framework)

# ---------------------------------------------------------------- ESXi hosts
foreach ($h in $hosts) {
  $n = $h.Name; $adv = Get-AdvMap $h
  foreach ($c in $HostAdv) { Test-Setting $c $n 'ESXi' $adv[$c.Name] ($adv.ContainsKey($c.Name)) }
  foreach ($c in $HostReview) { $v = $adv[$c.Name]; Add-Result $c.Id $n 'ESXi' $c.Name 'site-specific value' $v $(if ([string]::IsNullOrWhiteSpace("$v")) { 'Fail' } else { 'Review' }) $(if ([string]::IsNullOrWhiteSpace("$v")) { 'Not configured' } else { 'Confirm against the approved value' }) }
  try { $esx = Get-EsxCli -VMHost $h -V2 } catch { $esx = $null }
  $view = $h | Get-View
  $svcs = Get-VMHostService -VMHost $h
  $sshOn = [bool]($svcs | Where-Object { $_.Key -eq 'TSM-SSH' -and ($_.Running -or $_.Policy -ne 'off') })
  foreach ($s in @(@('esxi-7.disable-ssh','TSM-SSH'), @('esxi-7.shell-disable','TSM'), @('esxi-7.disable-slp','slpd'), @('esxi-7.disable-cim','sfcbd-watchdog'))) {
    $x = $svcs | Where-Object Key -eq $s[1]
    if (-not $x) { Add-Result $s[0] $n 'ESXi' "service $($s[1])" 'stopped, policy off' 'not installed' 'Pass'; continue }
    Add-Result $s[0] $n 'ESXi' "service $($s[1])" 'stopped, policy off' "running=$($x.Running), policy=$($x.Policy)" (Get-PF (-not $x.Running -and $x.Policy -eq 'off'))
  }
  $sn = $svcs | Where-Object Key -eq 'snmpd'
  Add-Result 'esxi-7.disable-snmp' $n 'ESXi' 'service snmpd' 'off unless SNMP is used' "running=$($sn.Running), policy=$($sn.Policy)" $(if ($sn -and ($sn.Running -or $sn.Policy -ne 'off')) { 'Review' } else { 'Pass' })
  $ntp = $svcs | Where-Object Key -eq 'ntpd'; $srv = @(Get-VMHostNtpServer -VMHost $h)
  $st = if (-not ($ntp -and $ntp.Running -and $ntp.Policy -eq 'on')) { 'Fail' } elseif ($srv.Count -ge 4) { 'Pass' } elseif ($srv.Count -in 0, 2) { 'Fail' } else { 'Review' }
  Add-Result 'esxi-7.timekeeping' $n 'ESXi' 'NTP' 'ntpd running; 4 or more sources, never exactly 2' "running=$($ntp.Running) policy=$($ntp.Policy); $($srv -join ', ')" $st
  $ham = Get-View $view.ConfigManager.HostAccessManager
  Add-Result 'esxi-7.lockdown-mode' $n 'ESXi' 'lockdown mode' 'lockdownNormal' $ham.LockdownMode $(if ($ham.LockdownMode -eq 'lockdownNormal') { 'Pass' } elseif ($ham.LockdownMode -eq 'lockdownStrict') { 'Review' } else { 'Fail' })
  $exu = @($ham.QueryLockdownExceptions())
  Add-Result 'esxi-7.lockdown-exception-users' $n 'ESXi' 'exception users' 'valid and necessary' ($exu -join ', ') $(if ($exu.Count) { 'Review' } else { 'Pass' })
  if ($esx) {
    $lvl = $esx.software.acceptance.get.Invoke()
    Add-Result 'esxi-7.vib-acceptance-level-supported' $n 'ESXi' 'image acceptance level' 'PartnerSupported or higher' $lvl (Get-PF ($lvl -ne 'CommunitySupported'))
    $community = $esx.software.vib.list.Invoke() | Where-Object AcceptanceLevel -eq 'CommunitySupported' | ForEach-Object Name
    if ($community) { Add-Result 'esxi-7.vib-acceptance-level-supported' $n 'ESXi' 'installed CommunitySupported VIBs' 'none' ($community -join ', ') 'Fail' }
  }
  Add-Result 'esxi-7.hardware-secure-boot' $n 'ESXi' 'UEFI Secure Boot' 'enabled' $view.Capability.UefiSecureBoot $(if ($view.Capability.UefiSecureBoot -eq $true) { 'Pass' } elseif ($null -eq $view.Capability.UefiSecureBoot) { 'Review' } else { 'Fail' })
  Add-Result 'esxi-7.hardware-tpm' $n 'ESXi' 'TPM 2.0' 'installed and enabled' "supported=$($view.Capability.TpmSupported) version=$($view.Capability.TpmVersion)" (Get-PF ($view.Capability.TpmSupported -eq $true -and "$($view.Capability.TpmVersion)" -like '2*'))
  $open = Get-VMHostFirewallException -VMHost $h | Where-Object { $_.Enabled -and $_.ExtensionData.AllowedHosts.AllIP } | ForEach-Object Name
  Add-Result 'esxi-7.firewall-restrict-access' $n 'ESXi' 'enabled rules open to any IP' 'none' ($open -join ', ') $(if ($open) { 'Review' } else { 'Pass' })
  $std = @(Get-VirtualSwitch -VMHost $h -Standard)
  if (-not $std) { foreach ($id in 'esxi-7.network-reject-forged-transmit-standardswitch', 'esxi-7.network-reject-mac-changes-standardswitch', 'esxi-7.network-reject-promiscuous-mode-standardswitch') { Add-Result $id $n 'ESXi' 'standard switch' 'Reject' 'no standard switches' 'N/A' } }
  foreach ($o in @($std) + @(Get-VirtualPortGroup -VMHost $h -Standard)) {
    $p = $o | Get-SecurityPolicy; $label = if ($o.PSObject.Properties['VirtualSwitchName']) { "port group $($o.Name)" } else { "vSwitch $($o.Name)" }
    Add-Result 'esxi-7.network-reject-forged-transmit-standardswitch' $n 'ESXi' $label 'Reject' $(if ($p.ForgedTransmits) { 'Accept' } else { 'Reject' }) (Get-PF (-not $p.ForgedTransmits))
    Add-Result 'esxi-7.network-reject-mac-changes-standardswitch' $n 'ESXi' $label 'Reject' $(if ($p.MacChanges) { 'Accept' } else { 'Reject' }) (Get-PF (-not $p.MacChanges))
    Add-Result 'esxi-7.network-reject-promiscuous-mode-standardswitch' $n 'ESXi' $label 'Reject' $(if ($p.AllowPromiscuous) { 'Accept' } else { 'Reject' }) (Get-PF (-not $p.AllowPromiscuous))
  }
  $hbas = @(Get-VMHostHba -VMHost $h -Type IScsi -ErrorAction SilentlyContinue)
  if (-not $hbas) { Add-Result 'esxi-7.iscsi-mutual-chap' $n 'ESXi' 'iSCSI' 'mutual CHAP' 'no iSCSI adapters' 'N/A' }
  foreach ($b in $hbas) { Add-Result 'esxi-7.iscsi-mutual-chap' $n 'ESXi' "iSCSI $($b.Device)" 'mutual CHAP required' $b.ChapType (Get-PF ($b.ChapType -eq 'Required')) }
  $au = Get-VMHostAuthentication -VMHost $h
  Add-Result 'esxi-7.ad-enable' $n 'ESXi' 'domain membership' 'site decision' "$($au.Domain) $($au.DomainMembershipStatus)" 'Review' 'Later VMware guidance no longer recommends joining hosts to the corporate directory'
  Add-Result 'esxi-7.ad-auth-proxy' $n 'ESXi' 'domain join method' 'Authentication Proxy when Host Profiles join' "$($au.Domain)" $(if ($au.Domain) { 'Review' } else { 'N/A' })
  Add-Result 'esxi-7.updates' $n 'ESXi' 'version and build' 'latest available' "$($h.Version) build $($h.Build)" 'Review'
  Add-Result 'esxi-7.supported' $n 'ESXi' 'version' 'within general support' $h.Version $(if ("$($h.Version)" -like '7.*') { 'Fail' } else { 'Review' }) 'vSphere 7 general support ended on 2 October 2025'

}

# ---------------------------------------------------------------- vCenter
$vcMap = Get-AdvMap $vc
foreach ($c in $VcAdv) { Test-Setting $c $vc.Name 'vCenter' $vcMap[$c.Name] ($vcMap.ContainsKey($c.Name)) }
$vn = $vc.Name
Add-Result 'vcenter-7.supported' $vn 'vCenter' 'version' 'within general support' "$($vc.Version) build $($vc.Build)" $(if ("$($vc.Version)" -like '7.*') { 'Fail' } else { 'Review' }) 'vCenter 7 general support ended on 2 October 2025'
Add-Result 'vcenter-7.vami-updates' $vn 'vCenter' 'version and build' 'latest available' "$($vc.Version) build $($vc.Build)" 'Review'
$vdsList = @(Get-VDSwitch -ErrorAction SilentlyContinue)
if (-not $vdsList) { foreach ($id in $VdsIds) { Add-Result $id $vn 'VDS' 'distributed switch' 'see article' 'no distributed switches' 'N/A' } }
foreach ($vds in $vdsList) {
  $sp = $vds | Get-VDSecurityPolicy
  Add-Result 'vcenter-7.network-reject-forged-transmit-dvportgroup' $vds.Name 'VDS' 'forged transmits' 'Reject' $(if ($sp.ForgedTransmits) { 'Accept' } else { 'Reject' }) (Get-PF (-not $sp.ForgedTransmits))
  Add-Result 'vcenter-7.network-reject-mac-changes-dvportgroup' $vds.Name 'VDS' 'MAC address changes' 'Reject' $(if ($sp.MacChanges) { 'Accept' } else { 'Reject' }) (Get-PF (-not $sp.MacChanges))
  Add-Result 'vcenter-7.network-reject-promiscuous-mode-dvportgroup' $vds.Name 'VDS' 'promiscuous mode' 'Reject' $(if ($sp.AllowPromiscuous) { 'Accept' } else { 'Reject' }) (Get-PF (-not $sp.AllowPromiscuous))
  $op = $vds.ExtensionData.Config.LinkDiscoveryProtocolConfig.Operation
  Add-Result 'vcenter-7.network-restrict-discovery-protocol' $vds.Name 'VDS' 'CDP/LLDP operation' 'intentional only' $op $(if (-not $op -or $op -eq 'none') { 'Pass' } else { 'Review' })
  $nf = $vds.ExtensionData.Config.IpfixConfig.CollectorIpAddress
  Add-Result 'vcenter-7.network-restrict-netflow-usage' $vds.Name 'VDS' 'NetFlow collector' 'none, or an authorised collector' $nf $(if ([string]::IsNullOrWhiteSpace($nf)) { 'Pass' } else { 'Review' })
  $vs = @($vds.ExtensionData.Config.VspanSession)
  Add-Result 'vcenter-7.network-restrict-port-mirroring' $vds.Name 'VDS' 'port mirroring sessions' 'none, or legitimate' (($vs | ForEach-Object Name) -join ', ') $(if ($vs.Count) { 'Review' } else { 'Pass' })
  foreach ($pg in Get-VDPortgroup -VDSwitch $vds | Where-Object { -not $_.IsUplink }) {
    $l = "$($vds.Name)/$($pg.Name)"; $ps = $pg | Get-VDSecurityPolicy; $pol = $pg.ExtensionData.Config.Policy
    if ($ps.ForgedTransmits)  { Add-Result 'vcenter-7.network-reject-forged-transmit-dvportgroup' $l 'VDS' 'forged transmits' 'Reject' 'Accept' 'Fail' }
    if ($ps.MacChanges)       { Add-Result 'vcenter-7.network-reject-mac-changes-dvportgroup' $l 'VDS' 'MAC address changes' 'Reject' 'Accept' 'Fail' }
    if ($ps.AllowPromiscuous) { Add-Result 'vcenter-7.network-reject-promiscuous-mode-dvportgroup' $l 'VDS' 'promiscuous mode' 'Reject' 'Accept' 'Fail' }
    $ov = 'VlanOverrideAllowed', 'UplinkTeamingOverrideAllowed', 'SecurityPolicyOverrideAllowed', 'IpfixOverrideAllowed', 'NetworkResourcePoolOverrideAllowed', 'TrafficFilterOverrideAllowed', 'ShapingOverrideAllowed', 'VendorConfigOverrideAllowed', 'LivePortMovingAllowed' | Where-Object { $pol.$_ }
    if ($ov) { Add-Result 'vcenter-7.network-restrict-port-level-overrides' $l 'VDS' 'port-level overrides' 'disabled unless authorised' ($ov -join ', ') 'Review' }
  }
}


# ---------------------------------------------------------------- virtual machines
foreach ($vm in $vms) {
  $n = $vm.Name; $a = Get-AdvMap $vm; $cfg = $vm.ExtensionData.Config
  if ($cfg.ManagedBy -and $cfg.ManagedBy.ExtensionKey -match 'vcls|vlcm|wcp') { Add-Result 'info' $n 'VM' 'Managed by' 'n/a' $cfg.ManagedBy.ExtensionKey 'N/A' 'VMware-managed system VM: do not change'; continue }
  foreach ($c in $VmAdv) { Test-Setting $c $n 'VM' $a[$c.Name] ($a.ContainsKey($c.Name)) }
  foreach ($k in @($a.Keys | Where-Object { $_ -like 'pciPassthru*.present' -and "$($a[$_])" -eq 'TRUE' })) { Add-Result 'vm-7.pci-passthrough' $n 'VM' $k 'only approved VMs' $a[$k] 'Review' }
  if (-not ($a.Keys | Where-Object { $_ -like 'pciPassthru*.present' })) { Add-Result 'vm-7.pci-passthrough' $n 'VM' 'pciPassthru*' 'only approved VMs' '<none>' 'Pass' }
  $flt = @($a.Keys | Where-Object { $_ -like 'ethernet*.filter*.name*' })
  Add-Result 'vm-7.verify-network-filter' $n 'VM' 'dvfilter entries' 'none unless a dvfilter product is used' ($flt -join ', ') $(if ($flt) { 'Review' } else { 'Pass' })
  if ($a.ContainsKey('sched.mem.pshare.salt')) { Add-Result 'vm-7.transparentpagesharing-inter-vm-enabled' $n 'VM' 'sched.mem.pshare.salt' 'intended grouping only' $a['sched.mem.pshare.salt'] 'Review' }
  else { Add-Result 'vm-7.transparentpagesharing-inter-vm-enabled' $n 'VM' 'sched.mem.pshare.salt' 'intended grouping only' '<undefined>' 'Pass' }
  if ($a.ContainsKey('svga.vgaOnly')) { Add-Result 'vm-7.enable-vga-only-mode' $n 'VM' 'svga.vgaOnly (deprecated)' 'remove' $a['svga.vgaOnly'] 'Review' 'Remove with the VM powered off' }
  else { Add-Result 'vm-7.enable-vga-only-mode' $n 'VM' 'svga.vgaOnly (deprecated)' 'not present' '<undefined>' 'Pass' }
  Add-Result 'vm-7.vmotion-encrypted' $n 'VM' 'vMotion encryption' 'required' $cfg.MigrateEncryption (Get-PF ($cfg.MigrateEncryption -eq 'required'))
  $hv = [int]("$($vm.HardwareVersion)" -replace '\D', '')
  Add-Result 'guest-7.virtual-hardware' $n 'VM' 'virtual hardware' 'vmx-11 or newer' $vm.HardwareVersion (Get-PF ($hv -ge 11))
  if ($cfg.Firmware -eq 'efi') { Add-Result 'guest-7.secure-boot' $n 'VM' 'guest Secure Boot' 'enabled' $cfg.BootOptions.EfiSecureBootEnabled (Get-PF ($cfg.BootOptions.EfiSecureBootEnabled -eq $true)) }
  else { Add-Result 'guest-7.secure-boot' $n 'VM' 'guest Secure Boot' 'enabled (needs EFI firmware)' "firmware=$($cfg.Firmware)" 'Fail' }
  $ts = $vm.ExtensionData.Guest.ToolsVersionStatus2
  Add-Result 'guest-7.tools-updates' $n 'VM' 'VMware Tools' 'supported and current' "$($vm.Guest.ToolsVersion) ($ts)" $(if ($ts -eq 'guestToolsCurrent') { 'Pass' } elseif ($ts -eq 'guestToolsNotInstalled') { 'Fail' } else { 'Review' })
  $devs = $cfg.Hardware.Device | Where-Object { $_.PSObject.TypeNames[0] -match $ExtraDevices } | ForEach-Object { $_.DeviceInfo.Label }
  Add-Result 'guest-7.remove-unnecessary-devices' $n 'VM' 'extra virtual hardware' 'none, or documented' ($devs -join ', ') $(if ($devs) { 'Review' } else { 'Pass' })

}

# ---------------------------------------------------------------- items that need people, documents or other systems
foreach ($id in $Manual) { Add-Result $id '-' 'Manual' 'Evidence review' 'See article' '' 'Manual' 'Not checkable through the vSphere API' }

# ---------------------------------------------------------------- exceptions
if ($ExceptionsFile -and (Test-Path $ExceptionsFile)) {
  $ex = Import-Csv $ExceptionsFile
  foreach ($r in $Results | Where-Object { $_.Status -in 'Fail', 'Review' }) {
    $hit = $ex | Where-Object { $_.ScgId -eq $r.ScgId -and ($_.Object -eq '*' -or $_.Object -eq $r.Object) } | Select-Object -First 1
    if ($hit) {
      $expired = $hit.Expires -and ([datetime]$hit.Expires -lt (Get-Date))
      if ($expired) { $r.Exception = "EXPIRED $($hit.Expires): $($hit.Reason)" }
      else { $r.Status = 'Excepted'; $r.Exception = "$($hit.Reason) (approved by $($hit.ApprovedBy), expires $($hit.Expires))" }
    }
  }
}

# ---------------------------------------------------------------- drift against a previous run
if ($PreviousResults -and (Test-Path $PreviousResults)) {
  $prev = @{}; Import-Csv $PreviousResults | ForEach-Object { $prev["$($_.ScgId)|$($_.Object)|$($_.Setting)"] = $_ }
  foreach ($r in $Results) {
    $p = $prev["$($r.ScgId)|$($r.Object)|$($r.Setting)"]
    $r.Drift = if (-not $p) { 'New' }
      elseif ($p.Status -eq 'Fail' -and $r.Status -eq 'Pass') { 'Fixed' }
      elseif ($p.Status -eq 'Pass' -and $r.Status -eq 'Fail') { 'Regressed' }
      elseif ($p.Actual -ne $r.Actual) { 'Changed' } else { 'Same' }
  }
}

# ---------------------------------------------------------------- scoring
$scores = $Results | Where-Object { $_.Status -in 'Pass', 'Fail' } | Group-Object Object | ForEach-Object {
  $w = 0; $ok = 0
  foreach ($r in $_.Group) { $x = $Weight[$r.Priority -replace ' .*', '']; if (-not $x) { $x = 1 }; $w += $x; if ($r.Status -eq 'Pass') { $ok += $x } }
  [pscustomobject]@{ Object = $_.Name; Scope = $_.Group[0].Scope; Checks = $_.Count
    Failed = @($_.Group | Where-Object Status -eq 'Fail').Count
    FailedP0 = @($_.Group | Where-Object { $_.Status -eq 'Fail' -and $_.Priority -like 'P0*' }).Count
    WeightedScore = if ($w) { [math]::Round(100 * $ok / $w, 1) } else { $null } }
} | Sort-Object WeightedScore

# ---------------------------------------------------------------- evidence + output
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$pcli = (Get-Module -ListAvailable VCF.PowerCLI, VMware.PowerCLI | Sort-Object Version -Descending | Select-Object -First 1)
$evidence = [ordered]@{
  Tool = 'Invoke-Scg7Audit.ps1'; Article = 'https://ikonstas70.github.io/articles/vsphere-7-security-configuration-guide'; Profile = $Framework
  RunBy = [Environment]::UserName; RunFrom = [Environment]::MachineName
  StartedUtc = $started.ToString('o'); FinishedUtc = (Get-Date).ToUniversalTime().ToString('o')
  vCenter = $vc.Name; vCenterVersion = "$($vc.Version) build $($vc.Build)"
  PowerCLI = if ($pcli) { "$($pcli.Name) $($pcli.Version)" } else { 'unknown' }
  ScriptSha256 = (Get-FileHash -Algorithm SHA256 -Path $PSCommandPath).Hash
  Hosts = @($hosts).Count; VMs = @($vms).Count; Results = $Results.Count
  ByStatus = ($Results | Group-Object Status | ForEach-Object { @{ $_.Name = $_.Count } })
}
$Results | Export-Csv -NoTypeInformation -Path (Join-Path $OutDir 'results.csv')
$scores  | Export-Csv -NoTypeInformation -Path (Join-Path $OutDir 'scores.csv')
$evidence | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $OutDir 'evidence.json')

$css = 'body{background:#0b0b0b;color:#ece6d6;font:14px/1.5 Georgia,serif;margin:28px}h1,h2{color:#d4b061;font-weight:normal}' +
       'table{border-collapse:collapse;margin:0 0 26px;width:100%}th,td{border:1px solid #2c2618;padding:5px 9px;text-align:left;vertical-align:top}' +
       'th{background:#17140d;color:#d4b061}td{font-family:Menlo,monospace;font-size:12px}'
$sum = $Results | Group-Object Status | Select-Object @{N = 'Status'; E = { $_.Name } }, Count | ConvertTo-Html -Fragment
$ev  = [pscustomobject]$evidence | Select-Object Tool, Profile, RunBy, RunFrom, StartedUtc, vCenter, vCenterVersion, PowerCLI, ScriptSha256 | ConvertTo-Html -Fragment -As List
$sc  = $scores | ConvertTo-Html -Fragment
$order = @{ 'P0' = 0; 'Advanced' = 1; 'P1' = 2; 'P2' = 3 }
$fl  = $Results | Where-Object Status -eq 'Fail' | Sort-Object { $order[$_.Priority -replace ' .*', ''] }, ScgId, Object |
       Select-Object Priority, ScgId, Object, Setting, Expected, Actual, DisaStig, PciDss, Drift | ConvertTo-Html -Fragment
$all = $Results | Select-Object ScgId, Priority, Scope, Object, Setting, Expected, Actual, Status, Exception, Drift, Note | ConvertTo-Html -Fragment
ConvertTo-Html -Title 'vSphere hardening audit' -Head "<style>$css</style>" -Body (
  "<h1>vSphere hardening audit ($Framework)</h1><h2>Evidence</h2>$ev<h2>Summary</h2>$sum<h2>Weighted score per object (priority-weighted, lowest first)</h2>$sc" +
  "<h2>Failures by priority</h2>$fl<h2>All results</h2>$all") | Set-Content -Path (Join-Path $OutDir 'report.html')

$Results | Group-Object Status | Sort-Object Name | Format-Table Name, Count -AutoSize
Write-Host "Report written to $OutDir (results.csv, scores.csv, evidence.json, report.html)"
