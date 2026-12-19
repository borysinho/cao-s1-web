#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
region=us-east-2
cluster=entradasya
namespace=entradasya
tag="${1:?Indica una etiqueta que ya esté publicada en ECR}"
[[ "$tag" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$ ]]

account="$(aws sts get-caller-identity --query Account --output text)"
registry="$account.dkr.ecr.$region.amazonaws.com"
kubeconfig="${ENTRADASYA_KUBECONFIG:-$HOME/.kube/entradasya-eks}"
kube=(kubectl --kubeconfig "$kubeconfig" --context entradasya-eks)
stage="$(mktemp -d "$root/.eks-release.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT

cat > "$stage/kustomization.yaml" <<'KUSTOMIZATION'
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ../eks
images:
KUSTOMIZATION
services=(auth events orders payments tickets notifications checkin web)
for service in "${services[@]}" mailpit; do
  digest="$(aws ecr describe-images --region "$region" --repository-name "entradasya/$service" \
    --image-ids "imageTag=$tag" --query 'imageDetails[0].imageDigest' --output text)"
  [[ "$digest" =~ ^sha256:[a-f0-9]{64}$ ]]
  cat >> "$stage/kustomization.yaml" <<IMAGE
  - name: entradasya/$service
    newName: $registry/entradasya/$service
    digest: $digest
IMAGE
done

aws eks update-kubeconfig --name "$cluster" --region "$region" --alias entradasya-eks --kubeconfig "$kubeconfig"
"${kube[@]}" apply -f "$root/base/namespace.yaml"
legacy_replicas="$("${kube[@]}" -n "$namespace" get statefulset postgres --ignore-not-found -o jsonpath='{.spec.replicas}')"
if [[ -n "$legacy_replicas" && "$legacy_replicas" != 0 ]]; then
  echo "El PostgreSQL compartido sigue en uso. Migra sus datos antes de aplicar las bases dedicadas." >&2
  exit 1
fi

secret="$("${kube[@]}" -n "$namespace" get secret entradasya-runtime --ignore-not-found -o name)"
if [[ -z "$secret" ]]; then
  if [[ -n "$("${kube[@]}" -n "$namespace" get pvc -o jsonpath='{.items[?(@.status.phase=="Bound")].metadata.name}')" ]]; then
    echo "Falta entradasya-runtime y ya existe el disco de PostgreSQL. Recupera el Secret correspondiente." >&2
    exit 1
  fi
  python3 - "$namespace" <<'PYTHON' | "${kube[@]}" create -f -
import json
import secrets
import sys

token_keys = ("JWT_SECRET", "EVENTS_ORDERS_TOKEN", "PAYMENTS_ORDERS_TOKEN",
              "TICKETS_ORDERS_TOKEN", "NOTIFICATIONS_ORDERS_TOKEN", "TICKETS_CHECKIN_TOKEN")
values = {key: secrets.token_hex(32) for key in token_keys}

json.dump({
    "apiVersion": "v1",
    "kind": "Secret",
    "metadata": {"name": "entradasya-runtime", "namespace": sys.argv[1]},
    "type": "Opaque",
    "stringData": values,
}, sys.stdout)
PYTHON
fi

"$root/eks/postgres-secrets.sh"
"${kube[@]}" apply -k "$stage"
for service in "${services[@]}"; do
  "${kube[@]}" -n "$namespace" rollout status "deployment/$service" --timeout=6m
done
"${kube[@]}" -n "$namespace" get deploy,svc,pvc
