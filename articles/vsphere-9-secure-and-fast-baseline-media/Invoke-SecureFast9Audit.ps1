<#
.SYNOPSIS
  Audit VMware vSphere 9.0 (ESX, vCenter, vSAN, VMs) against the vSphere 9 Secure-and-Fast Baseline: hardening plus the performance conditions that keep it affordable.
  Read-only. It never changes vSphere: it reads configuration and writes a report folder (CSV, HTML, JSON).
.DESCRIPTION
  An independent audit tool written for the article at https://ikonstas70.github.io/articles/vsphere-9-secure-and-fast-baseline.
  Values come from the public VMware Cloud Foundation 9.0 Security Configuration Guide and the Performance Best Practices for vSphere 9.1 (Broadcom); the code, logic and wording are original.
  What it adds beyond a checklist:
   - Profiles: -Framework Baseline | STIG | PCI. This edition has the Baseline profile; DISA STIG and PCI DSS 4.0.1 IDs are carried on every result row.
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
  .\Invoke-SecureFast9Audit.ps1 -Framework STIG -ExceptionsFile .\exceptions.csv -PreviousResults .\last\results.csv
.NOTES
  (c) 2026 Ioannis Alexander Konstas, IT Solutions USA, Corp. MIT License. Not affiliated with VMware or Broadcom.
  Test in a lab first and run it with a read-only vSphere role. Results support, and do not replace, auditor judgement.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'PowerCLI exposes the active connections only as $global:DefaultVIServer and $global:DefaultCisServers')]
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
  'esx-9.account-lockout-duration' = @{ P = 'P2'; Stig = 'VCFE-9X-000108'; Pci = '8.3.4' }
  'esx-9.account-lockout-max-attempts' = @{ P = 'P2'; Stig = 'VCFE-9X-000005'; Pci = '8.3.4' }
  'esx-9.account-password-history' = @{ P = 'P2'; Stig = 'N/A'; Pci = '8.3.7' }
  'esx-9.ad-admin-group-autoadd' = @{ P = 'P2'; Stig = 'VCFE-9X-000240'; Pci = '7.2.2' }
  'esx-9.ad-admin-group-name' = @{ P = 'P0'; Stig = 'VCFE-9X-000239'; Pci = '7.2.2' }
  'esx-9.ad-admin-validate-interval' = @{ P = 'P2'; Stig = 'VCFE-9X-000241'; Pci = '7.2.4' }
  'esx-9.api-soap-timeout' = @{ P = 'P0'; Stig = 'VCFE-9X-000226'; Pci = '8.2.8' }
  'esx-9.cpu-hyperthread-warning' = @{ P = 'P2'; Stig = 'VCFE-9X-000227'; Pci = '5.3.5' }
  'esx-9.dcui-timeout' = @{ P = 'P2'; Stig = 'VCFE-9X-000201'; Pci = '8.2.8' }
  'esx-9.deactivate-mob' = @{ P = 'P2'; Stig = 'VCFE-9X-000046'; Pci = '2.2.4' }
  'esx-9.deactivate-shell' = @{ P = 'P2'; Stig = 'VCFE-9X-000199'; Pci = '2.2.4' }
  'esx-9.disable-accounts-dcui' = @{ P = 'P0'; Stig = 'VCFE-9X-000237'; Pci = '2.2.4' }
  'esx-9.entropy' = @{ P = 'P2'; Stig = 'VCFE-9X-000234'; Pci = '2.2.7 3.3.2 3.3.3 8.3.2' }
  'esx-9.etc-issue' = @{ P = 'P1'; Stig = 'VCFE-9X-000196 VCFE-9X-000197'; Pci = '2.2.6' }
  'esx-9.firewall-incoming-default' = @{ P = 'P2'; Stig = 'VCFE-9X-000216'; Pci = '1.4.1 1.4.2' }
  'esx-9.firewall-restrict-access' = @{ P = 'P1'; Stig = 'VCFE-9X-000217'; Pci = '1.4.1 1.4.2' }
  'esx-9.hardware-boot' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'esx-9.hardware-cpu-amd-cc' = @{ P = 'P1'; Stig = 'N/A'; Pci = '5.2.3' }
  'esx-9.hardware-cpu-intel-cc' = @{ P = 'P1'; Stig = 'N/A'; Pci = '5.2.3' }
  'esx-9.hardware-cpu-intel-txt' = @{ P = 'P0'; Stig = 'N/A'; Pci = '5.2.3' }
  'esx-9.hardware-firmware-updates' = @{ P = 'P0'; Stig = 'N/A'; Pci = '6.3.3' }
  'esx-9.hardware-management-authentication' = @{ P = 'P0'; Stig = 'N/A'; Pci = '8.2.7' }
  'esx-9.hardware-management-log-forwarding' = @{ P = 'P0'; Stig = 'VCFA-9X-000141'; Pci = '10.2.1 10.3.3' }
  'esx-9.hardware-management-security' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.4' }
  'esx-9.hardware-management-time' = @{ P = 'P0'; Stig = 'N/A'; Pci = '10.6.1 10.6.2' }
  'esx-9.hardware-ports' = @{ P = 'P1'; Stig = 'N/A'; Pci = '2.2.4' }
  'esx-9.hardware-secureboot' = @{ P = 'P0'; Stig = 'VCFE-9X-000091'; Pci = '5.2.3' }
  'esx-9.hardware-tpm' = @{ P = 'P0'; Stig = 'N/A'; Pci = '5.2.3' }
  'esx-9.hardware-virtual-nic' = @{ P = 'P0'; Stig = 'VCFE-9X-000238'; Pci = '1.3.1 1.4.1 1.4.2 1.4.4' }
  'esx-9.iscsi-mutual-chap' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'VCFE-9X-000138'; Pci = '8.3.2' }
  'esx-9.key-persistence' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFE-9X-000236'; Pci = '3.3.2 3.3.3 3.5.1' }
  'esx-9.lockdown-dcui-access' = @{ P = 'P2'; Stig = 'VCFE-9X-000181'; Pci = '7.2.2' }
  'esx-9.lockdown-exception-users' = @{ P = 'P2'; Stig = 'VCFE-9X-000205'; Pci = '7.2.2' }
  'esx-9.lockdown-mode' = @{ P = 'P0'; Stig = 'VCFE-9X-000008'; Pci = '2.2.4' }
  'esx-9.log-audit-forwarding' = @{ P = 'P0'; Stig = 'VCFE-9X-000111'; Pci = '10.2.1 10.3.3' }
  'esx-9.log-audit-local' = @{ P = 'P0'; Stig = 'VCFE-9X-000198'; Pci = '10.2.1' }
  'esx-9.log-audit-local-capacity' = @{ P = 'P1'; Stig = 'VCFE-9X-000110'; Pci = '10.5.1' }
  'esx-9.log-audit-persistent' = @{ P = 'P0'; Stig = 'VCFE-9X-000202'; Pci = '10.5.1' }
  'esx-9.log-filter' = @{ P = 'P2'; Stig = 'VCFE-9X-000235'; Pci = '10.2.1' }
  'esx-9.log-forwarding' = @{ P = 'P0'; Stig = 'VCFA-9X-000141'; Pci = '10.3.3' }
  'esx-9.log-forwarding-tls-ciphers' = @{ P = 'P2'; Stig = 'N/A'; Pci = '2.2.7' }
  'esx-9.log-forwarding-tls-x509' = @{ P = 'P0'; Stig = 'VCFE-9X-000230'; Pci = '2.2.7' }
  'esx-9.login-message' = @{ P = 'P1'; Stig = 'VCFE-9X-000006'; Pci = '2.2.6' }
  'esx-9.log-level' = @{ P = 'P2'; Stig = 'VCFE-9X-000015'; Pci = '10.2.1' }
  'esx-9.log-level-global' = @{ P = 'P2'; Stig = 'N/A'; Pci = '10.2.1' }
  'esx-9.log-persistent' = @{ P = 'P0'; Stig = 'VCFE-9X-000202'; Pci = '10.5.1' }
  'esx-9.memeagerzero' = @{ P = 'P0'; Stig = 'VCFE-9X-000225'; Pci = '3.6.1' }
  'esx-9.memory-tiering-encryption' = @{ P = 'P0'; Stig = 'N/A'; Pci = '3.3.2 3.3.3 3.5.1' }
  'esx-9.network-bpdu' = @{ P = 'P2'; Stig = 'VCFE-9X-000218'; Pci = '2.2.6' }
  'esx-9.network-dvfilter' = @{ P = 'P2'; Stig = 'VCFE-9X-000222'; Pci = '2.2.6' }
  'esx-9.network-standard-reject-forged-transmit' = @{ P = 'P1 Upon Feature Enablement'; Stig = 'VCFE-9X-000219'; Pci = '1.4.3' }
  'esx-9.network-standard-reject-mac-changes' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'VCFE-9X-000220'; Pci = '1.4.3' }
  'esx-9.network-standard-reject-promiscuous-mode' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'VCFE-9X-000221'; Pci = '1.4.5' }
  'esx-9.network-vgt' = @{ P = 'P2'; Stig = 'VCFE-9X-000223'; Pci = '1.4.2' }
  'esx-9.nfs-encryption' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'N/A'; Pci = '3.3.2 3.3.3 3.5.1' }
  'esx-9.password-complexity' = @{ P = 'P0'; Stig = 'VCFE-9X-000035'; Pci = '8.3.1 8.3.6' }
  'esx-9.password-max-age' = @{ P = 'P2'; Stig = 'VCFE-9X-000042'; Pci = '8.3.9' }
  'esx-9.secureboot' = @{ P = 'P0'; Stig = 'VCFE-9X-000082'; Pci = '5.2.3' }
  'esx-9.secureboot-enforcement' = @{ P = 'P2'; Stig = 'VCFE-9X-000082'; Pci = '5.2.3' }
  'esx-9.session-timeout' = @{ P = 'P2'; Stig = 'VCFE-9X-000010'; Pci = '8.2.8' }
  'esx-9.shell-interactive-timeout' = @{ P = 'P0'; Stig = 'VCFE-9X-000066'; Pci = '8.2.8' }
  'esx-9.shell-timeout' = @{ P = 'P0'; Stig = 'VCFE-9X-000200'; Pci = '8.2.8' }
  'esx-9.shell-warning' = @{ P = 'P2'; Stig = 'VCFE-9X-000224'; Pci = '2.2.6' }
  'esx-9.snmp' = @{ P = 'P0'; Stig = 'VCFE-9X-000215'; Pci = '2.2.4 2.2.5' }
  'esx-9.ssh' = @{ P = 'P2'; Stig = 'VCFE-9X-000096'; Pci = '2.2.4' }
  'esx-9.ssh-configuration' = @{ P = 'P2'; Stig = 'VCFE-9X-000206 VCFE-9X-000207 VCFE-9X-000208 VCFE-9X-000209 VCFE-9X-000210 VCFE-9X-000211 VCFE-9X-000212 VCFE-9X-000213 VCFE-9X-000214'; Pci = '8.2.8 8.3.2' }
  'esx-9.supported' = @{ P = 'P0'; Stig = 'N/A'; Pci = '6.3.3' }
  'esx-9.time' = @{ P = 'P0'; Stig = 'VCFE-9X-000121'; Pci = '10.6.1 10.6.2' }
  'esx-9.tls-ciphers' = @{ P = 'P0'; Stig = 'VCFE-9X-000014'; Pci = '2.2.7 4.2.1 8.3.2' }
  'esx-9.tpm-configuration' = @{ P = 'P0'; Stig = 'VCFE-9X-000193'; Pci = '5.2.3' }
  'esx-9.tpm-trusted-binaries' = @{ P = 'P2'; Stig = 'VCFE-9X-000229'; Pci = '5.2.3' }
  'esx-9.transparent-page-sharing' = @{ P = 'P2'; Stig = 'VCFE-9X-000064'; Pci = '2.2.6' }
  'esx-9.updates' = @{ P = 'P0'; Stig = 'N/A'; Pci = '6.3.3' }
  'esx-9.vib-acceptance-level-supported' = @{ P = 'P2'; Stig = 'VCFE-9X-000130'; Pci = '5.2.3' }
  'esx-9.vib-trusted-binaries' = @{ P = 'P2'; Stig = 'VCFE-9X-000228'; Pci = '5.2.3' }
  'esx-9.vmk-management' = @{ P = 'P2'; Stig = 'VCFE-9X-000203'; Pci = '1.4.2' }
  'esx-9.vmk-storage' = @{ P = 'P0'; Stig = 'VCFE-9X-000204'; Pci = '1.4.2' }
  'esx-9.vmk-vmotion' = @{ P = 'P0'; Stig = 'VCFE-9X-000152'; Pci = '1.4.2' }
  'guest-9.tools-add-feature' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'guest-9.tools-allow-transforms' = @{ P = 'P2'; Stig = 'N/A'; Pci = '2.2.6' }
  'guest-9.tools-deactivate-appinfo' = @{ P = 'P0'; Stig = 'N/A'; Pci = '1.4.5' }
  'guest-9.tools-deactivate-containerinfo' = @{ P = 'P0'; Stig = 'N/A'; Pci = '1.4.5' }
  'guest-9.tools-deactivate-guestoperations' = @{ P = 'Advanced'; Stig = 'N/A'; Pci = '1.4.5' }
  'guest-9.tools-deactivate-gueststoreupgrade' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.4' }
  'guest-9.tools-deactivate-servicediscovery' = @{ P = 'P0'; Stig = 'N/A'; Pci = '1.4.5' }
  'guest-9.tools-globalconf' = @{ P = 'P2'; Stig = 'N/A'; Pci = '2.2.6' }
  'guest-9.tools-log-forwarding' = @{ P = 'P0'; Stig = 'N/A'; Pci = '10.2.1 10.3.3' }
  'guest-9.tools-logs' = @{ P = 'P2'; Stig = 'N/A'; Pci = '10.2.1' }
  'guest-9.tools-prevent-recustomization' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'guest-9.tools-remove-feature' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'guest-9.tools-updates' = @{ P = 'P0'; Stig = 'N/A'; Pci = '6.3.3' }
  'guest-9.tools-upgrade' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'vcenter-9.account-alert' = @{ P = 'P0'; Stig = 'VCFA-9X-000117'; Pci = '8.2.1' }
  'vcenter-9.account-lockout-duration' = @{ P = 'P0'; Stig = 'VCFA-9X-000139'; Pci = '8.3.4' }
  'vcenter-9.account-lockout-max-attempts' = @{ P = 'P2'; Stig = 'VCFA-9X-000017'; Pci = '8.3.4' }
  'vcenter-9.account-lockout-reset' = @{ P = 'P0'; Stig = 'VCFA-9X-000017'; Pci = '8.3.4' }
  'vcenter-9.administration-client-plugins' = @{ P = 'P0'; Stig = 'VCFA-9X-000051'; Pci = '2.2.4' }
  'vcenter-9.administration-sso-groups' = @{ P = 'P0'; Stig = 'VCFA-9X-000338'; Pci = '7.2.2' }
  'vcenter-9.bashshelladministrators' = @{ P = 'P0'; Stig = 'VCFA-9X-000333'; Pci = '7.2.2' }
  'vcenter-9.content-library-authentication' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'VCFA-9X-000336'; Pci = '7.2.2' }
  'vcenter-9.content-library-ovf' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'VCFA-9X-000337'; Pci = '2.2.6' }
  'vcenter-9.disable-accounts' = @{ P = 'P0'; Stig = 'VCFA-9X-000270'; Pci = '2.2.4' }
  'vcenter-9.drs' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'vcenter-9.etc-issue' = @{ P = 'P1'; Stig = 'N/A'; Pci = '2.2.6' }
  'vcenter-9.events-database-retention' = @{ P = 'P2'; Stig = 'VCFA-9X-000334'; Pci = '10.5.1' }
  'vcenter-9.events-remote-logging' = @{ P = 'P2'; Stig = 'VCFA-9X-000329'; Pci = '10.2.1 10.3.3' }
  'vcenter-9.fips-enable' = @{ P = 'P0'; Stig = 'VCFA-9X-000253'; Pci = '2.2.7 8.3.2' }
  'vcenter-9.log-forwarding' = @{ P = 'P0'; Stig = 'VCFA-9X-000141'; Pci = '10.2.1 10.3.3' }
  'vcenter-9.login-message' = @{ P = 'P1'; Stig = 'VCFA-9X-000018'; Pci = '2.2.6' }
  'vcenter-9.login-message-enable' = @{ P = 'P1'; Stig = 'VCFA-9X-000019'; Pci = '2.2.6' }
  'vcenter-9.login-message-text' = @{ P = 'P1'; Stig = 'VCFA-9X-000020'; Pci = '2.2.6' }
  'vcenter-9.log-level' = @{ P = 'P0'; Stig = 'N/A'; Pci = '10.2.1 10.3.3' }
  'vcenter-9.logs-level-global' = @{ P = 'P2'; Stig = 'VCFA-9X-000028'; Pci = '10.2.1 10.3.3' }
  'vcenter-9.native-key-provider-backup' = @{ P = 'P0'; Stig = 'VCFA-9X-000335'; Pci = '4.2.1' }
  'vcenter-9.network-mac-learning' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFA-9X-000345'; Pci = '1.4.5' }
  'vcenter-9.network-nioc' = @{ P = 'P0'; Stig = 'VCFA-9X-000105'; Pci = '2.2.6' }
  'vcenter-9.network-reject-forged-transmit-dvportgroup' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFA-9X-000323'; Pci = '1.4.3' }
  'vcenter-9.network-reject-mac-changes-dvportgroup' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFA-9X-000324'; Pci = '1.4.3' }
  'vcenter-9.network-reject-promiscuous-mode-dvportgroup' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFA-9X-000325'; Pci = '1.4.5' }
  'vcenter-9.network-reset-port' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFA-9X-000342'; Pci = '2.2.4' }
  'vcenter-9.network-restrict-discovery-protocol' = @{ P = 'P1 Upon Feature Enablement'; Stig = 'VCFA-9X-000339'; Pci = '1.4.5' }
  'vcenter-9.network-restrict-netflow-usage' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFA-9X-000326'; Pci = '1.4.5' }
  'vcenter-9.network-restrict-port-level-overrides' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFA-9X-000341'; Pci = '2.2.4' }
  'vcenter-9.network-restrict-port-mirroring' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFA-9X-000340'; Pci = '2.2.4' }
  'vcenter-9.network-vgt' = @{ P = 'P2 Upon Feature Enablement'; Stig = 'VCFA-9X-000327'; Pci = '1.4.2' }
  'vcenter-9.password-complexity' = @{ P = 'P0'; Stig = 'VCFA-9X-000063'; Pci = '8.3.1 8.3.6' }
  'vcenter-9.password-history' = @{ P = 'P2'; Stig = 'N/A'; Pci = '8.3.7' }
  'vcenter-9.password-max-age' = @{ P = 'P0'; Stig = 'N/A'; Pci = '8.3.9' }
  'vcenter-9.service-resilience-evc' = @{ P = 'P1'; Stig = 'N/A'; Pci = '2.2.6' }
  'vcenter-9.service-resilience-ha' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'vcenter-9.service-resilience-vmotion' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'vcenter-9.session-timeout' = @{ P = 'P0'; Stig = 'VCFA-9X-000082'; Pci = '8.2.8' }
  'vcenter-9.smtp' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'N/A'; Pci = '4.2.1' }
  'vcenter-9.snmp' = @{ P = 'P0'; Stig = 'VCFA-9X-000322'; Pci = '2.2.4 2.2.5' }
  'vcenter-9.snmp3' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'VCFA-9X-000257'; Pci = '4.2.1' }
  'vcenter-9.ssh' = @{ P = 'P2'; Stig = 'N/A'; Pci = '2.2.4' }
  'vcenter-9.supported' = @{ P = 'P2'; Stig = 'N/A'; Pci = '6.3.3' }
  'vcenter-9.time' = @{ P = 'P0'; Stig = 'VCFA-9X-000153'; Pci = '10.6.1 10.6.2' }
  'vcenter-9.tls-ciphers' = @{ P = 'P0'; Stig = 'VCFA-9X-000004'; Pci = '2.2.7 4.2.1 8.3.2' }
  'vcenter-9.vami-firewall-restrict-access' = @{ P = 'P0'; Stig = 'N/A'; Pci = '1.4.1 1.4.2' }
  'vcenter-9.vami-password-max-age' = @{ P = 'P0'; Stig = 'N/A'; Pci = '8.3.9' }
  'vcenter-9.vami-updates' = @{ P = 'P0'; Stig = 'N/A'; Pci = '6.3.3' }
  'vcenter-9.vpxuser-length' = @{ P = 'P2'; Stig = 'VCFA-9X-000344'; Pci = '8.3.1 8.3.6' }
  'vcenter-9.vpxuser-rotation' = @{ P = 'P2'; Stig = 'VCFA-9X-000328'; Pci = '8.3.9' }
  'vm-9.deactivate-console-copy' = @{ P = 'P2'; Stig = 'VCFV-9X-000181'; Pci = '3.4.2' }
  'vm-9.deactivate-console-paste' = @{ P = 'P2'; Stig = 'VCFV-9X-000197'; Pci = '3.4.2' }
  'vm-9.deactivate-disk-shrinking-shrink' = @{ P = 'P2'; Stig = 'VCFV-9X-000198'; Pci = '2.2.4' }
  'vm-9.deactivate-disk-shrinking-wiper' = @{ P = 'P2'; Stig = 'VCFV-9X-000199'; Pci = '2.2.4' }
  'vm-9.deactivate-non-essential-3d-features' = @{ P = 'P2'; Stig = 'VCFV-9X-000207'; Pci = '2.2.4' }
  'vm-9.dvfilter' = @{ P = 'P2'; Stig = 'VCFV-9X-000205'; Pci = '2.2.6' }
  'vm-9.efi-boot-types' = @{ P = 'Advanced'; Stig = 'N/A'; Pci = '2.2.6' }
  'vm-9.ft-encrypted' = @{ P = 'P1'; Stig = 'VCFV-9X-000209'; Pci = '2.2.7 4.2.1' }
  'vm-9.isolation-device-connectable-deactivate' = @{ P = 'P2'; Stig = 'VCFV-9X-000202'; Pci = '2.2.4' }
  'vm-9.isolation-tools-dnd-deactivate' = @{ P = 'P2'; Stig = 'VCFV-9X-000196'; Pci = '2.2.4' }
  'vm-9.limit-console-connections' = @{ P = 'P0'; Stig = 'VCFV-9X-000200'; Pci = '2.2.6' }
  'vm-9.limit-setinfo-size' = @{ P = 'P2'; Stig = 'VCFV-9X-000201'; Pci = '2.2.6' }
  'vm-9.log-enable' = @{ P = 'P2'; Stig = 'VCFV-9X-000212'; Pci = '10.5.1' }
  'vm-9.log-retention' = @{ P = 'P2'; Stig = 'VCFV-9X-000211'; Pci = '10.5.1' }
  'vm-9.log-rotation-size' = @{ P = 'P2'; Stig = 'VCFV-9X-000210'; Pci = '10.5.1' }
  'vm-9.pci-passthrough' = @{ P = 'P0'; Stig = 'VCFV-9X-000219'; Pci = '2.2.4' }
  'vm-9.persistent-disk' = @{ P = 'P2'; Stig = 'VCFV-9X-000213'; Pci = '2.2.6' }
  'vm-9.remove-unnecessary-devices' = @{ P = 'P0'; Stig = 'VCFV-9X-000215 VCFV-9X-000214 VCFV-9X-000216 VCFV-9X-000217 VCFV-9X-000218'; Pci = '2.2.4' }
  'vm-9.restrict-host-info' = @{ P = 'P2'; Stig = 'VCFV-9X-000203'; Pci = '1.4.5' }
  'vm-9.secure-boot' = @{ P = 'N/A'; Stig = 'N/A'; Pci = '5.2.3' }
  'vm-9.transparentpagesharing-inter-vm-enabled' = @{ P = 'P2'; Stig = 'VCFV-9X-000204'; Pci = '2.2.6' }
  'vm-9.virtual-hardware' = @{ P = 'N/A'; Stig = 'N/A'; Pci = '2.2.6' }
  'vm-9.vmotion-encrypted' = @{ P = 'P1'; Stig = 'VCFV-9X-000208'; Pci = '2.2.7 4.2.1' }
  'vm-9.vmrc-lock' = @{ P = 'P0'; Stig = 'VCFV-9X-000206'; Pci = '2.2.6' }
  'vsan-9.automatic-rebalance' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'vsan-9.auto-policy-management' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'vsan-9.encryption-rest' = @{ P = 'P0'; Stig = 'VCFA-9X-000191'; Pci = '3.3.2 3.3.3 3.5.1' }
  'vsan-9.encryption-transit-esa' = @{ P = 'Advanced'; Stig = 'VCFA-9X-000343'; Pci = '3.3.2 3.3.3 3.5.1' }
  'vsan-9.encryption-transit-osa' = @{ P = 'P0'; Stig = 'VCFA-9X-000343'; Pci = '3.3.2 3.3.3 3.5.1' }
  'vsan-9.file-services-access-control-nfs' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'N/A'; Pci = '3.6.1' }
  'vsan-9.file-services-authentication-smb' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'N/A'; Pci = '3.6.1' }
  'vsan-9.force-provisioning' = @{ P = 'P2'; Stig = 'N/A'; Pci = '2.2.6' }
  'vsan-9.iscsi-mutual-chap' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'VCFA-9X-000331'; Pci = '3.6.1' }
  'vsan-9.managed-disk-claim' = @{ P = 'P2'; Stig = 'N/A'; Pci = '2.2.6' }
  'vsan-9.network-isolation-vsan-iscsi-target' = @{ P = 'P0 Upon Feature Enablement'; Stig = 'N/A'; Pci = '3.6.1' }
  'vsan-9.network-isolation-vsan-max' = @{ P = 'P0'; Stig = 'N/A'; Pci = '3.6.1' }
  'vsan-9.object-checksum' = @{ P = 'P2'; Stig = 'N/A'; Pci = '4.2.1' }
  'vsan-9.operations-reserve' = @{ P = 'P0'; Stig = 'N/A'; Pci = '2.2.6' }
  'sf9.cpu-aes-ni' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.cpu-qat-offload' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.hw-virtualization-assist' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.iommu-passthrough' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.paravirtual-devices' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.no-restrictive-memory-limits' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.critical-vm-guarantees' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.storage-io-control' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.encryption-placement' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.snapshot-hygiene' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.patch-without-downtime' = @{ P = 'P1'; Stig = ''; Pci = '' }
  'sf9.guest-vbs-hardware' = @{ P = 'P1'; Stig = ''; Pci = '' }
}
$HostAdv = @(
  @{ Id = 'esx-9.account-lockout-duration'; Name = 'Security.AccountUnlockTime'; Base = '900'; Cmp = 'eq' }
  @{ Id = 'esx-9.account-lockout-max-attempts'; Name = 'Security.AccountLockFailures'; Base = '5'; Cmp = 'le' }
  @{ Id = 'esx-9.account-password-history'; Name = 'Security.PasswordHistory'; Base = '5'; Cmp = 'ge' }
  @{ Id = 'esx-9.ad-admin-group-autoadd'; Name = 'Config.HostAgent.plugins.hostsvc.esxAdminsGroupAutoAdd'; Base = 'False'; Cmp = 'eq' }
  @{ Id = 'esx-9.ad-admin-validate-interval'; Name = 'Config.HostAgent.plugins.vimsvc.authValidateInterval'; Base = '90'; Cmp = 'eq' }
  @{ Id = 'esx-9.api-soap-timeout'; Name = 'Config.HostAgent.vmacore.soap.sessionTimeout'; Base = '10'; Cmp = 'le-nonzero' }
  @{ Id = 'esx-9.cpu-hyperthread-warning'; Name = 'UserVars.SuppressHyperthreadWarning'; Base = '0'; Cmp = 'eq' }
  @{ Id = 'esx-9.dcui-timeout'; Name = 'UserVars.DcuiTimeOut'; Base = '600'; Cmp = 'le-nonzero' }
  @{ Id = 'esx-9.deactivate-mob'; Name = 'Config.HostAgent.plugins.solo.enableMob'; Base = 'False'; Cmp = 'eq' }
  @{ Id = 'esx-9.hardware-virtual-nic'; Name = 'Net.BMCNetworkEnable'; Base = '0'; Cmp = 'eq' }
  @{ Id = 'esx-9.lockdown-dcui-access'; Name = 'DCUI.Access'; Base = 'root'; Cmp = 'eq' }
  @{ Id = 'esx-9.log-audit-forwarding'; Name = 'Syslog.global.auditRecord.remoteEnable'; Base = 'True'; Cmp = 'eq' }
  @{ Id = 'esx-9.log-audit-local'; Name = 'Syslog.global.auditRecord.storageEnable'; Base = 'True'; Cmp = 'eq' }
  @{ Id = 'esx-9.log-audit-local-capacity'; Name = 'Syslog.global.auditRecord.storageCapacity'; Base = '100'; Cmp = 'ge' }
  @{ Id = 'esx-9.log-forwarding-tls-ciphers'; Name = 'Syslog.global.certificate.checkSSLCerts'; Base = 'True'; Cmp = 'eq' }
  @{ Id = 'esx-9.log-forwarding-tls-x509'; Name = 'Syslog.global.certificate.strictX509Compliance'; Base = 'True'; Cmp = 'eq' }
  @{ Id = 'esx-9.log-level'; Name = 'Config.HostAgent.log.level'; Base = 'info'; Cmp = 'eq' }
  @{ Id = 'esx-9.log-level-global'; Name = 'Syslog.global.logLevel'; Base = 'error'; Cmp = 'eq' }
  @{ Id = 'esx-9.memeagerzero'; Name = 'Mem.MemEagerZero'; Base = '1'; Cmp = 'eq' }
  @{ Id = 'esx-9.memory-tiering-encryption'; Name = 'Mem.EncryptTierNvme'; Base = '1'; Cmp = 'eq' }
  @{ Id = 'esx-9.network-bpdu'; Name = 'Net.BlockGuestBPDU'; Base = '1'; Cmp = 'eq' }
  @{ Id = 'esx-9.password-complexity'; Name = 'Security.PasswordQualityControl'; Base = 'random=0 similar=deny retry=3 min=disabled,disabled,disabled,disabled,15'; Cmp = 'eq' }
  @{ Id = 'esx-9.password-max-age'; Name = 'Security.PasswordMaxDays'; Base = '99999'; Cmp = 'eq' }
  @{ Id = 'esx-9.session-timeout'; Name = 'UserVars.HostClientSessionTimeout'; Base = '900'; Cmp = 'le-nonzero' }
  @{ Id = 'esx-9.shell-interactive-timeout'; Name = 'UserVars.ESXiShellInteractiveTimeOut'; Base = '900'; Cmp = 'le-nonzero' }
  @{ Id = 'esx-9.shell-timeout'; Name = 'UserVars.ESXiShellTimeOut'; Base = '600'; Cmp = 'le-nonzero' }
  @{ Id = 'esx-9.shell-warning'; Name = 'UserVars.SuppressShellWarning'; Base = '0'; Cmp = 'eq' }
  @{ Id = 'esx-9.transparent-page-sharing'; Name = 'Mem.ShareForceSalting'; Base = '2'; Cmp = 'eq' }
  @{ Id = 'esx-9.vib-trusted-binaries'; Name = 'VMkernel.Boot.execInstalledOnly'; Base = 'True'; Cmp = 'eq' }
)
$HostReview = @(
  @{ Id = 'esx-9.etc-issue'; Name = 'Config.Etc.issue' }
  @{ Id = 'esx-9.log-forwarding'; Name = 'Syslog.global.logHost' }
  @{ Id = 'esx-9.login-message'; Name = 'Annotations.WelcomeMessage' }
  @{ Id = 'esx-9.network-dvfilter'; Name = 'Net.DVFilterBindIpAddress' }
)
$SshCfg = @(
  @{ Id = 'esx-9.ssh-configuration'; Name = 'ciphers'; Base = 'aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes192-ctr,aes128-ctr'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'gatewayports'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'hostbasedauthentication'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'clientalivecountmax'; Base = '3'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'clientaliveinterval'; Base = '200'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'banner'; Base = '/etc/issue'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'ignorerhosts'; Base = 'yes'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'allowstreamlocalforwarding'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'allowtcpforwarding'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'permittunnel'; Base = 'no'; Cmp = 'eq' }
  @{ Id = 'esx-9.ssh-configuration'; Name = 'permituserenvironment'; Base = 'no'; Cmp = 'eq' }
)
$VcAdv = @(
  @{ Id = 'vcenter-9.events-remote-logging'; Name = 'vpxd.event.syslog.enabled'; Base = 'true'; Cmp = 'eq' }
  @{ Id = 'vcenter-9.logs-level-global'; Name = 'config.log.level'; Base = 'info'; Cmp = 'eq' }
  @{ Id = 'vcenter-9.vpxuser-length'; Name = 'config.vpxd.hostPasswordLength'; Base = '32'; Cmp = 'ge' }
  @{ Id = 'vcenter-9.vpxuser-rotation'; Name = 'VirtualCenter.VimPasswordExpirationInDays'; Base = '30'; Cmp = 'eq' }
)
$VmAdv = @(
  @{ Id = 'vm-9.deactivate-console-copy'; Name = 'isolation.tools.copy.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.deactivate-console-paste'; Name = 'isolation.tools.paste.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.deactivate-disk-shrinking-shrink'; Name = 'isolation.tools.diskShrink.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.deactivate-disk-shrinking-wiper'; Name = 'isolation.tools.diskWiper.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.deactivate-non-essential-3d-features'; Name = 'mks.enable3d'; Base = 'FALSE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.isolation-device-connectable-deactivate'; Name = 'isolation.device.connectable.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.isolation-tools-dnd-deactivate'; Name = 'isolation.tools.dnd.disable'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.limit-console-connections'; Name = 'RemoteDisplay.maxConnections'; Base = '1'; Cmp = 'eq'; AbsentOk = $false }
  @{ Id = 'vm-9.limit-setinfo-size'; Name = 'tools.setInfo.sizeLimit'; Base = '1048576'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.log-retention'; Name = 'log.keepOld'; Base = '10'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.log-rotation-size'; Name = 'log.rotateSize'; Base = '2048000'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.restrict-host-info'; Name = 'tools.guestlib.enableHostInfo'; Base = 'FALSE'; Cmp = 'eq'; AbsentOk = $true }
  @{ Id = 'vm-9.vmrc-lock'; Name = 'tools.guest.desktop.autolock'; Base = 'TRUE'; Cmp = 'eq'; AbsentOk = $false }
)
$SsoStig = @{}
$SsoPci = @{}
$VdsIds = @('vcenter-9.network-mac-learning', 'vcenter-9.network-reject-forged-transmit-dvportgroup', 'vcenter-9.network-reject-mac-changes-dvportgroup', 'vcenter-9.network-reject-promiscuous-mode-dvportgroup', 'vcenter-9.network-reset-port', 'vcenter-9.network-restrict-discovery-protocol', 'vcenter-9.network-restrict-netflow-usage', 'vcenter-9.network-restrict-port-level-overrides', 'vcenter-9.network-restrict-port-mirroring', 'vcenter-9.network-vgt')
$ExtraDevices = 'VirtualFloppy|VirtualSerialPort|VirtualParallelPort|VirtualUSBController|VirtualUSBXHCIController|VirtualHdAudioCard|VirtualEnsoniq1371|VirtualAHCIController|VirtualCdrom'
$Manual = @('esx-9.hardware-boot', 'esx-9.hardware-cpu-amd-cc', 'esx-9.hardware-cpu-intel-cc', 'esx-9.hardware-cpu-intel-txt', 'esx-9.hardware-firmware-updates', 'esx-9.hardware-management-authentication', 'esx-9.hardware-management-log-forwarding', 'esx-9.hardware-management-security', 'esx-9.hardware-management-time', 'esx-9.hardware-ports', 'esx-9.hardware-secureboot', 'esx-9.nfs-encryption', 'esx-9.tpm-trusted-binaries', 'esx-9.vmk-storage', 'esx-9.vmk-vmotion', 'guest-9.tools-add-feature', 'guest-9.tools-allow-transforms', 'guest-9.tools-deactivate-appinfo', 'guest-9.tools-deactivate-containerinfo', 'guest-9.tools-deactivate-guestoperations', 'guest-9.tools-deactivate-gueststoreupgrade', 'guest-9.tools-deactivate-servicediscovery', 'guest-9.tools-globalconf', 'guest-9.tools-log-forwarding', 'guest-9.tools-logs', 'guest-9.tools-prevent-recustomization', 'guest-9.tools-remove-feature', 'guest-9.tools-upgrade', 'vcenter-9.account-alert', 'vcenter-9.administration-client-plugins', 'vcenter-9.administration-sso-groups', 'vcenter-9.bashshelladministrators', 'vcenter-9.content-library-authentication', 'vcenter-9.content-library-ovf', 'vcenter-9.disable-accounts', 'vcenter-9.events-database-retention', 'vcenter-9.fips-enable', 'vcenter-9.login-message', 'vcenter-9.login-message-enable', 'vcenter-9.login-message-text', 'vcenter-9.log-level', 'vcenter-9.native-key-provider-backup', 'vcenter-9.service-resilience-vmotion', 'vcenter-9.session-timeout', 'vcenter-9.smtp', 'vcenter-9.snmp', 'vcenter-9.snmp3', 'vcenter-9.tls-ciphers', 'vsan-9.automatic-rebalance', 'vsan-9.auto-policy-management', 'vsan-9.encryption-rest', 'vsan-9.encryption-transit-esa', 'vsan-9.encryption-transit-osa', 'vsan-9.file-services-access-control-nfs', 'vsan-9.file-services-authentication-smb', 'vsan-9.force-provisioning', 'vsan-9.iscsi-mutual-chap', 'vsan-9.managed-disk-claim', 'vsan-9.network-isolation-vsan-iscsi-target', 'vsan-9.network-isolation-vsan-max', 'vsan-9.object-checksum', 'vsan-9.operations-reserve', 'sf9.cpu-qat-offload', 'sf9.hw-virtualization-assist', 'sf9.iommu-passthrough', 'sf9.critical-vm-guarantees', 'sf9.encryption-placement', 'sf9.patch-without-downtime', 'sf9.guest-vbs-hardware')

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
Write-Information -InformationAction Continue ("Auditing {0} host(s), {1} VM(s) on {2} with profile {3}" -f @($hosts).Count, @($vms).Count, $vc.Name, $Framework)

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
  foreach ($s in @(@('esx-9.ssh','TSM-SSH'), @('esx-9.deactivate-shell','TSM'), @('esx-9.snmp','snmpd'))) {
    $x = $svcs | Where-Object Key -eq $s[1]
    if (-not $x) { Add-Result $s[0] $n 'ESXi' "service $($s[1])" 'stopped, manual' 'not installed' 'Pass'; continue }
    Add-Result $s[0] $n 'ESXi' "service $($s[1])" 'stopped, manual' "running=$($x.Running), policy=$($x.Policy)" (Get-PF (-not $x.Running -and $x.Policy -eq 'off'))
  }
  # time
  $ntp = $svcs | Where-Object Key -eq 'ntpd'; $ptp = $svcs | Where-Object Key -eq 'ptpd'
  $t = ($ntp -and $ntp.Running -and $ntp.Policy -eq 'on') -or ($ptp -and $ptp.Running -and $ptp.Policy -eq 'on')
  Add-Result 'esx-9.time' $n 'ESXi' 'time service (ntpd / ptpd)' 'running, starts with host' "ntpd running=$($ntp.Running) policy=$($ntp.Policy)" (Get-PF $t)
  $srv = @(Get-VMHostNtpServer -VMHost $h)
  $st = if ($srv.Count -ge 4) { 'Pass' } elseif ($srv.Count -in 0, 2) { 'Fail' } else { 'Review' }
  Add-Result 'esx-9.time' $n 'ESXi' 'NTP sources' '4 or more, never exactly 2' ($srv -join ', ') $st "$($srv.Count) source(s)"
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
      Add-Result 'esx-9.ssh-configuration' $n 'ESXi' 'sshd FIPS 140 mode' 'true' $f $(if ($sshOn) { Get-PF (Test-Value $f 'true' 'eq') } else { 'N/A' })
    } catch { Add-Result 'esx-9.ssh-configuration' $n 'ESXi' 'sshd configuration' 'readable' $_.Exception.Message 'Review' }
    $acc = $esx.system.account.list.Invoke()
    $d = ($acc | Where-Object UserID -eq 'dcui').Shellaccess
    Add-Result 'esx-9.disable-accounts-dcui' $n 'ESXi' 'dcui shell access' 'false' $d (Get-PF (Test-Value $d 'false' 'eq'))
    $k = $esx.system.settings.kernel.list.Invoke()
    $hw = ($k | Where-Object Name -eq 'disableHwrng').Configured; $es = ($k | Where-Object Name -eq 'entropySources').Configured
    Add-Result 'esx-9.entropy' $n 'ESXi' 'disableHwrng / entropySources' 'FALSE / 0' "$hw / $es" (Get-PF ((Test-Value $hw 'false' 'eq') -and (Test-Value $es '0' 'eq')))
    $sl = $esx.system.syslog.config.get.Invoke()
    Add-Result 'esx-9.log-persistent' $n 'ESXi' 'local log output' 'persistent location' "$($sl.LocalLogOutput) (persistent=$($sl.LocalLogOutputIsPersistent))" (Get-PF (Test-Value $sl.LocalLogOutputIsPersistent 'true' 'eq'))
    Add-Result 'esx-9.log-audit-persistent' $n 'ESXi' 'audit record directory' 'persistent location' "$($adv['Syslog.global.auditRecord.storageDirectory'])" $(if (Test-Value $sl.LocalLogOutputIsPersistent 'true' 'eq') { 'Review' } else { 'Fail' }) 'Confirm the directory is on persistent storage'
    try { $lf = $esx.system.syslog.config.logfilter.get.Invoke().LogFilteringEnabled; Add-Result 'esx-9.log-filter' $n 'ESXi' 'log filtering' 'false' $lf (Get-PF (Test-Value $lf 'false' 'eq')) } catch { Add-Result 'esx-9.log-filter' $n 'ESXi' 'log filtering' 'readable' $_.Exception.Message 'Review' 'Could not be read automatically: check by hand' }
    try { $tp = $esx.system.tls.server.get.Invoke().Profile; Add-Result 'esx-9.tls-ciphers' $n 'ESXi' 'TLS server profile' 'NIST_2024' $tp (Get-PF (Test-Value $tp 'NIST_2024' 'eq')) } catch { Add-Result 'esx-9.tls-ciphers' $n 'ESXi' 'TLS server profile' 'readable' $_.Exception.Message 'Review' 'Could not be read automatically: check by hand' }
    $lvl = $esx.software.acceptance.get.Invoke()
    Add-Result 'esx-9.vib-acceptance-level-supported' $n 'ESXi' 'image acceptance level' 'PartnerSupported or higher' $lvl (Get-PF ($lvl -ne 'CommunitySupported'))
    $community = $esx.software.vib.list.Invoke() | Where-Object AcceptanceLevel -eq 'CommunitySupported' | ForEach-Object Name
    if ($community) { Add-Result 'esx-9.vib-acceptance-level-supported' $n 'ESXi' 'installed CommunitySupported VIBs' 'none' ($community -join ', ') 'Fail' }
    # TPM-dependent controls: only meaningful on hosts with a TPM
    $tpm = [bool]$view.Capability.TpmSupported
    Add-Result 'esx-9.hardware-tpm' $n 'ESXi' 'TPM' 'TPM 2.0 present and enabled' "supported=$($view.Capability.TpmSupported) version=$($view.Capability.TpmVersion)" (Get-PF ($tpm -and "$($view.Capability.TpmVersion)" -like '2*'))
    $enc = $esx.system.settings.encryption.get.Invoke()
    if ($tpm) {
      Add-Result 'esx-9.tpm-configuration' $n 'ESXi' 'configuration encryption mode' 'TPM' $enc.Mode (Get-PF (Test-Value $enc.Mode 'TPM' 'eq'))
      Add-Result 'esx-9.secureboot-enforcement' $n 'ESXi' 'require Secure Boot' 'true' $enc.RequireSecureBoot (Get-PF (Test-Value $enc.RequireSecureBoot 'true' 'eq'))
      try { $kp = $esx.system.security.keypersistence.get.Invoke().Enabled; Add-Result 'esx-9.key-persistence' $n 'ESXi' 'key persistence' 'false' $kp (Get-PF (Test-Value $kp 'false' 'eq')) } catch { Add-Result 'esx-9.key-persistence' $n 'ESXi' 'key persistence' 'readable' $_.Exception.Message 'Review' 'Could not be read automatically: check by hand' }
    } else {
      foreach ($id in 'esx-9.tpm-configuration', 'esx-9.secureboot-enforcement', 'esx-9.key-persistence') { Add-Result $id $n 'ESXi' 'TPM feature' 'TPM 2.0 present' 'no TPM' 'N/A' 'No TPM: see esx-9.hardware-tpm' }
    }
  }
  Add-Result 'esx-9.secureboot' $n 'ESXi' 'UEFI Secure Boot' 'True' $view.Capability.UefiSecureBoot (Get-PF ($view.Capability.UefiSecureBoot -eq $true))
  # lockdown
  $ham = Get-View $view.ConfigManager.HostAccessManager
  Add-Result 'esx-9.lockdown-mode' $n 'ESXi' 'lockdown mode' 'lockdownNormal' $ham.LockdownMode $(if ($ham.LockdownMode -eq 'lockdownNormal') { 'Pass' } elseif ($ham.LockdownMode -eq 'lockdownStrict') { 'Review' } else { 'Fail' })
  $exu = @($ham.QueryLockdownExceptions())
  Add-Result 'esx-9.lockdown-exception-users' $n 'ESXi' 'exception users' 'empty, or documented' ($exu -join ', ') $(if ($exu.Count) { 'Review' } else { 'Pass' })
  # firewall
  $fp = Get-VMHostFirewallDefaultPolicy -VMHost $h
  Add-Result 'esx-9.firewall-incoming-default' $n 'ESXi' 'firewall default policy' 'block in and out' "in=$($fp.IncomingEnabled) out=$($fp.OutgoingEnabled)" (Get-PF (-not $fp.IncomingEnabled -and -not $fp.OutgoingEnabled))
  $open = Get-VMHostFirewallException -VMHost $h | Where-Object { $_.Enabled -and $_.ExtensionData.AllowedHosts.AllIP } | ForEach-Object Name
  Add-Result 'esx-9.firewall-restrict-access' $n 'ESXi' 'enabled rules open to any IP' 'none' ($open -join ', ') $(if ($open) { 'Review' } else { 'Pass' }) "$(@($open).Count) rule(s) allow all addresses"
  # standard switches: scored only when they exist
  $std = @(Get-VirtualSwitch -VMHost $h -Standard)
  if (-not $std) { foreach ($id in 'esx-9.network-standard-reject-forged-transmit', 'esx-9.network-standard-reject-mac-changes', 'esx-9.network-standard-reject-promiscuous-mode', 'esx-9.network-vgt') { Add-Result $id $n 'ESXi' 'standard switch' 'reject' 'no standard switches' 'N/A' } }
  foreach ($o in @($std) + @(Get-VirtualPortGroup -VMHost $h -Standard)) {
    $p = $o | Get-SecurityPolicy; $label = if ($o.PSObject.Properties['VirtualSwitchName']) { "port group $($o.Name)" } else { "vSwitch $($o.Name)" }
    Add-Result 'esx-9.network-standard-reject-forged-transmit' $n 'ESXi' $label 'Reject' $(if ($p.ForgedTransmits) { 'Accept' } else { 'Reject' }) (Get-PF (-not $p.ForgedTransmits))
    Add-Result 'esx-9.network-standard-reject-mac-changes' $n 'ESXi' $label 'Reject' $(if ($p.MacChanges) { 'Accept' } else { 'Reject' }) (Get-PF (-not $p.MacChanges))
    Add-Result 'esx-9.network-standard-reject-promiscuous-mode' $n 'ESXi' $label 'Reject' $(if ($p.AllowPromiscuous) { 'Accept' } else { 'Reject' }) (Get-PF (-not $p.AllowPromiscuous))
    if ($o.PSObject.Properties['VLanId'] -and $o.VLanId -eq 4095) { Add-Result 'esx-9.network-vgt' $n 'ESXi' $label 'not VLAN 4095' 4095 'Review' 'Guest VLAN tagging in use: confirm it is authorised' }
  }
  $mg = Get-VMHostNetworkAdapter -VMHost $h -VMKernel | Where-Object ManagementTrafficEnabled | ForEach-Object Name
  Add-Result 'esx-9.vmk-management' $n 'ESXi' 'vmk interfaces with management enabled' 'only the management vmk' ($mg -join ', ') $(if (@($mg).Count -le 1) { 'Pass' } else { 'Review' })
  # iSCSI: only when iSCSI adapters exist
  $hbas = @(Get-VMHostHba -VMHost $h -Type IScsi -ErrorAction SilentlyContinue)
  if (-not $hbas) { Add-Result 'esx-9.iscsi-mutual-chap' $n 'ESXi' 'iSCSI' 'mutual CHAP' 'no iSCSI adapters' 'N/A' }
  foreach ($b in $hbas) { Add-Result 'esx-9.iscsi-mutual-chap' $n 'ESXi' "iSCSI $($b.Device)" 'mutual CHAP required' $b.ChapType (Get-PF ($b.ChapType -eq 'Required')) }
  # Active Directory: only when joined
  $au = Get-VMHostAuthentication -VMHost $h
  $grp = $adv['Config.HostAgent.plugins.hostsvc.esxAdminsGroup']
  if ($au.Domain) { Add-Result 'esx-9.ad-admin-group-name' $n 'ESXi' 'AD admin group' 'anything but "ESX Admins"' $grp (Get-PF ("$grp".Trim() -and "$grp".Trim() -ne 'ESX Admins')) }
  else { Add-Result 'esx-9.ad-admin-group-name' $n 'ESXi' 'AD admin group' 'anything but "ESX Admins"' "not domain-joined ($grp)" 'N/A' }
  Add-Result 'esx-9.updates' $n 'ESXi' 'version and build' 'latest available' "$($h.Version) build $($h.Build)" 'Review' 'Compare with the current release on the audit date'
  Add-Result 'esx-9.supported' $n 'ESXi' 'version' 'within general support' $h.Version 'Review'
  # Secure-and-Fast: AES-NI makes every encryption control affordable
  $aes = ($view.Config.FeatureCapability | Where-Object { $_.Key -eq 'cpuid.AES' }).Value
  Add-Result 'sf9.cpu-aes-ni' $n 'ESXi' 'CPU AES-NI available' '1 (enabled in firmware)' $aes (Get-PF ("$aes" -eq '1'))

}

