<#
.SYNOPSIS
  Audit VMware vSphere 8 (ESXi, vCenter, VMs) against the vSphere Security Configuration & Hardening Guide baseline, DISA STIG or PCI DSS 4.0 values.
  Read-only. It never changes vSphere: it reads configuration and writes a report folder (CSV, HTML, JSON).
.DESCRIPTION
  An independent audit tool written for the article at https://ikonstas70.github.io/articles/vsphere-8-security-configuration-guide.
  Values come from the public VMware vSphere 8 Security Configuration & Hardening Guide (Broadcom, github.com/vmware/vcf-security-and-compliance-guidelines); the code, logic and wording are original.
  What it adds beyond a checklist:
   - Profiles: -Framework Baseline | STIG | PCI. With STIG or PCI, the stricter framework value is used wherever
     the guide says that framework exceeds the baseline.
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
  .\Invoke-Scg8Audit.ps1 -Framework STIG -ExceptionsFile .\exceptions.csv -PreviousResults .\last\results.csv
.NOTES
  (c) 2026 Ioannis Alexander Konstas, IT Solutions USA, Corp. MIT License. Not affiliated with VMware or Broadcom.
  Test in a lab first and run it with a read-only vSphere role. Results support, and do not replace, auditor judgement.
#>
[CmdletBinding()]
param(
  [ValidateSet('Baseline','STIG','PCI')][string]$Framework = 'Baseline',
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
  'design-8.administration-client-plugins' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'design-8.boot-device' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.centralized-authentication' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.enable-vsphere-drs' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'design-8.enable-vsphere-ha' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'design-8.evc' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.hardware-physical-security' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'design-8.naming' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.native-key-provider' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'design-8.network-isolation-management' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.network-isolation-vmotion' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.network-isolation-vsan' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.network-isolation-vsan-iscsi-target' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'design-8.network-nioc' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'design-8.network-reserved-vlan' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.network-untagged-traffic' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'design-8.storage-fabric-isolation' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.storage-lun-masking' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'design-8.vcsa-firewall' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'hw-8.hardware-cpu-amd-sev-es' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'hw-8.hardware-cpu-intel-sgx' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'hw-8.hardware-cpu-intel-txt' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'hw-8.hardware-firmware' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'hw-8.hardware-ports' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'hw-8.hardware-secure-boot' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'hw-8.hardware-tpm' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'hw-8.management-controller-oob-ad' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'hw-8.management-controller-oob-nic' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'hw-8.management-controller-security' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'hw-8.management-controller-timekeeping' = @{ P = 'P0'; Stig = ''; Pci = '' }
  'esxi-8.account-auto-unlock-time' = @{ P = 'P2'; Stig = 'ESXI-80-000111'; Pci = '8.3.4' }
  'esxi-8.account-dcui' = @{ P = 'P0'; Stig = 'ESXI-80-000249'; Pci = '2.2.4' }
  'esxi-8.account-lockout' = @{ P = 'P2'; Stig = 'ESXI-80-000005'; Pci = '8.3.4' }
  'esxi-8.account-password-history' = @{ P = 'P2'; Stig = 'ESXI-80-000043'; Pci = '8.3.7' }
  'esxi-8.account-password-max-days' = @{ P = 'P2'; Stig = 'ESXI-80-000227'; Pci = '8.3.9' }
  'esxi-8.account-password-policies' = @{ P = 'P0'; Stig = 'ESXI-80-000035 ESXI-80-000044'; Pci = '8.3.1 8.3.6' }
  'esxi-8.account-vpxuser' = @{ P = 'Advanced'; Stig = 'N/A'; Pci = 'N/A' }
  'esxi-8.ad-auth-proxy' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'ESXI-80-000240'; Pci = 'N/A' }
  'esxi-8.annotations-welcomemessage' = @{ P = 'P1'; Stig = 'ESXI-80-000006 ESXI-80-000007'; Pci = 'N/A' }
  'esxi-8.api-soap-timeout' = @{ P = 'P1'; Stig = 'ESXI-80-000226'; Pci = '8.2.8' }
  'esxi-8.cpu-hyperthread-warning' = @{ P = 'P2'; Stig = 'ESXI-80-000223'; Pci = 'N/A' }
  'esxi-8.dcui-timeout' = @{ P = 'P2'; Stig = 'ESXI-80-000196'; Pci = '8.2.8' }
  'esxi-8.deactivate-cim' = @{ P = 'P0'; Stig = 'ESXI-80-000228'; Pci = '2.2.4' }
  'esxi-8.deactivate-mob' = @{ P = 'P2'; Stig = 'ESXI-80-000047'; Pci = '2.2.4' }
  'esxi-8.deactivate-shell' = @{ P = 'P2'; Stig = 'ESXI-80-000194'; Pci = '2.2.4' }
  'esxi-8.deactivate-slp' = @{ P = 'P2'; Stig = 'ESXI-80-000231'; Pci = '2.2.4' }
  'esxi-8.deactivate-snmp' = @{ P = 'P0'; Stig = 'ESXI-80-000212'; Pci = '2.2.4 2.2.5' }
  'esxi-8.deactivate-ssh' = @{ P = 'P2'; Stig = 'ESXI-80-000193'; Pci = '2.2.4' }
  'esxi-8.entropy' = @{ P = 'P2'; Stig = 'ESXI-80-000245'; Pci = '2.2.7 3.3.2 3.3.3 8.3.2' }
  'esxi-8.etc-issue' = @{ P = 'P1'; Stig = 'ESXI-80-000191'; Pci = 'N/A' }
  'esxi-8.firewall-incoming-default' = @{ P = 'P2'; Stig = 'ESXI-80-000214'; Pci = '1.3.1' }
  'esxi-8.firewall-restrict-access' = @{ P = 'P1'; Stig = 'ESXI-80-000239'; Pci = '1.3.1 1.4.1 1.4.2 1.4.4' }
  'esxi-8.host-client-session-timeout' = @{ P = 'P2'; Stig = 'ESXI-80-000010'; Pci = '8.2.8' }
  'esxi-8.hw-virtual-nic' = @{ P = 'Advanced'; Stig = 'ESXI-80-000250'; Pci = '1.3.1 1.4.1 1.4.2 1.4.4' }
  'esxi-8.iscsi-mutual-chap' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'ESXI-80-000145'; Pci = '8.3.2' }
  'esxi-8.key-persistence' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000248'; Pci = '3.3.2 3.3.3 3.5.1' }
  'esxi-8.lockdown-dcui-access' = @{ P = 'P2'; Stig = 'ESXI-80-000189'; Pci = '2.2.4' }
  'esxi-8.lockdown-exception-users' = @{ P = 'P2'; Stig = 'ESXI-80-000201'; Pci = '2.2.4' }
  'esxi-8.lockdown-mode' = @{ P = 'P0'; Stig = 'ESXI-80-000008'; Pci = '2.2.4' }
  'esxi-8.logs-audit-local' = @{ P = 'P0'; Stig = 'ESXI-80-000232'; Pci = '10.2.1' }
  'esxi-8.logs-audit-local-capacity' = @{ P = 'P1'; Stig = 'ESXI-80-000113'; Pci = '10.5.1' }
  'esxi-8.logs-audit-persistent' = @{ P = 'P0'; Stig = 'ESXI-80-000243'; Pci = '10.5.1' }
  'esxi-8.logs-audit-remote' = @{ P = 'P0'; Stig = 'ESXI-80-000233'; Pci = '10.2.1 10.3.3' }
  'esxi-8.logs-filter' = @{ P = 'P2'; Stig = 'ESXI-80-000246'; Pci = '10.2.1' }
  'esxi-8.logs-level' = @{ P = 'P2'; Stig = 'ESXI-80-000015 ESXI-80-000030'; Pci = '10.2.1' }
  'esxi-8.logs-level-global' = @{ P = 'P2'; Stig = 'ESXI-80-000235'; Pci = '10.2.1' }
  'esxi-8.logs-persistent' = @{ P = 'P0'; Stig = 'ESXI-80-000243'; Pci = '10.5.1' }
  'esxi-8.logs-remote' = @{ P = 'P0'; Stig = 'ESXI-80-000114'; Pci = '10.2.1 10.3.3' }
  'esxi-8.logs-remote-tls' = @{ P = 'P2'; Stig = 'ESXI-80-000224'; Pci = '2.2.7' }
  'esxi-8.logs-remote-tls-x509' = @{ P = 'P0'; Stig = 'ESXI-80-000234'; Pci = '2.2.7' }
  'esxi-8.memeagerzero' = @{ P = 'P0'; Stig = 'ESXI-80-000225'; Pci = '3.6.1' }
  'esxi-8.network-bpdu' = @{ P = 'P2'; Stig = 'ESXI-80-000215'; Pci = 'N/A' }
  'esxi-8.network-dvfilter' = @{ P = 'P2'; Stig = 'ESXI-80-000219'; Pci = 'N/A' }
  'esxi-8.network-reject-forged-transmit-standardswitch' = @{ P = 'P1 Upon Feature Enablement'; Stig = 'ESXI-80-000216'; Pci = '1.4.3' }
  'esxi-8.network-reject-mac-changes-standardswitch' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'ESXI-80-000217'; Pci = '1.4.3' }
  'esxi-8.network-reject-promiscuous-mode-standardswitch' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'ESXI-80-000218'; Pci = '1.4.5' }
  'esxi-8.network-vgt' = @{ P = 'P2'; Stig = 'ESXI-80-000220'; Pci = 'N/A' }
  'esxi-8.secureboot' = @{ P = 'P0'; Stig = 'ESXI-80-000094'; Pci = '5.2.3' }
  'esxi-8.secureboot-enforcement' = @{ P = 'P0'; Stig = 'ESXI-80-000085'; Pci = '5.2.3' }
  'esxi-8.shell-interactive-timeout' = @{ P = 'P0'; Stig = 'ESXI-80-000068'; Pci = '8.2.8' }
  'esxi-8.shell-timeout' = @{ P = 'P0'; Stig = 'ESXI-80-000195'; Pci = '8.2.8' }
  'esxi-8.shell-warning' = @{ P = 'P2'; Stig = 'ESXI-80-000222'; Pci = 'N/A' }
  'esxi-8.ssh-fips' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000014'; Pci = '2.2.7 8.3.2' }
  'esxi-8.ssh-fips-ciphers' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000187'; Pci = '2.2.7 8.3.2' }
  'esxi-8.ssh-gateway-ports' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000207'; Pci = 'N/A' }
  'esxi-8.ssh-host-based-auth' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000202'; Pci = 'N/A' }
  'esxi-8.ssh-idle-timeout-count' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000210'; Pci = '8.2.8' }
  'esxi-8.ssh-idle-timeout-interval' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000211'; Pci = '8.2.8' }
  'esxi-8.ssh-login-banner' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000192'; Pci = 'N/A' }
  'esxi-8.ssh-rhosts' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000052'; Pci = 'N/A' }
  'esxi-8.ssh-stream-local-forwarding' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'N/A'; Pci = 'N/A' }
  'esxi-8.ssh-tcp-forwarding' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000230'; Pci = 'N/A' }
  'esxi-8.ssh-tunnels' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000209'; Pci = 'N/A' }
  'esxi-8.ssh-user-environment' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000204'; Pci = 'N/A' }
  'esxi-8.supported' = @{ P = 'P0'; Stig = 'ESXI-80-000221'; Pci = '6.3.3' }
  'esxi-8.timekeeping-services' = @{ P = 'P0'; Stig = 'ESXI-80-000124'; Pci = '10.6.1' }
  'esxi-8.timekeeping-sources' = @{ P = 'P0'; Stig = 'ESXI-80-000124'; Pci = '10.6.1 10.6.2' }
  'esxi-8.tls-profile' = @{ P = 'P0'; Stig = 'ESXI-80-000247'; Pci = '2.2.7 4.2.1 8.3.2' }
  'esxi-8.tls-protocols' = @{ P = 'P2'; Stig = 'ESXI-80-000161'; Pci = '2.2.7 4.2.1 8.3.2' }
  'esxi-8.tpm-configuration' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'ESXI-80-000238'; Pci = '5.2.3' }
  'esxi-8.transparent-page-sharing' = @{ P = 'P2'; Stig = 'ESXI-80-000213'; Pci = 'N/A' }
  'esxi-8.updates' = @{ P = 'P0'; Stig = 'ESXI-80-000221'; Pci = '6.3.3' }
  'esxi-8.vib-acceptance-level-supported' = @{ P = 'P2'; Stig = 'ESXI-80-000133'; Pci = '5.2.3' }
  'esxi-8.vib-trusted-binaries' = @{ P = 'P0'; Stig = 'ESXI-80-000244'; Pci = '5.2.3' }
  'esxi-8.vmk-management' = @{ P = 'P2'; Stig = 'ESXI-80-000198'; Pci = 'N/A' }
  'guest-8.secure-boot' = @{ P = 'P0'; Stig = 'N/A'; Pci = '5.2.3' }
  'guest-8.tools-add-feature' = @{ P = 'P0'; Stig = 'N/A'; Pci = 'N/A' }
  'guest-8.tools-allow-transforms' = @{ P = 'P2'; Stig = 'N/A'; Pci = 'N/A' }
  'guest-8.tools-deactivate-appinfo' = @{ P = 'P0'; Stig = 'N/A'; Pci = '1.4.5' }
  'guest-8.tools-deactivate-containerinfo' = @{ P = 'P0'; Stig = 'N/A'; Pci = '1.4.5' }
  'guest-8.tools-deactivate-guestoperations' = @{ P = 'Advanced'; Stig = 'N/A'; Pci = 'N/A' }
  'guest-8.tools-deactivate-gueststoreupgrade' = @{ P = 'P0'; Stig = 'N/A'; Pci = 'N/A' }
  'guest-8.tools-deactivate-servicediscovery' = @{ P = 'P0'; Stig = 'N/A'; Pci = '1.4.5' }
  'guest-8.tools-enable-logging' = @{ P = 'P2'; Stig = 'N/A'; Pci = '10.2.1' }
  'guest-8.tools-enable-syslog' = @{ P = 'P0'; Stig = 'N/A'; Pci = '10.2.1 10.3.3' }
  'guest-8.tools-globalconf' = @{ P = 'P2'; Stig = 'N/A'; Pci = 'N/A' }
  'guest-8.tools-prevent-recustomization' = @{ P = 'P0'; Stig = 'N/A'; Pci = 'N/A' }
  'guest-8.tools-remove-feature' = @{ P = 'P0'; Stig = 'N/A'; Pci = 'N/A' }
  'guest-8.tools-updates' = @{ P = 'P0'; Stig = 'N/A'; Pci = '6.3.3' }
  'guest-8.tools-upgrade' = @{ P = 'P0'; Stig = 'N/A'; Pci = 'N/A' }
  'guest-8.virtual-hardware' = @{ P = 'P0'; Stig = 'N/A'; Pci = 'N/A' }
  'vcenter-8.administration-client-session-timeout' = @{ P = 'P0'; Stig = 'VCSA-80-000089'; Pci = '8.2.8' }
  'vcenter-8.administration-failed-login-interval' = @{ P = 'P1'; Stig = 'VCSA-80-000145'; Pci = '8.3.4' }
  'vcenter-8.administration-login-message-details' = @{ P = 'P1'; Stig = 'VCSA-80-000024'; Pci = 'N/A' }
  'vcenter-8.administration-login-message-enable' = @{ P = 'P1'; Stig = 'VCSA-80-000024'; Pci = 'N/A' }
  'vcenter-8.administration-login-message-text' = @{ P = 'P1'; Stig = 'VCSA-80-000024'; Pci = 'N/A' }
  'vcenter-8.administration-sso-groups' = @{ P = 'P0'; Stig = 'VCSA-80-000298'; Pci = 'N/A' }
  'vcenter-8.administration-sso-lockout-policy-max-attempts' = @{ P = 'P2'; Stig = 'VCSA-80-000023'; Pci = '8.3.4' }
  'vcenter-8.administration-sso-lockout-policy-unlock-time' = @{ P = 'P0'; Stig = 'VCSA-80-000266'; Pci = '8.3.4' }
  'vcenter-8.administration-sso-password-lifetime' = @{ P = 'P1'; Stig = 'VCSA-80-000079'; Pci = '8.3.9' }
  'vcenter-8.administration-sso-password-policy' = @{ P = 'P1'; Stig = 'VCSA-80-000069 VCSA-80-000071 VCSA-80-000072 VCSA-80-000073 VCSA-80-000074'; Pci = '8.3.1 8.3.6' }
  'vcenter-8.administration-sso-password-reuse' = @{ P = 'P2'; Stig = 'VCSA-80-000070'; Pci = '8.3.7' }
  'vcenter-8.etc-issue' = @{ P = 'P1'; Stig = 'PHTN-40-000005'; Pci = 'N/A' }
  'vcenter-8.events-database-retention' = @{ P = 'P2'; Stig = 'VCSA-80-000293'; Pci = '10.5.1' }
  'vcenter-8.events-remote-logging' = @{ P = 'P2'; Stig = 'VCSA-80-000280'; Pci = '10.2.1 10.3.3' }
  'vcenter-8.fips-enable' = @{ P = 'Advanced'; Stig = 'VCSA-80-000077'; Pci = '2.2.7 4.2.1 8.3.2' }
  'vcenter-8.logs-level-global' = @{ P = 'P2'; Stig = 'VCSA-80-000034'; Pci = '10.2.1 10.3.3' }
  'vcenter-8.network-mac-learning' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'N/A'; Pci = '1.4.5' }
  'vcenter-8.network-reject-forged-transmit-dvportgroup' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCSA-80-000268'; Pci = '1.4.3' }
  'vcenter-8.network-reject-mac-changes-dvportgroup' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCSA-80-000269'; Pci = '1.4.3' }
  'vcenter-8.network-reject-promiscuous-mode-dvportgroup' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCSA-80-000270'; Pci = '1.4.5' }
  'vcenter-8.network-reset-port' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCSA-80-000302'; Pci = 'N/A' }
  'vcenter-8.network-restrict-discovery-protocol' = @{ P = 'P1 Upon Feature Enablement'; Stig = 'VCSA-80-000299'; Pci = '1.4.5' }
  'vcenter-8.network-restrict-netflow-usage' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCSA-80-000271'; Pci = '1.4.5' }
  'vcenter-8.network-restrict-port-level-overrides' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCSA-80-000301'; Pci = 'N/A' }
  'vcenter-8.network-restrict-port-mirroring' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCSA-80-000300'; Pci = '1.4.5' }
  'vcenter-8.network-vgt' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCSA-80-000273'; Pci = 'N/A' }
  'vcenter-8.supported' = @{ P = 'P2'; Stig = 'N/A'; Pci = '6.3.3' }
  'vcenter-8.tls-profile' = @{ P = 'P0'; Stig = 'VCSA-80-000009'; Pci = '2.2.7 4.2.1 8.3.2' }
  'vcenter-8.vami-access-ssh' = @{ P = 'P2'; Stig = 'VCSA-80-000303'; Pci = 'N/A' }
  'vcenter-8.vami-administration-password-expiration' = @{ P = 'P0'; Stig = 'N/A'; Pci = 'N/A' }
  'vcenter-8.vami-backup' = @{ P = 'P0'; Stig = 'VCSA-80-000292'; Pci = 'N/A' }
  'vcenter-8.vami-firewall-restrict-access' = @{ P = 'P0'; Stig = 'N/A'; Pci = '1.3.1 1.4.1 1.4.2 1.4.4' }
  'vcenter-8.vami-syslog' = @{ P = 'P0'; Stig = 'VCSA-80-000148'; Pci = '10.2.1 10.3.3' }
  'vcenter-8.vami-time' = @{ P = 'P0'; Stig = 'VCSA-80-000158'; Pci = '10.6.1 10.6.2' }
  'vcenter-8.vami-updates' = @{ P = 'P0'; Stig = 'N/A'; Pci = '6.3.3' }
  'vcenter-8.vpxuser-rotation' = @{ P = 'P2'; Stig = 'VCSA-80-000275'; Pci = 'N/A' }
  'vm-8.deactivate-console-copy' = @{ P = 'P2'; Stig = 'VMCH-80-000189'; Pci = '3.4.2' }
  'vm-8.deactivate-console-paste' = @{ P = 'P2'; Stig = 'VMCH-80-000192'; Pci = '3.4.2' }
  'vm-8.deactivate-disk-shrinking-shrink' = @{ P = 'P2'; Stig = 'VMCH-80-000193'; Pci = 'N/A' }
  'vm-8.deactivate-disk-shrinking-wiper' = @{ P = 'P2'; Stig = 'VMCH-80-000194'; Pci = 'N/A' }
  'vm-8.deactivate-non-essential-3d-features' = @{ P = 'P2'; Stig = 'VMCH-80-000202'; Pci = 'N/A' }
  'vm-8.dvfilter' = @{ P = 'P2'; Stig = 'VMCH-80-000200'; Pci = 'N/A' }
  'vm-8.efi-boot-types' = @{ P = 'Advanced'; Stig = 'N/A'; Pci = 'N/A' }
  'vm-8.ft-encrypted' = @{ P = 'P1'; Stig = 'VMCH-80-000204'; Pci = '2.2.7 4.2.1' }
  'vm-8.isolation-device-connectable-deactivate' = @{ P = 'P2'; Stig = 'VMCH-80-000197'; Pci = 'N/A' }
  'vm-8.isolation-tools-dnd-deactivate' = @{ P = 'P2'; Stig = 'VMCH-80-000191'; Pci = 'N/A' }
  'vm-8.limit-console-connections' = @{ P = 'P0'; Stig = 'VMCH-80-000195'; Pci = 'N/A' }
  'vm-8.limit-setinfo-size' = @{ P = 'P2'; Stig = 'VMCH-80-000196'; Pci = 'N/A' }
  'vm-8.log-enable' = @{ P = 'P2'; Stig = 'VMCH-80-000207'; Pci = '10.5.1' }
  'vm-8.log-retention' = @{ P = 'P2'; Stig = 'VMCH-80-000206'; Pci = '10.5.1' }
  'vm-8.log-rotation-size' = @{ P = 'P2'; Stig = 'VMCH-80-000205'; Pci = '10.5.1' }
  'vm-8.pci-passthrough' = @{ P = 'P0'; Stig = 'VMCH-80-000214'; Pci = 'N/A' }
  'vm-8.remove-unnecessary-devices' = @{ P = 'P0'; Stig = 'VMCH-80-000209 VMCH-80-000210 VMCH-80-000211 VMCH-80-000212 VMCH-80-000213 VMCH-80-000214'; Pci = 'N/A' }
  'vm-8.restrict-host-info' = @{ P = 'P2'; Stig = 'VMCH-80-000198'; Pci = '1.4.5' }
  'vm-8.transparentpagesharing-inter-vm-enabled' = @{ P = 'P2'; Stig = 'VMCH-80-000199'; Pci = 'N/A' }
  'vm-8.vmotion-encrypted' = @{ P = 'P1'; Stig = 'VMCH-80-000203'; Pci = '2.2.7 4.2.1' }
  'vm-8.vmrc-lock' = @{ P = 'P0'; Stig = 'VMCH-80-000201'; Pci = 'N/A' }
  'vsan-8.data-at-rest' = @{ P = 'P0'; Stig = 'N/A'; Pci = '3.3.2 3.3.3 3.5.1' }
  'vsan-8.data-in-transit' = @{ P = 'P0'; Stig = 'N/A'; Pci = '3.3.2 3.3.3 3.5.1' }
  'vsan-8.file-services-access-control-nfs' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'N/A'; Pci = '3.3.2 3.3.3 3.5.1' }
  'vsan-8.file-services-authentication-smb' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'N/A'; Pci = '3.6.1' }
  'vsan-8.force-provisioning' = @{ P = 'P2'; Stig = 'N/A'; Pci = 'N/A' }
  'vsan-8.iscsi-mutual-chap' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'N/A'; Pci = '3.6.1' }
  'vsan-8.object-checksum' = @{ P = 'P2'; Stig = 'N/A'; Pci = 'N/A' }
  'vsan-8.operations-reserve' = @{ P = 'P0'; Stig = 'N/A'; Pci = 'N/A' }
}
$HostAdv = @(
  @{ Id = 'esxi-8.account-auto-unlock-time'; Name = 'Security.AccountUnlockTime'; Base = '900'; Cmp = 'eq' }
  @{ Id = 'esxi-8.account-lockout'; Name = 'Security.AccountLockFailures'; Base = '5'; Stig = '3'; Cmp = 'le' }
  @{ Id = 'esxi-8.account-password-history'; Name = 'Security.PasswordHistory'; Base = '5'; Cmp = 'ge' }
  @{ Id = 'esxi-8.account-password-max-days'; Name = 'Security.PasswordMaxDays'; Base = '9999'; Stig = '90'; Pci = '90'; Cmp = 'le' }
  @{ Id = 'esxi-8.account-password-policies'; Name = 'Security.PasswordQualityControl'; Base = 'similar=deny retry=3 min=disabled,disabled,disabled,disabled,15 max=64'; Cmp = 'eq' }
  @{ Id = 'esxi-8.api-soap-timeout'; Name = 'Config.HostAgent.vmacore.soap.sessionTimeout'; Base = '10'; Cmp = 'le-nonzero' }
  @{ Id = 'esxi-8.cpu-hyperthread-warning'; Name = 'UserVars.SuppressHyperthreadWarning'; Base = '0'; Cmp = 'eq' }
  @{ Id = 'esxi-8.dcui-timeout'; Name = 'UserVars.DcuiTimeOut'; Base = '600'; Cmp = 'le-nonzero' }
  @{ Id = 'esxi-8.deactivate-mob'; Name = 'Config.HostAgent.plugins.solo.enableMob'; Base = 'False'; Cmp = 'eq' }
  @{ Id = 'esxi-8.host-client-session-timeout'; Name = 'UserVars.HostClientSessionTimeout'; Base = '900'; Cmp = 'le-nonzero' }
  @{ Id = 'esxi-8.hw-virtual-nic'; Name = 'Net.BMCNetworkEnable'; Base = '0'; Cmp = 'eq' }
  @{ Id = 'esxi-8.lockdown-dcui-access'; Name = 'DCUI.Access'; Base = 'root'; Cmp = 'eq' }
  @{ Id = 'esxi-8.logs-audit-local'; Name = 'Syslog.global.auditRecord.storageEnable'; Base = 'True'; Cmp = 'eq' }
  @{ Id = 'esxi-8.logs-audit-local-capacity'; Name = 'Syslog.global.auditRecord.storageCapacity'; Base = '100'; Cmp = 'ge' }
  @{ Id = 'esxi-8.logs-audit-remote'; Name = 'Syslog.global.auditRecord.remoteEnable'; Base = 'True'; Cmp = 'eq' }
  @{ Id = 'esxi-8.logs-level'; Name = 'Config.HostAgent.log.level'; Base = 'info'; Cmp = 'eq' }
  @{ Id = 'esxi-8.logs-level-global'; Name = 'Syslog.global.logLevel'; Base = 'error'; Cmp = 'eq' }
  @{ Id = 'esxi-8.logs-remote-tls'; Name = 'Syslog.global.certificate.checkSSLCerts'; Base = 'True'; Cmp = 'eq' }
  @{ Id = 'esxi-8.logs-remote-tls-x509'; Name = 'Syslog.global.certificate.strictX509Compliance'; Base = 'True'; Cmp = 'eq' }
  @{ Id = 'esxi-8.memeagerzero'; Name = 'Mem.MemEagerZero'; Base = '1'; Cmp = 'eq' }
  @{ Id = 'esxi-8.network-bpdu'; Name = 'Net.BlockGuestBPDU'; Base = '1'; Cmp = 'eq' }
  @{ Id = 'esxi-8.shell-interactive-timeout'; Name = 'UserVars.ESXiShellInteractiveTimeOut'; Base = '900'; Cmp = 'le-nonzero' }
  @{ Id = 'esxi-8.shell-timeout'; Name = 'UserVars.ESXiShellTimeOut'; Base = '600'; Cmp = 'le-nonzero' }
  @{ Id = 'esxi-8.shell-warning'; Name = 'UserVars.SuppressShellWarning'; Base = '0'; Cmp = 'eq' }
  @{ Id = 'esxi-8.tls-protocols'; Name = 'UserVars.ESXiVPsDisabledProtocols'; Base = 'sslv3,tlsv1,tlsv1.1'; Cmp = 'eq' }
  @{ Id = 'esxi-8.transparent-page-sharing'; Name = 'Mem.ShareForceSalting'; Base = '2'; Cmp = 'eq' }
  @{ Id = 'esxi-8.vib-trusted-binaries'; Name = 'VMkernel.Boot.execInstalledOnly'; Base = 'True'; Cmp = 'eq' }
)
$HostReview = @(
  @{ Id = 'esxi-8.annotations-welcomemessage'; Name = 'Annotations.WelcomeMessage' }
  @{ Id = 'esxi-8.etc-issue'; Name = 'Config.Etc.issue' }
  @{ Id = 'esxi-8.logs-remote'; Name = 'Syslog.global.logHost' }
  @{ Id = 'esxi-8.network-dvfilter'; Name = 'Net.DVFilterBindIpAddress' }
)
$SshCfg = @(
  @{ Id = 'esxi-8.ssh-fips-ciphers'; Name = 'ciphers'; Base = 'aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes192-ctr,aes128-ctr'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-gateway-ports'; Name = 'gatewayports'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-host-based-auth'; Name = 'hostbasedauthentication'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-idle-timeout-count'; Name = 'clientalivecountmax'; Base = '3'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-idle-timeout-interval'; Name = 'clientaliveinterval'; Base = '200'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-login-banner'; Name = 'banner'; Base = '/etc/issue'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-rhosts'; Name = 'ignorerhosts'; Base = 'yes'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-stream-local-forwarding'; Name = 'allowstreamlocalforwarding'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-tcp-forwarding'; Name = 'allowtcpforwarding'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-tunnels'; Name = 'permittunnel'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esxi-8.ssh-user-environment'; Name = 'permituserenvironment'; Base = 'no'; Cmp = 'eq' }
)
$VcAdv = @(
  @{ Id = 'vcenter-8.events-remote-logging'; Name = 'vpxd.event.syslog.enabled'; Base = 'true'; Cmp = 'eq' }
  @{ Id = 'vcenter-8.logs-level-global'; Name = 'config.log.level'; Base = 'info'; Cmp = 'eq' }
  @{ Id = 'vcenter-8.vpxuser-rotation'; Name = 'VirtualCenter.VimPasswordExpirationInDays'; Base = '30'; Cmp = 'eq' }
)
$VmAdv = @(
  @{ Id = 'vm-8.deactivate-console-copy'; Name = 'isolation.tools.copy.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.deactivate-console-paste'; Name = 'isolation.tools.paste.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.deactivate-disk-shrinking-shrink'; Name = 'isolation.tools.diskShrink.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.deactivate-disk-shrinking-wiper'; Name = 'isolation.tools.diskWiper.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.deactivate-non-essential-3d-features'; Name = 'mks.enable3d'; Base = 'FALSE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.isolation-device-connectable-deactivate'; Name = 'isolation.device.connectable.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.isolation-tools-dnd-deactivate'; Name = 'isolation.tools.dnd.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.limit-console-connections'; Name = 'RemoteDisplay.maxConnections'; Base = '1'; Cmp = 'eq'; AbsentOk = $false }
  @{ Id = 'vm-8.limit-setinfo-size'; Name = 'tools.setInfo.sizeLimit'; Base = '1048576'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.log-retention'; Name = 'log.keepOld'; Base = '10'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.log-rotation-size'; Name = 'log.rotateSize'; Base = '2048000'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.restrict-host-info'; Name = 'tools.guestlib.enableHostInfo'; Base = 'FALSE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-8.vmrc-lock'; Name = 'tools.guest.desktop.autolock'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $false }
)
$SsoStig = @{ MaxAttempts = '3'; Lifetime = '90' }
$SsoPci = @{ Lifetime = '90' }
$VdsIds = @('vcenter-8.network-mac-learning', 'vcenter-8.network-reject-forged-transmit-dvportgroup', 'vcenter-8.network-reject-mac-changes-dvportgroup', 'vcenter-8.network-reject-promiscuous-mode-dvportgroup', 'vcenter-8.network-reset-port', 'vcenter-8.network-restrict-discovery-protocol', 'vcenter-8.network-restrict-netflow-usage', 'vcenter-8.network-restrict-port-level-overrides', 'vcenter-8.network-restrict-port-mirroring', 'vcenter-8.network-vgt')
$ExtraDevices = 'VirtualFloppy|VirtualSerialPort|VirtualParallelPort|VirtualUSBController|VirtualUSBXHCIController|VirtualHdAudioCard|VirtualEnsoniq1371|VirtualAHCIController|VirtualCdrom'
$Manual = @('design-8.administration-client-plugins', 'design-8.boot-device', 'design-8.centralized-authentication', 'design-8.enable-vsphere-drs', 'design-8.enable-vsphere-ha', 'design-8.evc', 'design-8.hardware-physical-security', 'design-8.naming', 'design-8.native-key-provider', 'design-8.network-isolation-management', 'design-8.network-isolation-vmotion', 'design-8.network-isolation-vsan', 'design-8.network-isolation-vsan-iscsi-target', 'design-8.network-nioc', 'design-8.network-reserved-vlan', 'design-8.network-untagged-traffic', 'design-8.storage-fabric-isolation', 'design-8.storage-lun-masking', 'design-8.vcsa-firewall', 'hw-8.hardware-cpu-amd-sev-es', 'hw-8.hardware-cpu-intel-sgx', 'hw-8.hardware-cpu-intel-txt', 'hw-8.hardware-firmware', 'hw-8.hardware-ports', 'hw-8.hardware-secure-boot', 'hw-8.management-controller-oob-ad', 'hw-8.management-controller-oob-nic', 'hw-8.management-controller-security', 'hw-8.management-controller-timekeeping', 'guest-8.tools-add-feature', 'guest-8.tools-allow-transforms', 'guest-8.tools-deactivate-appinfo', 'guest-8.tools-deactivate-containerinfo', 'guest-8.tools-deactivate-guestoperations', 'guest-8.tools-deactivate-gueststoreupgrade', 'guest-8.tools-deactivate-servicediscovery', 'guest-8.tools-enable-logging', 'guest-8.tools-enable-syslog', 'guest-8.tools-globalconf', 'guest-8.tools-prevent-recustomization', 'guest-8.tools-remove-feature', 'guest-8.tools-upgrade', 'vcenter-8.administration-client-session-timeout', 'vcenter-8.administration-login-message-details', 'vcenter-8.administration-login-message-enable', 'vcenter-8.administration-login-message-text', 'vcenter-8.administration-sso-groups', 'vcenter-8.events-database-retention', 'vcenter-8.fips-enable', 'vcenter-8.tls-profile', 'vsan-8.data-at-rest', 'vsan-8.data-in-transit', 'vsan-8.file-services-access-control-nfs', 'vsan-8.file-services-authentication-smb', 'vsan-8.force-provisioning', 'vsan-8.iscsi-mutual-chap', 'vsan-8.object-checksum', 'vsan-8.operations-reserve')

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
  # services that should be stopped and set to start manually
  foreach ($s in @(@('esxi-8.deactivate-ssh','TSM-SSH'), @('esxi-8.deactivate-shell','TSM'), @('esxi-8.deactivate-slp','slpd'), @('esxi-8.deactivate-cim','sfcbd-watchdog'), @('esxi-8.deactivate-snmp','snmpd'))) {
    $x = $svcs | Where-Object Key -eq $s[1]
    if (-not $x) { Add-Result $s[0] $n 'ESXi' "service $($s[1])" 'stopped, manual' 'not installed' 'Pass'; continue }
    Add-Result $s[0] $n 'ESXi' "service $($s[1])" 'stopped, manual' "running=$($x.Running), policy=$($x.Policy)" (Get-PF (-not $x.Running -and $x.Policy -eq 'off'))
  }
  # time
  $ntp = $svcs | Where-Object Key -eq 'ntpd'; $ptp = $svcs | Where-Object Key -eq 'ptpd'
  $t = ($ntp -and $ntp.Running -and $ntp.Policy -eq 'on') -or ($ptp -and $ptp.Running -and $ptp.Policy -eq 'on')
  Add-Result 'esxi-8.timekeeping-services' $n 'ESXi' 'ntpd / ptpd' 'running, starts with host' "ntpd running=$($ntp.Running) policy=$($ntp.Policy)" (Get-PF $t)
  $srv = @(Get-VMHostNtpServer -VMHost $h)
  $st = if ($srv.Count -ge 4) { 'Pass' } elseif ($srv.Count -in 0, 2) { 'Fail' } else { 'Review' }
  Add-Result 'esxi-8.timekeeping-sources' $n 'ESXi' 'NTP sources' '4 or more, never exactly 2' ($srv -join ', ') $st "$($srv.Count) source(s)"
  # SSH daemon: scored only while SSH is enabled or running; otherwise recorded as N/A
  if ($esx) {
    try {
      $cfg = $esx.system.ssh.server.config.list.Invoke()
      foreach ($c in $SshCfg) {
        $v = ($cfg | Where-Object Key -eq $c.Name).Value
        if ($sshOn) { Test-Setting $c $n 'ESXi' $v ($null -ne $v) }
        else { Add-Result $c.Id $n 'ESXi' "sshd $($c.Name)" $c.Base $v 'N/A' 'SSH is off; value recorded only' }
      }
      $f = $esx.system.security.fips140.ssh.get.Invoke().Enabled
      Add-Result 'esxi-8.ssh-fips' $n 'ESXi' 'sshd FIPS 140 mode' 'true' $f $(if ($sshOn) { Get-PF (Test-Value $f 'true' 'eq') } else { 'N/A' })
    } catch { Add-Result 'esxi-8.ssh-fips' $n 'ESXi' 'sshd configuration' 'readable' $_.Exception.Message 'Review' }
    $acc = $esx.system.account.list.Invoke()
    $d = ($acc | Where-Object UserID -eq 'dcui').Shellaccess
    Add-Result 'esxi-8.account-dcui' $n 'ESXi' 'dcui shell access' 'false' $d (Get-PF (Test-Value $d 'false' 'eq'))
    $vp = ($acc | Where-Object UserID -eq 'vpxuser').Shellaccess
    Add-Result 'esxi-8.account-vpxuser' $n 'ESXi' 'vpxuser shell access' 'false (Advanced, not on VCF)' $vp $(if (Test-Value $vp 'false' 'eq') { 'Pass' } else { 'Review' })
    $k = $esx.system.settings.kernel.list.Invoke()
    $hw = ($k | Where-Object Name -eq 'disableHwrng').Configured; $es = ($k | Where-Object Name -eq 'entropySources').Configured
    Add-Result 'esxi-8.entropy' $n 'ESXi' 'disableHwrng / entropySources' 'FALSE / 0' "$hw / $es" (Get-PF ((Test-Value $hw 'false' 'eq') -and (Test-Value $es '0' 'eq')))
    $sl = $esx.system.syslog.config.get.Invoke()
    Add-Result 'esxi-8.logs-persistent' $n 'ESXi' 'local log output' 'persistent location' "$($sl.LocalLogOutput) (persistent=$($sl.LocalLogOutputIsPersistent))" (Get-PF (Test-Value $sl.LocalLogOutputIsPersistent 'true' 'eq'))
    Add-Result 'esxi-8.logs-audit-persistent' $n 'ESXi' 'audit record directory' 'persistent location' "$($adv['Syslog.global.auditRecord.storageDirectory'])" $(if (Test-Value $sl.LocalLogOutputIsPersistent 'true' 'eq') { 'Review' } else { 'Fail' }) 'Confirm the directory is on persistent storage'
    try { $lf = $esx.system.syslog.config.logfilter.get.Invoke().LogFilteringEnabled; Add-Result 'esxi-8.logs-filter' $n 'ESXi' 'log filtering' 'false' $lf (Get-PF (Test-Value $lf 'false' 'eq')) } catch { }
    try { $tp = $esx.system.tls.server.get.Invoke().Profile; Add-Result 'esxi-8.tls-profile' $n 'ESXi' 'TLS server profile' 'NIST_2024' $tp (Get-PF (Test-Value $tp 'NIST_2024' 'eq')) } catch { }
    $lvl = $esx.software.acceptance.get.Invoke()
    Add-Result 'esxi-8.vib-acceptance-level-supported' $n 'ESXi' 'image acceptance level' 'PartnerSupported or higher' $lvl (Get-PF ($lvl -ne 'CommunitySupported'))
    $community = $esx.software.vib.list.Invoke() | Where-Object AcceptanceLevel -eq 'CommunitySupported' | ForEach-Object Name
    if ($community) { Add-Result 'esxi-8.vib-acceptance-level-supported' $n 'ESXi' 'installed CommunitySupported VIBs' 'none' ($community -join ', ') 'Fail' }
    # TPM-dependent controls: only meaningful on hosts with a TPM
    $tpm = [bool]$view.Capability.TpmSupported
    Add-Result 'hw-8.hardware-tpm' $n 'ESXi' 'TPM' 'TPM 2.0 present and enabled' "supported=$($view.Capability.TpmSupported) version=$($view.Capability.TpmVersion)" (Get-PF ($tpm -and "$($view.Capability.TpmVersion)" -like '2*'))
    $enc = $esx.system.settings.encryption.get.Invoke()
    if ($tpm) {
      Add-Result 'esxi-8.tpm-configuration' $n 'ESXi' 'configuration encryption mode' 'TPM' $enc.Mode (Get-PF (Test-Value $enc.Mode 'TPM' 'eq'))
      Add-Result 'esxi-8.secureboot-enforcement' $n 'ESXi' 'require Secure Boot' 'true' $enc.RequireSecureBoot (Get-PF (Test-Value $enc.RequireSecureBoot 'true' 'eq'))
      try { $kp = $esx.system.security.keypersistence.get.Invoke().Enabled; Add-Result 'esxi-8.key-persistence' $n 'ESXi' 'key persistence' 'false' $kp (Get-PF (Test-Value $kp 'false' 'eq')) } catch { }
    } else {
      foreach ($id in 'esxi-8.tpm-configuration', 'esxi-8.secureboot-enforcement', 'esxi-8.key-persistence') { Add-Result $id $n 'ESXi' 'TPM feature' 'TPM 2.0 present' 'no TPM' 'N/A' 'No TPM: see hw-8.hardware-tpm' }
    }
  }
  Add-Result 'esxi-8.secureboot' $n 'ESXi' 'UEFI Secure Boot' 'True' $view.Capability.UefiSecureBoot (Get-PF ($view.Capability.UefiSecureBoot -eq $true))
  # lockdown
  $ham = Get-View $view.ConfigManager.HostAccessManager
  Add-Result 'esxi-8.lockdown-mode' $n 'ESXi' 'lockdown mode' 'lockdownNormal' $ham.LockdownMode $(if ($ham.LockdownMode -eq 'lockdownNormal') { 'Pass' } elseif ($ham.LockdownMode -eq 'lockdownStrict') { 'Review' } else { 'Fail' })
  $exu = @($ham.QueryLockdownExceptions())
  Add-Result 'esxi-8.lockdown-exception-users' $n 'ESXi' 'exception users' 'empty, or documented' ($exu -join ', ') $(if ($exu.Count) { 'Review' } else { 'Pass' })
  # firewall
  $fp = Get-VMHostFirewallDefaultPolicy -VMHost $h
  Add-Result 'esxi-8.firewall-incoming-default' $n 'ESXi' 'firewall default policy' 'block in and out' "in=$($fp.IncomingEnabled) out=$($fp.OutgoingEnabled)" (Get-PF (-not $fp.IncomingEnabled -and -not $fp.OutgoingEnabled))
  $open = Get-VMHostFirewallException -VMHost $h | Where-Object { $_.Enabled -and $_.ExtensionData.AllowedHosts.AllIP } | ForEach-Object Name
  Add-Result 'esxi-8.firewall-restrict-access' $n 'ESXi' 'enabled rules open to any IP' 'none' ($open -join ', ') $(if ($open) { 'Review' } else { 'Pass' }) "$(@($open).Count) rule(s) allow all addresses"
  # standard switches: scored only when they exist
  $std = @(Get-VirtualSwitch -VMHost $h -Standard)
  if (-not $std) { foreach ($id in 'esxi-8.network-reject-forged-transmit-standardswitch', 'esxi-8.network-reject-mac-changes-standardswitch', 'esxi-8.network-reject-promiscuous-mode-standardswitch', 'esxi-8.network-vgt') { Add-Result $id $n 'ESXi' 'standard switch' 'reject' 'no standard switches' 'N/A' } }
  foreach ($o in @($std) + @(Get-VirtualPortGroup -VMHost $h -Standard)) {
    $p = $o | Get-SecurityPolicy; $label = if ($o.PSObject.Properties['VirtualSwitchName']) { "port group $($o.Name)" } else { "vSwitch $($o.Name)" }
    Add-Result 'esxi-8.network-reject-forged-transmit-standardswitch' $n 'ESXi' $label 'Reject' $(if ($p.ForgedTransmits) { 'Accept' } else { 'Reject' }) (Get-PF (-not $p.ForgedTransmits))
    Add-Result 'esxi-8.network-reject-mac-changes-standardswitch' $n 'ESXi' $label 'Reject' $(if ($p.MacChanges) { 'Accept' } else { 'Reject' }) (Get-PF (-not $p.MacChanges))
    Add-Result 'esxi-8.network-reject-promiscuous-mode-standardswitch' $n 'ESXi' $label 'Reject' $(if ($p.AllowPromiscuous) { 'Accept' } else { 'Reject' }) (Get-PF (-not $p.AllowPromiscuous))
    if ($o.PSObject.Properties['VLanId'] -and $o.VLanId -eq 4095) { Add-Result 'esxi-8.network-vgt' $n 'ESXi' $label 'not VLAN 4095' 4095 'Review' 'Guest VLAN tagging in use: confirm it is authorised' }
  }
  $mg = Get-VMHostNetworkAdapter -VMHost $h -VMKernel | Where-Object ManagementTrafficEnabled | ForEach-Object Name
  Add-Result 'esxi-8.vmk-management' $n 'ESXi' 'vmk interfaces with management enabled' 'only the management vmk' ($mg -join ', ') $(if (@($mg).Count -le 1) { 'Pass' } else { 'Review' })
  # iSCSI: only when iSCSI adapters exist
  $hbas = @(Get-VMHostHba -VMHost $h -Type IScsi -ErrorAction SilentlyContinue)
  if (-not $hbas) { Add-Result 'esxi-8.iscsi-mutual-chap' $n 'ESXi' 'iSCSI' 'mutual CHAP' 'no iSCSI adapters' 'N/A' }
  foreach ($b in $hbas) { Add-Result 'esxi-8.iscsi-mutual-chap' $n 'ESXi' "iSCSI $($b.Device)" 'mutual CHAP required' $b.ChapType (Get-PF ($b.ChapType -eq 'Required')) }
  # Active Directory: only when joined
  $au = Get-VMHostAuthentication -VMHost $h
  Add-Result 'esxi-8.ad-auth-proxy' $n 'ESXi' 'domain membership' 'not joined, or joined through the Authentication Proxy' "$($au.Domain) $($au.DomainMembershipStatus)" $(if ($au.Domain) { 'Review' } else { 'N/A' })
  Add-Result 'esxi-8.updates' $n 'ESXi' 'version and build' 'latest available' "$($h.Version) build $($h.Build)" 'Review' 'Compare with the current release on the audit date'
  Add-Result 'esxi-8.supported' $n 'ESXi' 'version' 'within general support' $h.Version 'Review'

}

