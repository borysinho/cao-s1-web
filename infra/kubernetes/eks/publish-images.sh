#!/usr/bin/env bash
set -euo pipefail

directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
workspace="${ENTRADASYA_WORKSPACE:-$(cd "$directory/../../../.." && pwd)}"
region=us-east-2
tag="${1:?Indica la etiqueta inmutable de esta publicación}"
[[ "$tag" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$ ]]

account="$(aws sts get-caller-identity --query Account --output text)"
registry="$account.dkr.ecr.$region.amazonaws.com"
docker_config="$(mktemp -d)"
trap 'rm -rf -- "$docker_config"' EXIT
export DOCKER_CONFIG="$docker_config"

aws ecr get-login-password --region "$region" |
  docker login --username AWS --password-stdin "$registry" >/dev/null

for service in auth events orders payments tickets notifications checkin web mailpit; do
  repository="entradasya/$service"
  if ! aws ecr describe-repositories --region "$region" --repository-names "$repository" >/dev/null 2>&1; then
    aws ecr create-repository --region "$region" --repository-name "$repository" \
      --image-tag-mutability IMMUTABLE --image-scanning-configuration scanOnPush=true >/dev/null
  fi
  if aws ecr describe-images --region "$region" --repository-name "$repository" \
      --image-ids "imageTag=$tag" >/dev/null 2>&1; then
    printf 'Ya publicada: %s:%s\n' "$repository" "$tag"
    continue
  fi

  image="$registry/$repository:$tag"
  if [[ "$service" == mailpit ]]; then
    docker build --platform linux/amd64 -t "$image" \
      -f "$workspace/entradasya-web/docker/windows/Dockerfile.mailpit" "$workspace/entradasya-web/docker/windows"
  else
    docker build --platform linux/amd64 -t "$image" "$workspace/entradasya-$service"
  fi
  docker push "$image"
done