# ---------------------------------------------------------------- vCenter
$vcMap = Get-AdvMap $vc
foreach ($c in $VcAdv) { Test-Setting $c $vc.Name 'vCenter' $vcMap[$c.Name] ($vcMap.ContainsKey($c.Name)) }
$vn = $vc.Name
Add-Result 'vcenter-9.etc-issue' $vn 'vCenter' 'SSH banner (etc.issue)' 'organisation banner' ((("$($vcMap['etc.issue'])") -split "`n")[0]) $(if ("$($vcMap['etc.issue'])" -match 'VMware vCenter Server') { 'Fail' } else { 'Review' }) 'The default banner discloses version and build'
Add-Result 'vcenter-9.supported' $vn 'vCenter' 'version' 'within general support' "$($vc.Version) build $($vc.Build)" 'Review'
Add-Result 'vcenter-9.vami-updates' $vn 'vCenter' 'version and build' 'latest available' "$($vc.Version) build $($vc.Build)" 'Review'

# Single Sign-On policy (needs VMware.vSphere.SsoAdmin and Connect-SsoAdminServer)
$ssoIds = 'vcenter-9.account-lockout-max-attempts', 'vcenter-9.account-lockout-reset', 'vcenter-9.account-lockout-duration',
          'vcenter-9.password-max-age', 'vcenter-9.password-history', 'vcenter-9.password-complexity'