# ---------------------------------------------------------------- vCenter
$vcMap = Get-AdvMap $vc
foreach ($c in $VcAdv) { Test-Setting $c $vc.Name 'vCenter' $vcMap[$c.Name] ($vcMap.ContainsKey($c.Name)) }
$vn = $vc.Name
Add-Result 'vcenter-8.etc-issue' $vn 'vCenter' 'SSH banner (etc.issue)' 'organisation banner' ((("$($vcMap['etc.issue'])") -split "`n")[0]) $(if ("$($vcMap['etc.issue'])" -match 'VMware vCenter Server') { 'Fail' } else { 'Review' }) 'The default banner discloses version and build'
Add-Result 'vcenter-8.supported' $vn 'vCenter' 'version' 'within general support' "$($vc.Version) build $($vc.Build)" 'Review'
Add-Result 'vcenter-8.vami-updates' $vn 'vCenter' 'version and build' 'latest available' "$($vc.Version) build $($vc.Build)" 'Review'

# Single Sign-On policy (needs VMware.vSphere.SsoAdmin and Connect-SsoAdminServer)
$ssoIds = 'vcenter-8.administration-sso-lockout-policy-max-attempts', 'vcenter-8.administration-failed-login-interval', 'vcenter-8.administration-sso-lockout-policy-unlock-time',
          'vcenter-8.administration-sso-password-lifetime', 'vcenter-8.administration-sso-password-reuse', 'vcenter-8.administration-sso-password-policy'
