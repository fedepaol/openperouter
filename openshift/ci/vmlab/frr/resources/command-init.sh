#!/usr/bin/env bash

set -euo pipefail
set -x

echo "Assigning loopback IPs ${LOOPBACK_IPV4} and ${LOOPBACK_IPV6}"
ip address add dev lo "${LOOPBACK_IPV4}"
ip address add dev lo "${LOOPBACK_IPV6}"

echo "Setting SRv6 sysctls..."
sysctl -w net.ipv4.ip_forward=1 >/dev/null
sysctl -w net.ipv6.conf.all.forwarding=1 >/dev/null
sysctl -w net.ipv6.seg6_flowlabel=1 >/dev/null 2>&1 || true
sysctl -w net.ipv6.conf.all.seg6_enabled=1 >/dev/null 2>&1 || true
sysctl -w net.ipv6.conf.default.seg6_enabled=1 >/dev/null 2>&1 || true
sysctl -w "net.ipv6.conf.${VM_IFACE}.seg6_enabled=1" >/dev/null 2>&1 || true
sysctl -w net.ipv6.conf.lo.seg6_enabled=1 >/dev/null 2>&1 || true
sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null 2>&1 || true
sysctl -w net.ipv4.conf.default.rp_filter=0 >/dev/null 2>&1 || true

echo "Adding VRF ${VRF_NAME} with table ${VRF_TABLE}"
ip link add "${VRF_NAME}" type vrf table "${VRF_TABLE}"
ip link set dev "${VRF_NAME}" up
ip link set dev "${HOST_IFACE}" master "${VRF_NAME}"
sysctl -w net.vrf.strict_mode=1

echo "Adding ${VRF_LOOPBACK_NAME} (IPv4: ${VRF_LOOPBACK_IPV4}, IPv6: ${VRF_LOOPBACK_IPV6})"
ip link add "${VRF_LOOPBACK_NAME}" type dummy
ip link set "${VRF_LOOPBACK_NAME}" master "${VRF_NAME}"
ip address add dev "${VRF_LOOPBACK_NAME}" "${VRF_LOOPBACK_IPV4}"
ip address add dev "${VRF_LOOPBACK_NAME}" "${VRF_LOOPBACK_IPV6}"
ip link set dev "${VRF_LOOPBACK_NAME}" up

echo "Assigning IP address ${HOST_IFACE_IP} to device ${HOST_IFACE}"
ip address add dev "${HOST_IFACE}" "${HOST_IFACE_IP}"
