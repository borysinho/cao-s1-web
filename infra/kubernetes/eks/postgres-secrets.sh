#!/usr/bin/env bash
set -euo pipefail

kubeconfig="${ENTRADASYA_KUBECONFIG:-$HOME/.kube/entradasya-eks}"
kube=(kubectl --kubeconfig "$kubeconfig" --context entradasya-eks -n entradasya --request-timeout=20s)

if [[ -n "$("${kube[@]}" get secret entradasya-postgres --ignore-not-found -o name)" ]]; then
  exit
fi

bound="$("${kube[@]}" get pvc -l entradasya.dev/postgres=dedicated -o jsonpath='{.items[?(@.status.phase=="Bound")].metadata.name}')"
if [[ -n "$bound" ]]; then
  echo "Recupera el Secret entradasya-postgres antes de montar los discos de PostgreSQL existentes." >&2
  exit 1
fi

"${kube[@]}" get secret entradasya-runtime -o json | python3 -c '
import base64
import json
import secrets
import sys
from urllib.parse import quote

original = json.load(sys.stdin)["data"]
values = {}
for service in ("auth", "checkin", "events", "notifications", "orders", "payments", "tickets"):
    name = service.upper()
    db_key = f"{name}_DB_PASSWORD"
    password = base64.b64decode(original[db_key]).decode() if db_key in original else secrets.token_hex(32)
    values[db_key] = password
    values[f"{name}_ADMIN_PASSWORD"] = secrets.token_hex(32)
    encoded = quote(password, safe="")
    values[f"{name}_DATABASE_URL"] = f"postgresql://{service}_app:{encoded}@127.0.0.1:5432/{service}_db"

json.dump({
    "apiVersion": "v1",
    "kind": "Secret",
    "metadata": {"name": "entradasya-postgres", "namespace": "entradasya"},
    "type": "Opaque",
    "stringData": values,
}, sys.stdout)
' | "${kube[@]}" create -f -
