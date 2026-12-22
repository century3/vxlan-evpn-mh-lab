#!/bin/sh
set -e
host=${1:-2}
case "$host" in 2|3) ;; *) echo "Expected host 2 or 3" >&2; exit 1 ;; esac
if ! ip link add help 2>&1 | grep -q vlan; then
  apk add --no-cache iproute2 >/dev/null
fi
ip link set eth1 up
ip addr del "192.168.1.$host/24" dev eth1 2>/dev/null || true
ip link del eth1.10 2>/dev/null || true
ip link add link eth1 name eth1.10 type vlan id 10
ip addr add "192.168.1.$host/24" dev eth1.10
ip link set eth1.10 up
echo "HOST${host}_DONE"