$ssoDone = $false
if (Get-Command Get-SsoLockoutPolicy -ErrorAction SilentlyContinue) {
  try {
    $lp = Get-SsoLockoutPolicy -ErrorAction Stop; $pp = Get-SsoPasswordPolicy -ErrorAction Stop
    $ma = @{ Id = 'vcenter-9.account-lockout-max-attempts'; Name = 'MaxFailedAttempts'; Base = '5'; Stig = $SsoStig.MaxAttempts; Cmp = 'le' }
    Test-Setting $ma $vn 'vCenter' $lp.MaxFailedAttempts
    Test-Setting @{ Id = 'vcenter-9.account-lockout-reset'; Name = 'FailedAttemptIntervalSec'; Base = '900'; Cmp = 'ge' } $vn 'vCenter' $lp.FailedAttemptIntervalSec
    Test-Setting @{ Id = 'vcenter-9.account-lockout-duration'; Name = 'AutoUnlockIntervalSec'; Base = '0' } $vn 'vCenter' $lp.AutoUnlockIntervalSec
    $life = @{ Id = 'vcenter-9.password-max-age'; Name = 'PasswordLifetimeDays'; Base = '99999'; Stig = $SsoStig.Lifetime; Pci = $SsoPci.Lifetime; Cmp = $(if ($Framework -eq 'Baseline') { 'eq' } else { 'le' }) }
    Test-Setting $life $vn 'vCenter' $pp.PasswordLifetimeDays
    Test-Setting @{ Id = 'vcenter-9.password-history'; Name = 'ProhibitedPreviousPasswordsCount'; Base = '5'; Cmp = 'ge' } $vn 'vCenter' $pp.ProhibitedPreviousPasswordsCount
    Add-Result 'vcenter-9.password-complexity' $vn 'vCenter' 'password length' 'minimum 15, maximum 64' "min $($pp.MinLength), max $($pp.MaxLength)" (Get-PF ($pp.MinLength -ge 15 -and $pp.MaxLength -ge 64))
    $ssoDone = $true
  } catch { Write-Verbose "SSO policy could not be read: $($_.Exception.Message)" }
}
if (-not $ssoDone) { foreach ($id in $ssoIds) { Add-Result $id $vn 'vCenter' 'SSO policy' 'see article' 'SSO admin connection not available' 'Manual' 'Run Connect-SsoAdminServer to automate' } }