$ssoDone = $false
if (Get-Command Get-SsoLockoutPolicy -ErrorAction SilentlyContinue) {
  try {
    $lp = Get-SsoLockoutPolicy -ErrorAction Stop; $pp = Get-SsoPasswordPolicy -ErrorAction Stop
    $ma = @{ Id = 'vcenter-8.administration-sso-lockout-policy-max-attempts'; Name = 'MaxFailedAttempts'; Base = '5'; Stig = $SsoStig.MaxAttempts; Cmp = 'le' }
    Test-Setting $ma $vn 'vCenter' $lp.MaxFailedAttempts
    Test-Setting @{ Id = 'vcenter-8.administration-failed-login-interval'; Name = 'FailedAttemptIntervalSec'; Base = '900'; Cmp = 'ge' } $vn 'vCenter' $lp.FailedAttemptIntervalSec
    Test-Setting @{ Id = 'vcenter-8.administration-sso-lockout-policy-unlock-time'; Name = 'AutoUnlockIntervalSec'; Base = '0' } $vn 'vCenter' $lp.AutoUnlockIntervalSec
    $life = @{ Id = 'vcenter-8.administration-sso-password-lifetime'; Name = 'PasswordLifetimeDays'; Base = '9999'; Stig = $SsoStig.Lifetime; Pci = $SsoPci.Lifetime; Cmp = $(if ($Framework -eq 'Baseline') { 'eq' } else { 'le' }) }
    Test-Setting $life $vn 'vCenter' $pp.PasswordLifetimeDays
    Test-Setting @{ Id = 'vcenter-8.administration-sso-password-reuse'; Name = 'ProhibitedPreviousPasswordsCount'; Base = '5'; Cmp = 'ge' } $vn 'vCenter' $pp.ProhibitedPreviousPasswordsCount
    Add-Result 'vcenter-8.administration-sso-password-policy' $vn 'vCenter' 'password length' 'minimum 15, maximum 64' "min $($pp.MinLength), max $($pp.MaxLength)" (Get-PF ($pp.MinLength -ge 15 -and $pp.MaxLength -ge 64))
    $ssoDone = $true
  } catch { }
}
if (-not $ssoDone) { foreach ($id in $ssoIds) { Add-Result $id $vn 'vCenter' 'SSO policy' 'see article' 'SSO admin connection not available' 'Manual' 'Run Connect-SsoAdminServer to automate' } }

