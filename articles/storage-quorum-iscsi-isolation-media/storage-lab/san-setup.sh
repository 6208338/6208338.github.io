#!/bin/sh
# Lab storage array: two targets on Fabric A, separate quorum target, per-IQN ACLs, mutual CHAP.
tgtd -f >/var/log/tgtd.log 2>&1 &
sleep 1
P=iqn.2019-04.com.example
truncate -s 512M /srv/datastore01.img; truncate -s 64M /srv/quorum01.img
tgtadm --lld iscsi --op new --mode target --tid 1 -T $P:storage.san01.datastore01
tgtadm --lld iscsi --op new --mode logicalunit --tid 1 --lun 1 -b /srv/datastore01.img
tgtadm --lld iscsi --op new --mode target --tid 2 -T $P:storage.san01.quorum01
tgtadm --lld iscsi --op new --mode logicalunit --tid 2 --lun 1 -b /srv/quorum01.img
for H in esxi.dc1.esxi-host-01 esxi.dc1.esxi-host-02; do
  tgtadm --lld iscsi --op bind --mode target --tid 1 -Q $P:$H
  tgtadm --lld iscsi --op bind --mode target --tid 2 -Q $P:$H
done
# Common shortcut on the datastore target: trust the whole storage VLAN (step 3 removes it)
tgtadm --lld iscsi --op bind --mode target --tid 1 -I 192.0.2.0/24
tgtadm --lld iscsi --op new --mode account --user host-chap --password LabOnlySecret1
tgtadm --lld iscsi --op bind --mode account --tid 1 --user host-chap
tgtadm --lld iscsi --op bind --mode account --tid 2 --user host-chap
echo san-ready
