#!/bin/sh
set -eu
touch /etc/frr/vtysh.conf
ip link set eth1 up
ip addr add 10.0.3.1/30 dev eth1
ip addr add 3.3.3.3/32 dev lo
ip link add br0 type bridge vlan_filtering 1 vlan_default_pvid 0
ip link add vxlan10 type vxlan id 10 local 3.3.3.3 dstport 4789 nolearning
ip link set br0 up
ip link set eth2 master br0 up
ip link set vxlan10 master br0 up
bridge link set dev vxlan10 learning off
bridge vlan add vid 10 dev eth2
bridge vlan add vid 10 dev vxlan10 pvid untagged
bridge vlan add vid 10 dev br0 self

cat > /etc/frr/frr.conf <<'EOF'
hostname leaf3
router bgp 65000
 bgp router-id 3.3.3.3
 no bgp default ipv4-unicast
 neighbor 10.0.3.2 remote-as 65000
 neighbor 10.0.3.2 update-source eth1
 address-family ipv4 unicast
  network 3.3.3.3/32
  neighbor 10.0.3.2 activate
 exit-address-family
 address-family l2vpn evpn
  neighbor 10.0.3.2 activate
  advertise-all-vni
 exit-address-family
EOF
chown frr:frr /etc/frr/frr.conf
chmod 640 /etc/frr/frr.conf
pidof bgpd >/dev/null || /usr/lib/frr/bgpd -d -F traditional -A 127.0.0.1
vtysh -f /etc/frr/frr.conf