# Appliance (VAMI) settings (needs Connect-CisServer)
$cisIds = 'vcenter-8.vami-access-ssh', 'vcenter-8.vami-administration-password-expiration', 'vcenter-8.vami-backup', 'vcenter-8.vami-firewall-restrict-access', 'vcenter-8.vami-syslog', 'vcenter-8.vami-time'
if ($global:DefaultCisServers) {
  function Get-Cis($svc) { try { Get-CisService -Name $svc -ErrorAction Stop } catch { $null } }
  $s = Get-Cis 'com.vmware.appliance.access.ssh'; if ($s) { $v = $s.get(); Add-Result 'vcenter-8.vami-access-ssh' $vn 'vCenter' 'appliance SSH' 'off (VCF needs it on)' $v (Get-PF (-not $v)) }
  $s = Get-Cis 'com.vmware.appliance.local_accounts.policy'; if ($s) { $v = $s.get().max_days; Add-Result 'vcenter-8.vami-administration-password-expiration' $vn 'vCenter' 'root password max days' 'no forced expiry (baseline); 90 under STIG/PCI' $v $(if ($Framework -ne 'Baseline') { Get-PF ([int]$v -gt 0 -and [int]$v -le 90) } else { 'Review' }) }
  $s = Get-Cis 'com.vmware.appliance.recovery.backup.schedules'; if ($s) { $v = @($s.list()); Add-Result 'vcenter-8.vami-backup' $vn 'vCenter' 'file-based backup schedules' 'at least one' $v.Count (Get-PF ($v.Count -gt 0)) }
  $s = Get-Cis 'com.vmware.appliance.networking.firewall.inbound'; if ($s) { $v = @($s.get()); Add-Result 'vcenter-8.vami-firewall-restrict-access' $vn 'vCenter' 'inbound firewall rules' 'authorised networks only' $v.Count $(if ($v.Count) { 'Review' } else { 'Fail' }) }
  $s = Get-Cis 'com.vmware.appliance.logging.forwarding'; if ($s) { $v = @($s.get()); Add-Result 'vcenter-8.vami-syslog' $vn 'vCenter' 'log forwarding targets' 'site log server' (($v | ForEach-Object hostname) -join ', ') (Get-PF ($v.Count -gt 0)) }
  $s = Get-Cis 'com.vmware.appliance.ntp'; if ($s) { $v = @($s.get()); Add-Result 'vcenter-8.vami-time' $vn 'vCenter' 'NTP sources' '4 or more, never exactly 2' ($v -join ', ') $(if ($v.Count -ge 4) { 'Pass' } elseif ($v.Count -in 0, 2) { 'Fail' } else { 'Review' }) }
} else { foreach ($id in $cisIds) { Add-Result $id $vn 'vCenter' 'appliance API' 'see article' 'CIS connection not available' 'Manual' 'Run Connect-CisServer to automate' } }

