#!/bin/bash
# Storage isolation hands-on lab (c) 2026 Ioannis Alexander Konstas, IT Solutions USA, Corp. Code: MIT.
# Userspace only: tgt (iSCSI target) + libiscsi tools in Docker. Documentation addresses (RFC 5737), example.com names.
# Usage: ./run-lab.sh   -> prints every command and its real output; transcript saved to transcript.txt
set -u
cd "$(dirname "$0")"
P=iqn.2019-04.com.example
IMG=storage-lab:1
run() { local h=$1; shift; echo "$h\$ $*"; docker exec "$h" sh -c "$*" 2>&1; echo; }
arr() { echo "san01\$ $*"; docker exec san01 sh -c "$*" 2>&1; echo; }
step() { echo "### $*"; }
{
step "0 build: Fabric A (MTU 9000) + staging network, both internal (no route out)"
docker rm -f san01 stage01 esx01 esx02 esx03 esx04 >/dev/null 2>&1
docker network rm stlab-fabric-a stlab-staging >/dev/null 2>&1
docker network create --internal --subnet 192.0.2.0/24 -o com.docker.network.driver.mtu=9000 stlab-fabric-a >/dev/null
docker network create --internal --subnet 198.51.100.0/24 stlab-staging >/dev/null
docker run -d --name san01 --hostname san01 --network stlab-fabric-a --ip 192.0.2.10 -v "$PWD":/lab $IMG sh -c '/lab/san-setup.sh; sleep infinity' >/dev/null
docker run -d --name stage01 --hostname stage01 --network stlab-staging --ip 198.51.100.10 -v "$PWD":/lab $IMG sh -c '/lab/stage-setup.sh; sleep infinity' >/dev/null
mk() { docker run -d --cap-add NET_ADMIN --name $1 --hostname $1 --network $2 --ip $3 $IMG sh -c "echo $4 > /etc/iqn; sleep infinity" >/dev/null; }
mk esx01 stlab-fabric-a 192.0.2.21 $P:esxi.dc1.esxi-host-01
mk esx02 stlab-fabric-a 192.0.2.22 $P:esxi.dc1.esxi-host-02
mk esx04 stlab-fabric-a 192.0.2.24 $P:esxi.dc1.esxi-host-01      # cloned from esx01's template
mk esx03 stlab-staging  198.51.100.23 $P:esxi.dc1.esxi-host-03  # brand-new host, staging only
sleep 4
C='host-chap%LabOnlySecret1'
DS="$P:storage.san01.datastore01"; QU="$P:storage.san01.quorum01"

step "1 IQN registry check: every host must be unique"
for h in esx01 esx02 esx04 esx03; do echo "$h  $(docker exec $h cat /etc/iqn)"; done | tee /tmp/stlab-iqn.txt
echo; echo "registry\$ duplicates:"; awk '{print $2}' /tmp/stlab-iqn.txt | sort | uniq -d; echo

step "2 discovery from a registered host (CHAP)"
run esx01 "iscsi-ls -s -i \$(cat /etc/iqn) iscsi://$C@192.0.2.10"

step "3 trust-by-subnet: array ACL allows the whole storage VLAN"
arr "tgtadm --lld iscsi --op show --mode target | sed -n '/datastore01/,/^Target 2/p' | sed -n '/ACL information/,\$p' | grep -v '^Target'"
run esx02 "iscsi-readcapacity16 -s -i $P:esxi.dc1.esxi-host-99 iscsi://$C@192.0.2.10/$DS/1"
step "3b fix: remove the subnet rule, allow registered IQNs only"
arr "tgtadm --lld iscsi --op unbind --mode target --tid 1 -I 192.0.2.0/24"
run esx02 "iscsi-readcapacity16 -s -i $P:esxi.dc1.esxi-host-99 iscsi://$C@192.0.2.10/$DS/1"
run esx02 "iscsi-readcapacity16 -s -i \$(cat /etc/iqn) iscsi://$C@192.0.2.10/$DS/1"

step "4 CHAP: wrong secret, no secret"
run esx02 "iscsi-readcapacity16 -s -i \$(cat /etc/iqn) iscsi://host-chap%WrongSecret99@192.0.2.10/$DS/1"
run esx02 "iscsi-readcapacity16 -s -i \$(cat /etc/iqn) iscsi://192.0.2.10/$DS/1"

step "5 the clone: esx04 carries esx01's IQN and CHAP"
docker exec -d esx01 sh -c "iscsi-perf -i \$(cat /etc/iqn) iscsi://$C@192.0.2.10/$QU/1 >/dev/null 2>&1"
docker exec -d esx04 sh -c "iscsi-perf -i \$(cat /etc/iqn) iscsi://$C@192.0.2.10/$QU/1 >/dev/null 2>&1"
sleep 3
arr "tgtadm --lld iscsi --op show --mode target | sed -n '/quorum01/,/LUN information/p' | grep -E 'Initiator|IP Address'"
docker exec esx01 pkill iscsi-perf; docker exec esx04 pkill iscsi-perf

step "6 staging: the new host cannot see production"
run esx03 "nc -zv -w 3 192.0.2.10 3260"
run esx03 "iscsi-ls -s -i \$(cat /etc/iqn) iscsi://198.51.100.10"

step "7 promote esx03: datastore ACL only, never the quorum target"
docker network connect --ip 192.0.2.23 stlab-fabric-a esx03
arr "tgtadm --lld iscsi --op bind --mode target --tid 1 -Q $P:esxi.dc1.esxi-host-03"
run esx03 "iscsi-readcapacity16 -s -i \$(cat /etc/iqn) iscsi://$C@192.0.2.10/$DS/1"
run esx03 "iscsi-readcapacity16 -s -i \$(cat /etc/iqn) iscsi://$C@192.0.2.10/$QU/1"

step "8 jumbo frames end to end"
run esx01 "ip -o link show eth0 | grep -o 'mtu [0-9]*'"
run esx01 "ping -M do -s 8972 -c 2 -W 2 192.0.2.22 | tail -2"
run esx02 "ip link set eth0 mtu 1500"
run esx01 "ping -M do -s 8972 -c 2 -W 2 192.0.2.22 | tail -2"
run esx02 "ip link set eth0 mtu 9000"
} 2>&1 | tee transcript.txt
