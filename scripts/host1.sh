#!/bin/sh
set -e
if ! ip link add help 2>&1 | grep -q vlan; then
  apk add --no-cache iproute2 >/dev/null
fi
ip link set eth1 down 2>/dev/null || true
ip link set eth2 down 2>/dev/null || true
ip link del bond0.10 2>/dev/null || true
ip link del bond0 2>/dev/null || true
ip link add bond0 type bond mode 802.3ad miimon 100 lacp_rate fast
ip link set eth1 master bond0
ip link set eth2 master bond0
ip link set bond0 up
ip link set eth1 up
ip link set eth2 up
ip link add link bond0 name bond0.10 type vlan id 10
ip addr add 192.168.1.1/24 dev bond0.10
ip link set bond0.10 up
# A second MAC on the same ES, with an independent return route.
ip link add probe type vrf table 111
ip link set probe up
ip link add link bond0.10 name test11 address 02:00:00:00:10:11 type macvlan mode bridge
ip link set test11 master probe
ip addr add 192.168.1.11/24 dev test11
ip link set test11 up
echo HOST1_DONE
echo "bond slaves:"
cat /sys/class/net/bond0/bonding/slaves 2>/dev/null || true
cat /sys/class/net/bond0/bonding/active_slave 2>/dev/null || true
