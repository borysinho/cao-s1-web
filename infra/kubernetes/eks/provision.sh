#!/usr/bin/env bash
set -euo pipefail

directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
config="$(mktemp)"
trap 'rm -f -- "$config"' EXIT

admin_ip="${ENTRADASYA_ADMIN_IP:-}"
if [[ -z "$admin_ip" ]]; then
  admin_ip="$(curl -4fsS --max-time 15 https://checkip.amazonaws.com)"
fi
admin_cidr="$(python3 -c 'import ipaddress; import sys; print(f"{ipaddress.IPv4Address(sys.argv[1])}/32")' "$admin_ip")"
sed "s|ADMIN_IPV4_CIDR|$admin_cidr|" "$directory/cluster.yaml" > "$config"
eksctl create cluster -f "$config" --dry-run >/dev/null
eksctl create cluster -f "$config" --write-kubeconfig=false
