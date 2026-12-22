#!/bin/sh
set -e
sed -i 's/bgpd=no/bgpd=yes/' /etc/frr/daemons
touch /etc/frr/vtysh.conf
chown frr:frrvty /etc/frr/vtysh.conf 2>/dev/null || chown frr:frr /etc/frr/vtysh.conf
cat > /etc/frr/frr.conf << 'EOF'
frr version 8.5.4
frr defaults traditional
hostname leaf2
no ipv6 forwarding
service integrated-vtysh-config
!
interface lo
 ip address 2.2.2.2/32
!
interface eth1
 ip address 10.0.2.1/30
 evpn mh uplink
!
interface bond0
 evpn mh es-id 1
 evpn mh es-sys-mac 44:38:39:ff:00:01
!
router bgp 65000
 bgp router-id 2.2.2.2
 no bgp ebgp-requires-policy
 no bgp default ipv4-unicast
 neighbor 10.0.2.2 remote-as 65000
 neighbor 10.0.2.2 update-source eth1
 !
 address-family ipv4 unicast
  network 2.2.2.2/32
  neighbor 10.0.2.2 activate
 exit-address-family
 !
 address-family l2vpn evpn
  neighbor 10.0.2.2 activate
  advertise-all-vni
 exit-address-family
!
line vty
!
EOF
chown frr:frr /etc/frr/frr.conf
chmod 640 /etc/frr/frr.conf
ip addr add 2.2.2.2/32 dev lo 2>/dev/null || true
ip addr add 10.0.2.1/30 dev eth1 2>/dev/null || true
ip route add 10.0.1.0/30 via 10.0.2.2 2>/dev/null || true
ip route add 1.1.1.1/32 via 10.0.2.2 2>/dev/null || true
for d in eth2 eth3 bond0 vxlan10; do
  ip link set "$d" nomaster 2>/dev/null || true
done
ip link set br0 down 2>/dev/null || true
ip link del br0 2>/dev/null || true
ip link set bond0 down 2>/dev/null || true
ip link del bond0 2>/dev/null || true
ip link add bond0 type bond mode 802.3ad miimon 100 lacp_rate fast
ip link set dev bond0 type bond ad_actor_system 44:38:39:ff:00:01
ip link set eth2 down
ip link set eth2 master bond0
ip link set bond0 up
ip link set eth2 up
ip link add vxlan10 type vxlan id 10 local 2.2.2.2 dstport 4789 nolearning 2>/dev/null || true
ip link add br0 type bridge vlan_filtering 1 vlan_default_pvid 0
ip link set br0 up
ip link set vxlan10 master br0
bridge link set dev vxlan10 learning off
ip link set bond0 master br0
ip link set eth3 master br0
ip link set vxlan10 up
ip link set eth3 up
bridge vlan add vid 10 dev bond0
bridge vlan add vid 10 dev eth3
bridge vlan add vid 10 dev vxlan10 pvid untagged
bridge vlan add vid 10 dev br0 self
pidof bgpd >/dev/null || /usr/lib/frr/bgpd -d -F traditional -A 127.0.0.1
vtysh -f /etc/frr/frr.conf
echo LEAF2_DONE