# Distributed switches: only when they exist
$vdsList = @(Get-VDSwitch -ErrorAction SilentlyContinue)
if (-not $vdsList) { foreach ($id in $VdsIds) { Add-Result $id $vn 'VDS' 'distributed switch' 'see article' 'no distributed switches' 'N/A' } }
foreach ($vds in $vdsList) {
  $sp = $vds | Get-VDSecurityPolicy
  Add-Result 'vcenter-8.network-reject-forged-transmit-dvportgroup' $vds.Name 'VDS' 'forged transmits' 'Reject' $(if ($sp.ForgedTransmits) { 'Accept' } else { 'Reject' }) (Get-PF (-not $sp.ForgedTransmits))
  Add-Result 'vcenter-8.network-reject-mac-changes-dvportgroup' $vds.Name 'VDS' 'MAC address changes' 'Reject' $(if ($sp.MacChanges) { 'Accept' } else { 'Reject' }) (Get-PF (-not $sp.MacChanges))
  Add-Result 'vcenter-8.network-reject-promiscuous-mode-dvportgroup' $vds.Name 'VDS' 'promiscuous mode' 'Reject' $(if ($sp.AllowPromiscuous) { 'Accept' } else { 'Reject' }) (Get-PF (-not $sp.AllowPromiscuous))
  $op = $vds.ExtensionData.Config.LinkDiscoveryProtocolConfig.Operation
  Add-Result 'vcenter-8.network-restrict-discovery-protocol' $vds.Name 'VDS' 'CDP/LLDP operation' 'none, unless used on purpose' $op $(if ($op -eq 'none') { 'Pass' } else { 'Review' })
  $nf = $vds.ExtensionData.Config.IpfixConfig.CollectorIpAddress
  Add-Result 'vcenter-8.network-restrict-netflow-usage' $vds.Name 'VDS' 'NetFlow collector' 'none, or an authorised collector' $nf $(if ([string]::IsNullOrWhiteSpace($nf)) { 'Pass' } else { 'Review' })
  $vs = @($vds.ExtensionData.Config.VspanSession)
  Add-Result 'vcenter-8.network-restrict-port-mirroring' $vds.Name 'VDS' 'port mirroring sessions' 'none, or authorised' (($vs | ForEach-Object Name) -join ', ') $(if ($vs.Count) { 'Review' } else { 'Pass' })
  foreach ($pg in Get-VDPortgroup -VDSwitch $vds | Where-Object { -not $_.IsUplink }) {
    $l = "$($vds.Name)/$($pg.Name)"; $ps = $pg | Get-VDSecurityPolicy; $pol = $pg.ExtensionData.Config.Policy
    if ($ps.ForgedTransmits)   { Add-Result 'vcenter-8.network-reject-forged-transmit-dvportgroup' $l 'VDS' 'forged transmits' 'Reject' 'Accept' 'Fail' }
    if ($ps.MacChanges)        { Add-Result 'vcenter-8.network-reject-mac-changes-dvportgroup' $l 'VDS' 'MAC address changes' 'Reject' 'Accept' 'Fail' }
    if ($ps.AllowPromiscuous)  { Add-Result 'vcenter-8.network-reject-promiscuous-mode-dvportgroup' $l 'VDS' 'promiscuous mode' 'Reject' 'Accept' 'Fail' }
    if ($pg.ExtensionData.Config.DefaultPortConfig.MacManagementPolicy.MacLearningPolicy.Enabled) { Add-Result 'vcenter-8.network-mac-learning' $l 'VDS' 'MAC learning' 'disabled, unless used on purpose' 'enabled' 'Review' }
    if (-not $pol.PortConfigResetAtDisconnect) { Add-Result 'vcenter-8.network-reset-port' $l 'VDS' 'reset port at disconnect' 'enabled' 'disabled' 'Fail' }
    $ov = 'VlanOverrideAllowed', 'UplinkTeamingOverrideAllowed', 'SecurityPolicyOverrideAllowed', 'IpfixOverrideAllowed', 'MacManagementOverrideAllowed', 'NetworkResourcePoolOverrideAllowed', 'TrafficFilterOverrideAllowed', 'ShapingOverrideAllowed', 'VendorConfigOverrideAllowed', 'LivePortMovingAllowed' | Where-Object { $pol.$_ }
    if ($ov) { Add-Result 'vcenter-8.network-restrict-port-level-overrides' $l 'VDS' 'port-level overrides' 'block-ports override only' ($ov -join ', ') 'Fail' }
    if ("$($pg.VlanConfiguration)" -match 'Trunk') { Add-Result 'vcenter-8.network-vgt' $l 'VDS' 'VLAN trunking to guests' 'not configured, unless authorised' $pg.VlanConfiguration 'Review' }
  }
}


