#!/usr/bin/env bash

set -euo pipefail
set -x

DNS_CONF="/etc/dnsmasq.conf"

DNS_LIST_IPV4=""
OLD_IFS="${IFS}"
IFS=","
for DNS in ${DNS_IPV4}; do
  DNS_LIST_IPV4="${DNS_LIST_IPV4}server=${DNS}
"
done
IFS="${OLD_IFS}"

cat <<DNSEOF > "${DNS_CONF}"
address=/api.${CLUSTER_DOMAIN}/${API_VIP}
address=/api-int.${CLUSTER_DOMAIN}/${API_VIP}
address=/.apps.${CLUSTER_DOMAIN}/${INGRESS_VIP}

${DNS_LIST_IPV4}
DNSEOF

echo "DNS config:"
cat "${DNS_CONF}"

ip vrf exec "${VRF_NAME}" dnsmasq -d \
  --conf-file="${DNS_CONF}" \
  --no-dhcp-interface="lo" \
  --listen-address="${LISTEN_ADDRESS_IPV4}" \
  --no-resolv \
  --no-hosts