# Appliance (VAMI) settings (needs Connect-CisServer)
$cisIds = 'vcenter-9.ssh', 'vcenter-9.vami-password-max-age', 'vcenter-9.vami-firewall-restrict-access', 'vcenter-9.log-forwarding', 'vcenter-9.time'
if ($global:DefaultCisServers) {
  function Get-CisSvc($svc) { try { Get-CisService -Name $svc -ErrorAction Stop } catch { $null } }
  $s = Get-CisSvc 'com.vmware.appliance.access.ssh'; if ($s) { $v = $s.get(); Add-Result 'vcenter-9.ssh' $vn 'vCenter' 'appliance SSH' 'off (VCF needs it on)' $v (Get-PF (-not $v)) }
  $s = Get-CisSvc 'com.vmware.appliance.local_accounts.policy'; if ($s) { $v = $s.get().max_days; Add-Result 'vcenter-9.vami-password-max-age' $vn 'vCenter' 'root password max days' 'no forced expiry (baseline); 90 under STIG/PCI' $v $(if ($Framework -ne 'Baseline') { Get-PF ([int]$v -gt 0 -and [int]$v -le 90) } else { 'Review' }) }
  $s = Get-CisSvc 'com.vmware.appliance.networking.firewall.inbound'; if ($s) { $v = @($s.get()); Add-Result 'vcenter-9.vami-firewall-restrict-access' $vn 'vCenter' 'inbound firewall rules' 'authorised networks only' $v.Count $(if ($v.Count) { 'Review' } else { 'Fail' }) }
  $s = Get-CisSvc 'com.vmware.appliance.logging.forwarding'; if ($s) { $v = @($s.get()); Add-Result 'vcenter-9.log-forwarding' $vn 'vCenter' 'log forwarding targets' 'site log server' (($v | ForEach-Object hostname) -join ', ') (Get-PF ($v.Count -gt 0)) }
  $s = Get-CisSvc 'com.vmware.appliance.ntp'; if ($s) { $v = @($s.get()); Add-Result 'vcenter-9.time' $vn 'vCenter' 'NTP sources' '4 or more, never exactly 2' ($v -join ', ') $(if ($v.Count -ge 4) { 'Pass' } elseif ($v.Count -in 0, 2) { 'Fail' } else { 'Review' }) }
} else { foreach ($id in $cisIds) { Add-Result $id $vn 'vCenter' 'appliance API' 'see article' 'CIS connection not available' 'Manual' 'Run Connect-CisServer to automate' } }

