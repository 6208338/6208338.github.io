#!/bin/sh
tgtd -f >/var/log/tgtd.log 2>&1 &
sleep 1
truncate -s 128M /srv/staging01.img
tgtadm --lld iscsi --op new --mode target --tid 1 -T iqn.2019-04.com.example:storage.stage01.staging01
tgtadm --lld iscsi --op new --mode logicalunit --tid 1 --lun 1 -b /srv/staging01.img
tgtadm --lld iscsi --op bind --mode target --tid 1 -Q iqn.2019-04.com.example:esxi.dc1.esxi-host-03
tgtadm --lld iscsi --op bind --mode target --tid 1 -I 198.51.100.0/24
echo stage-ready