# ---------------------------------------------------------------- virtual machines
foreach ($vm in $vms) {
  $n = $vm.Name; $a = Get-AdvMap $vm; $cfg = $vm.ExtensionData.Config
  if ($cfg.ManagedBy -and $cfg.ManagedBy.ExtensionKey -match 'vcls|vlcm|wcp') { Add-Result 'info' $n 'VM' 'Managed by' 'n/a' $cfg.ManagedBy.ExtensionKey 'N/A' 'VMware-managed system VM: do not change'; continue }
  foreach ($c in $VmAdv) { Test-Setting $c $n 'VM' $a[$c.Name] ($a.ContainsKey($c.Name)) }
  $bt = $a['bios.bootDeviceClasses']
  Add-Result 'vm-8.efi-boot-types' $n 'VM' 'bios.bootDeviceClasses' 'allow:hd once installed (Advanced)' $bt $(if (Test-Value $bt 'allow:hd' 'eq') { 'Pass' } else { 'Review' })
  $flt = @($a.Keys | Where-Object { $_ -like 'ethernet*.filter*.name*' })
  Add-Result 'vm-8.dvfilter' $n 'VM' 'dvfilter entries' 'none, or an authorised product' ($flt -join ', ') $(if ($flt) { 'Review' } else { 'Pass' })
  Add-Result 'vm-8.transparentpagesharing-inter-vm-enabled' $n 'VM' 'sched.mem.pshare.salt' 'not present' $(if ($a.ContainsKey('sched.mem.pshare.salt')) { $a['sched.mem.pshare.salt'] } else { '<undefined>' }) (Get-PF (-not $a.ContainsKey('sched.mem.pshare.salt')))
  $pt = @(Get-PassthroughDevice -VM $vm -ErrorAction SilentlyContinue)
  Add-Result 'vm-8.pci-passthrough' $n 'VM' 'passthrough devices' 'none, or approved' $pt.Count $(if ($pt.Count) { 'Review' } else { 'Pass' })
  Add-Result 'vm-8.log-enable' $n 'VM' 'diagnostic logging' 'enabled' $cfg.Flags.EnableLogging (Get-PF ($cfg.Flags.EnableLogging -eq $true))
  Add-Result 'vm-8.vmotion-encrypted' $n 'VM' 'vMotion encryption' 'required' $cfg.MigrateEncryption (Get-PF ($cfg.MigrateEncryption -eq 'required'))
  Add-Result 'vm-8.ft-encrypted' $n 'VM' 'Fault Tolerance encryption' 'ftEncryptionRequired' $cfg.FtEncryptionMode (Get-PF ($cfg.FtEncryptionMode -eq 'ftEncryptionRequired'))
  if ($cfg.Firmware -eq 'efi') { Add-Result 'guest-8.secure-boot' $n 'VM' 'guest Secure Boot' 'enabled' $cfg.BootOptions.EfiSecureBootEnabled (Get-PF ($cfg.BootOptions.EfiSecureBootEnabled -eq $true)) }
  else { Add-Result 'guest-8.secure-boot' $n 'VM' 'guest Secure Boot' 'enabled (needs EFI firmware)' "firmware=$($cfg.Firmware)" 'Fail' 'BIOS firmware cannot use Secure Boot' }
  $hv = [int]("$($vm.HardwareVersion)" -replace '\D', '')
  Add-Result 'guest-8.virtual-hardware' $n 'VM' 'virtual hardware' 'vmx-17 or newer' $vm.HardwareVersion (Get-PF ($hv -ge 17))
  $ts = $vm.ExtensionData.Guest.ToolsVersionStatus2
  Add-Result 'guest-8.tools-updates' $n 'VM' 'VMware Tools' 'current' "$($vm.Guest.ToolsVersion) ($ts)" $(if ($ts -eq 'guestToolsCurrent') { 'Pass' } elseif ($ts -eq 'guestToolsNotInstalled') { 'Fail' } else { 'Review' })
  $devs = $cfg.Hardware.Device | Where-Object { $_.PSObject.TypeNames[0] -match $ExtraDevices } | ForEach-Object { $_.DeviceInfo.Label }
  Add-Result 'vm-8.remove-unnecessary-devices' $n 'VM' 'extra virtual hardware' 'none, or documented' ($devs -join ', ') $(if ($devs) { 'Review' } else { 'Pass' })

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
  Tool = 'Invoke-Scg8Audit.ps1'; Article = 'https://ikonstas70.github.io/articles/vsphere-8-security-configuration-guide'; Profile = $Framework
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