# Distributed switches: only when they exist
$vdsList = @(Get-VDSwitch -ErrorAction SilentlyContinue)
if (-not $vdsList) { foreach ($id in $VdsIds) { Add-Result $id $vn 'VDS' 'distributed switch' 'see article' 'no distributed switches' 'N/A' } }
foreach ($vds in $vdsList) {
  $sp = $vds | Get-VDSecurityPolicy
  Add-Result 'vcenter-9.network-reject-forged-transmit-dvportgroup' $vds.Name 'VDS' 'forged transmits' 'Reject' $(if ($sp.ForgedTransmits) { 'Accept' } else { 'Reject' }) (Get-PF (-not $sp.ForgedTransmits))
  Add-Result 'vcenter-9.network-reject-mac-changes-dvportgroup' $vds.Name 'VDS' 'MAC address changes' 'Reject' $(if ($sp.MacChanges) { 'Accept' } else { 'Reject' }) (Get-PF (-not $sp.MacChanges))
  Add-Result 'vcenter-9.network-reject-promiscuous-mode-dvportgroup' $vds.Name 'VDS' 'promiscuous mode' 'Reject' $(if ($sp.AllowPromiscuous) { 'Accept' } else { 'Reject' }) (Get-PF (-not $sp.AllowPromiscuous))
  $op = $vds.ExtensionData.Config.LinkDiscoveryProtocolConfig.Operation
  Add-Result 'vcenter-9.network-restrict-discovery-protocol' $vds.Name 'VDS' 'CDP/LLDP operation' 'none, unless used on purpose' $op $(if ($op -eq 'none') { 'Pass' } else { 'Review' })
  $nf = $vds.ExtensionData.Config.IpfixConfig.CollectorIpAddress
  Add-Result 'vcenter-9.network-restrict-netflow-usage' $vds.Name 'VDS' 'NetFlow collector' 'none, or an authorised collector' $nf $(if ([string]::IsNullOrWhiteSpace($nf)) { 'Pass' } else { 'Review' })
  $vs = @($vds.ExtensionData.Config.VspanSession)
  Add-Result 'vcenter-9.network-restrict-port-mirroring' $vds.Name 'VDS' 'port mirroring sessions' 'none, or authorised' (($vs | ForEach-Object Name) -join ', ') $(if ($vs.Count) { 'Review' } else { 'Pass' })
  foreach ($pg in Get-VDPortgroup -VDSwitch $vds | Where-Object { -not $_.IsUplink }) {
    $l = "$($vds.Name)/$($pg.Name)"; $ps = $pg | Get-VDSecurityPolicy; $pol = $pg.ExtensionData.Config.Policy
    if ($ps.ForgedTransmits)   { Add-Result 'vcenter-9.network-reject-forged-transmit-dvportgroup' $l 'VDS' 'forged transmits' 'Reject' 'Accept' 'Fail' }
    if ($ps.MacChanges)        { Add-Result 'vcenter-9.network-reject-mac-changes-dvportgroup' $l 'VDS' 'MAC address changes' 'Reject' 'Accept' 'Fail' }
    if ($ps.AllowPromiscuous)  { Add-Result 'vcenter-9.network-reject-promiscuous-mode-dvportgroup' $l 'VDS' 'promiscuous mode' 'Reject' 'Accept' 'Fail' }
    if ($pg.ExtensionData.Config.DefaultPortConfig.MacManagementPolicy.MacLearningPolicy.Enabled) { Add-Result 'vcenter-9.network-mac-learning' $l 'VDS' 'MAC learning' 'disabled, unless used on purpose' 'enabled' 'Review' }
    if (-not $pol.PortConfigResetAtDisconnect) { Add-Result 'vcenter-9.network-reset-port' $l 'VDS' 'reset port at disconnect' 'enabled' 'disabled' 'Fail' }
    $ov = 'VlanOverrideAllowed', 'UplinkTeamingOverrideAllowed', 'SecurityPolicyOverrideAllowed', 'IpfixOverrideAllowed', 'MacManagementOverrideAllowed', 'NetworkResourcePoolOverrideAllowed', 'TrafficFilterOverrideAllowed', 'ShapingOverrideAllowed', 'VendorConfigOverrideAllowed', 'LivePortMovingAllowed' | Where-Object { $pol.$_ }
    if ($ov) { Add-Result 'vcenter-9.network-restrict-port-level-overrides' $l 'VDS' 'port-level overrides' 'block-ports override only' ($ov -join ', ') 'Fail' }
    if ("$($pg.VlanConfiguration)" -match 'Trunk') { Add-Result 'vcenter-9.network-vgt' $l 'VDS' 'VLAN trunking to guests' 'not configured, unless authorised' $pg.VlanConfiguration 'Review' }
  }
}
# Secure-and-Fast and resilience checks per cluster, switch and datastore
foreach ($cl in Get-Cluster -ErrorAction SilentlyContinue) {
  Add-Result 'vcenter-9.drs' $cl.Name 'Cluster' 'DRS' 'enabled, fully automated' "enabled=$($cl.DrsEnabled) level=$($cl.DrsAutomationLevel)" (Get-PF ($cl.DrsEnabled -and "$($cl.DrsAutomationLevel)" -eq 'FullyAutomated'))
  Add-Result 'vcenter-9.service-resilience-ha' $cl.Name 'Cluster' 'vSphere HA' 'enabled' $cl.HAEnabled (Get-PF ($cl.HAEnabled -eq $true))
  Add-Result 'vcenter-9.service-resilience-evc' $cl.Name 'Cluster' 'EVC mode' 'configured' $cl.EVCMode $(if ($cl.EVCMode) { 'Pass' } else { 'Fail' })
}
if (-not $vdsList) { Add-Result 'vcenter-9.network-nioc' $vn 'VDS' 'Network I/O Control' 'enabled' 'no distributed switches' 'N/A' }
foreach ($vds in $vdsList) {
  $nioc = $vds.ExtensionData.Config.NetworkResourceManagementEnabled
  Add-Result 'vcenter-9.network-nioc' $vds.Name 'VDS' 'Network I/O Control' 'enabled' $nioc (Get-PF ($nioc -eq $true))
}
foreach ($ds in Get-Datastore -ErrorAction SilentlyContinue | Where-Object { $_.Type -in 'VMFS', 'NFS', 'NFS41' }) {
  Add-Result 'sf9.storage-io-control' $ds.Name 'Datastore' 'Storage I/O Control' 'enabled on shared datastores' $ds.StorageIOControlEnabled $(if ($ds.StorageIOControlEnabled) { 'Pass' } else { 'Review' })
}


