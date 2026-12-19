"""Update one Deployment through its EKS private endpoint."""
import base64
import json
import os
import re
import ssl
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

import boto3


RUN_ANNOTATION = "entradasya.dev/github-run"


def eks_token():
    sts = boto3.client("sts", region_name=os.environ["AWS_REGION"])
    sts.meta.events.register(
        "before-sign.sts.GetCallerIdentity",
        lambda request, **_: request.headers.add_header("x-k8s-aws-id", os.environ["CLUSTER"]),
    )
    url = sts.generate_presigned_url("get_caller_identity", ExpiresIn=60, HttpMethod="GET")
    return "k8s-aws-v1." + base64.urlsafe_b64encode(url.encode()).decode().rstrip("=")


def run_order(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]{1,12}\.[1-9][0-9]{0,5}", value):
        raise ValueError("Número de ejecución o intento inválido.")
    return tuple(map(int, value.split(".")))


def handler(event, context):
    digest = event.get("digest")
    if not isinstance(digest, str) or not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
        raise ValueError("Digest de imagen inválido.")
    run = event.get("run")
    order = run_order(run)
    service = os.environ["DEPLOYMENT"]
    image = f"{os.environ['IMAGE_REPOSITORY']}@{digest}"
    url = f"{os.environ['EKS_ENDPOINT']}/apis/apps/v1/namespaces/entradasya/deployments/{service}"
    tls = ssl.create_default_context(cadata=base64.b64decode(os.environ["EKS_CA"]).decode())
    authorization = "Bearer " + eks_token()

    def request(patch=None):
        headers = {"Authorization": authorization, "Accept": "application/json"}
        data = None
        if patch is not None:
            headers["Content-Type"] = "application/strategic-merge-patch+json"
            data = json.dumps(patch).encode()
        query = Request(url, data=data, headers=headers, method="GET" if data is None else "PATCH")
        with urlopen(query, context=tls, timeout=10) as response:
            return json.load(response)

    for _ in range(8):
        deployment = request()
        metadata = deployment["metadata"]
        previous = metadata.get("annotations", {}).get(RUN_ANNOTATION)
        if previous and run_order(previous) > order:
            return {"status": "superseded", "deployment": service, "run": previous}
        container, = (
            container for container in deployment["spec"]["template"]["spec"]["containers"]
            if container["name"] == service
        )
        if previous == run and container["image"] == image:
            break
        if previous == run:
            raise ValueError("El intento ya está asociado a otra imagen.")
        try:
            deployment = request({
                "metadata": {
                    "resourceVersion": metadata["resourceVersion"],
                    "annotations": {RUN_ANNOTATION: run},
                },
                "spec": {"template": {"spec": {"containers": [{"name": service, "image": image}]}}},
            })
            break
        except HTTPError as error:
            if error.code != 409:
                raise
    else:
        raise RuntimeError("Hubo cambios concurrentes en el Deployment.")

    generation = deployment["metadata"]["generation"]
    while context.get_remaining_time_in_millis() > 15_000:
        deployment = request()
        metadata = deployment["metadata"]
        if metadata.get("annotations", {}).get(RUN_ANNOTATION) != run:
            return {"status": "superseded", "deployment": service}
        status = deployment.get("status", {})
        desired = deployment["spec"].get("replicas", 1)
        if status.get("observedGeneration", 0) >= generation:
            if all(status.get(key, 0) == desired for key in ("replicas", "updatedReplicas", "availableReplicas")):
                return {"status": "ready", "deployment": service, "image": image, "replicas": desired}
            if any(item.get("reason") == "ProgressDeadlineExceeded" for item in status.get("conditions", [])):
                raise RuntimeError(f"Kubernetes reportó ProgressDeadlineExceeded para {service}.")
        time.sleep(5)
    raise TimeoutError(f"El rollout de {service} no alcanzó {desired} réplicas disponibles.")
