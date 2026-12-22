#!/bin/sh
set -e
sed -i 's/bgpd=no/bgpd=yes/' /etc/frr/daemons
touch /etc/frr/vtysh.conf
chown frr:frrvty /etc/frr/vtysh.conf 2>/dev/null || chown frr:frr /etc/frr/vtysh.conf
cat > /etc/frr/frr.conf << 'EOF'
frr version 8.5.4
frr defaults traditional
hostname spine
no ipv6 forwarding
service integrated-vtysh-config
!
interface eth1
 ip address 10.0.1.2/30
!
interface eth2
 ip address 10.0.2.2/30
!
interface eth3
 ip address 10.0.3.2/30
!
router bgp 65000
 bgp router-id 10.0.1.2
 no bgp ebgp-requires-policy
 no bgp default ipv4-unicast
 neighbor 10.0.1.1 remote-as 65000
 neighbor 10.0.2.1 remote-as 65000
 neighbor 10.0.3.1 remote-as 65000
 !
 address-family ipv4 unicast
  neighbor 10.0.1.1 activate
  neighbor 10.0.2.1 activate
  neighbor 10.0.3.1 activate
  neighbor 10.0.1.1 route-reflector-client
  neighbor 10.0.2.1 route-reflector-client
  neighbor 10.0.3.1 route-reflector-client
  neighbor 10.0.1.1 next-hop-self force
  neighbor 10.0.2.1 next-hop-self force
  neighbor 10.0.3.1 next-hop-self force
 exit-address-family
 !
 address-family l2vpn evpn
  neighbor 10.0.1.1 activate
  neighbor 10.0.2.1 activate
  neighbor 10.0.3.1 activate
  neighbor 10.0.1.1 route-reflector-client
  neighbor 10.0.2.1 route-reflector-client
  neighbor 10.0.3.1 route-reflector-client
 exit-address-family
!
line vty
!
EOF
chown frr:frr /etc/frr/frr.conf
chmod 640 /etc/frr/frr.conf
ip addr add 10.0.1.2/30 dev eth1 2>/dev/null || true
ip addr add 10.0.2.2/30 dev eth2 2>/dev/null || true
ip addr add 10.0.3.2/30 dev eth3
pidof bgpd >/dev/null || /usr/lib/frr/bgpd -d -F traditional -A 127.0.0.1
vtysh -f /etc/frr/frr.conf
echo SPINE_DONE
