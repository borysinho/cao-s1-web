#!/usr/bin/env bash
set -euo pipefail

directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
region=us-east-2
cluster=entradasya
account="$(aws sts get-caller-identity --query Account --output text)"
provider="arn:aws:iam::$account:oidc-provider/token.actions.githubusercontent.com"
kubeconfig="${ENTRADASYA_KUBECONFIG:-$HOME/.kube/entradasya-eks}"
body="$(mktemp)"
trap 'rm -f -- "$body"' EXIT

read -r endpoint ca vpc cluster_group web_cidrs < <(
  aws eks describe-cluster --region "$region" --name "$cluster" \
    --query 'cluster.[endpoint,certificateAuthority.data,resourcesVpcConfig.vpcId,resourcesVpcConfig.clusterSecurityGroupId,join(`,`,resourcesVpcConfig.publicAccessCidrs)]' --output text
)
python3 - "$web_cidrs" <<'PYTHON'
import ipaddress
import sys

networks = [ipaddress.IPv4Network(value) for value in sys.argv[1].split(",")]
if any(network.prefixlen == 0 for network in networks):
    raise SystemExit("El entorno de práctica requiere una lista de origen IPv4 restringida.")
PYTHON
subnets="$(aws ec2 describe-subnets --region "$region" --filters "Name=vpc-id,Values=$vpc" \
  --query 'join(`,`, Subnets[?MapPublicIpOnLaunch==`false`].SubnetId)' --output text)"
[[ "$subnets" == subnet-*,subnet-* ]]

python3 "$directory/template.py" > "$body"
aws cloudformation validate-template --region "$region" --template-body "file://$body" >/dev/null
if ! aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$provider" >/dev/null 2>&1; then
  aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com \
    --client-id-list sts.amazonaws.com >/dev/null
fi

kubectl --kubeconfig "$kubeconfig" --context entradasya-eks apply -f "$directory/rbac.yaml"
aws cloudformation deploy --region "$region" --stack-name entradasya-github-cd \
  --template-file "$body" --capabilities CAPABILITY_NAMED_IAM --no-fail-on-empty-changeset \
  --parameter-overrides "Cluster=$cluster" "ClusterEndpoint=$endpoint" "ClusterCA=$ca" \
    "VpcId=$vpc" "ClusterSecurityGroup=$cluster_group" "PrivateSubnets=$subnets" "GitHubProvider=$provider" \
    "WebSourceCidrs=$web_cidrs"