# ---------------------------------------------------------------- virtual machines
foreach ($vm in $vms) {
  $n = $vm.Name; $a = Get-AdvMap $vm; $cfg = $vm.ExtensionData.Config
  if ($cfg.ManagedBy -and $cfg.ManagedBy.ExtensionKey -match 'vcls|vlcm|wcp') { Add-Result 'info' $n 'VM' 'Managed by' 'n/a' $cfg.ManagedBy.ExtensionKey 'N/A' 'VMware-managed system VM: do not change'; continue }
  foreach ($c in $VmAdv) { Test-Setting $c $n 'VM' $a[$c.Name] ($a.ContainsKey($c.Name)) }
  $bt = $a['bios.bootDeviceClasses']
  Add-Result 'vm-9.efi-boot-types' $n 'VM' 'bios.bootDeviceClasses' 'allow:hd once installed (Advanced)' $bt $(if (Test-Value $bt 'allow:hd' 'eq') { 'Pass' } else { 'Review' })
  $flt = @($a.Keys | Where-Object { $_ -like 'ethernet*.filter*.name*' })
  Add-Result 'vm-9.dvfilter' $n 'VM' 'dvfilter entries' 'none, or an authorised product' ($flt -join ', ') $(if ($flt) { 'Review' } else { 'Pass' })
  Add-Result 'vm-9.transparentpagesharing-inter-vm-enabled' $n 'VM' 'sched.mem.pshare.salt' 'not present' $(if ($a.ContainsKey('sched.mem.pshare.salt')) { $a['sched.mem.pshare.salt'] } else { '<undefined>' }) (Get-PF (-not $a.ContainsKey('sched.mem.pshare.salt')))
  $pt = @(Get-PassthroughDevice -VM $vm -ErrorAction SilentlyContinue)
  Add-Result 'vm-9.pci-passthrough' $n 'VM' 'passthrough devices' 'none, or approved' $pt.Count $(if ($pt.Count) { 'Review' } else { 'Pass' })
  Add-Result 'vm-9.log-enable' $n 'VM' 'diagnostic logging' 'enabled' $cfg.Flags.EnableLogging (Get-PF ($cfg.Flags.EnableLogging -eq $true))
  Add-Result 'vm-9.vmotion-encrypted' $n 'VM' 'vMotion encryption' 'required' $cfg.MigrateEncryption (Get-PF ($cfg.MigrateEncryption -eq 'required'))
  Add-Result 'vm-9.ft-encrypted' $n 'VM' 'Fault Tolerance encryption' 'ftEncryptionRequired' $cfg.FtEncryptionMode (Get-PF ($cfg.FtEncryptionMode -eq 'ftEncryptionRequired'))
  if ($cfg.Firmware -eq 'efi') { Add-Result 'vm-9.secure-boot' $n 'VM' 'guest Secure Boot' 'enabled' $cfg.BootOptions.EfiSecureBootEnabled (Get-PF ($cfg.BootOptions.EfiSecureBootEnabled -eq $true)) }
  else { Add-Result 'vm-9.secure-boot' $n 'VM' 'guest Secure Boot' 'enabled (needs EFI firmware)' "firmware=$($cfg.Firmware)" 'Fail' 'BIOS firmware cannot use Secure Boot' }
  $hv = [int]("$($vm.HardwareVersion)" -replace '\D', '')
  Add-Result 'vm-9.virtual-hardware' $n 'VM' 'virtual hardware' 'vmx-17 or newer' $vm.HardwareVersion (Get-PF ($hv -ge 17))
  $ts = $vm.ExtensionData.Guest.ToolsVersionStatus2
  Add-Result 'guest-9.tools-updates' $n 'VM' 'VMware Tools' 'current' "$($vm.Guest.ToolsVersion) ($ts)" $(if ($ts -eq 'guestToolsCurrent') { 'Pass' } elseif ($ts -eq 'guestToolsNotInstalled') { 'Fail' } else { 'Review' })
  $devs = $cfg.Hardware.Device | Where-Object { $_.PSObject.TypeNames[0] -match $ExtraDevices } | ForEach-Object { $_.DeviceInfo.Label }
  Add-Result 'vm-9.remove-unnecessary-devices' $n 'VM' 'extra virtual hardware' 'none, or documented' ($devs -join ', ') $(if ($devs) { 'Review' } else { 'Pass' })
  # Secure-and-Fast checks
  $nics = @($cfg.Hardware.Device | Where-Object { $_.PSObject.TypeNames[0] -match 'VirtualE1000|VirtualPCNet32|VirtualVmxnet2|VirtualVmxnet$' } | ForEach-Object { $_.DeviceInfo.Label })
  Add-Result 'sf9.paravirtual-devices' $n 'VM' 'emulated network adapters' 'none (use VMXNET3)' ($nics -join ', ') $(if ($nics) { 'Fail' } else { 'Pass' })
  $lim = $vm.ExtensionData.ResourceConfig.MemoryAllocation.Limit
  Add-Result 'sf9.no-restrictive-memory-limits' $n 'VM' 'memory limit (MB)' "unlimited or >= $($vm.MemoryMB)" $lim (Get-PF (($lim -eq -1) -or ($null -eq $lim) -or ($lim -ge $vm.MemoryMB)))
  $np = @($cfg.Hardware.Device | Where-Object { $_.Backing -and "$($_.Backing.DiskMode)" -match 'independent_nonpersistent' } | ForEach-Object { $_.DeviceInfo.Label })
  Add-Result 'vm-9.persistent-disk' $n 'VM' 'independent non-persistent disks' 'none' ($np -join ', ') $(if ($np) { 'Fail' } else { 'Pass' })
  $old = @(Get-Snapshot -VM $vm -ErrorAction SilentlyContinue | Where-Object { $_.Created -lt (Get-Date).AddDays(-3) } | ForEach-Object { "$($_.Name) ($($_.Created.ToString('yyyy-MM-dd')))" })
  Add-Result 'sf9.snapshot-hygiene' $n 'VM' 'snapshots older than 3 days' 'none' ($old -join ', ') $(if ($old) { 'Review' } else { 'Pass' })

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
  Tool = 'Invoke-SecureFast9Audit.ps1'; Article = 'https://ikonstas70.github.io/articles/vsphere-9-secure-and-fast-baseline'; Profile = $Framework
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
Write-Information -InformationAction Continue "Report written to $OutDir (results.csv, scores.csv, evidence.json, report.html)"
