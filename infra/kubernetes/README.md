# EntradasYa en Amazon EKS

El clúster `entradasya` usa Kubernetes 1.37 en `us-east-2`. La configuración crea una VPC dedicada y un nodo administrado `m7i-flex.large` en una subred pública, sin acceso SSH ni NAT Gateway. El endpoint de Kubernetes acepta solicitudes desde la VPC y desde la IPv4 autorizada durante el aprovisionamiento. EKS, EC2, las direcciones IPv4 públicas, EBS y ECR pueden generar cargos.

Kustomize define exactamente ocho Services `ClusterIP`, uno para la web y uno para cada backend. Cada backend tiene un PostgreSQL 17 dedicado que escucha en `127.0.0.1:5432` dentro de su pod. Cada instancia tiene un volumen persistente y una contraseña de administración propios. `notifications` también aloja Mailpit en su pod y lo usa por `127.0.0.1:1025`. Las imágenes de eventos, los PDF y los correos conservan sus PVC separados.

Los deployments con volúmenes usan la estrategia `Recreate`. GitHub Actions actualiza la imagen del contenedor de aplicación y Kubernetes monta el disco de PostgreSQL en el pod nuevo. La configuración está dimensionada para una réplica por backend.

## Aprovisionar y desplegar

Usa una sesión de AWS CLI activa, Docker, `eksctl`, `kubectl`, `curl` y Python 3. Ejecuta los comandos desde la carpeta que contiene los ocho proyectos. En el repositorio web, los manifiestos y scripts viven en `infra/kubernetes`. En esta carpeta de trabajo, `kubernetes` enlaza a esa ubicación. Puedes indicar otra carpeta de clones con `ENTRADASYA_WORKSPACE` al construir las imágenes.

```bash
kubernetes/eks/provision.sh
kubernetes/eks/publish-images.sh <etiqueta>
kubernetes/eks/deploy.sh <etiqueta>
```

`provision.sh` detecta tu IPv4 pública. Puedes pasar `ENTRADASYA_ADMIN_IP` para indicar otra IPv4 administrativa. `deploy.sh` guarda el contexto `entradasya-eks` en `~/.kube/entradasya-eks` y crea los Secrets `entradasya-runtime` y `entradasya-postgres` en el primer despliegue. Conserva ambos mientras existan los discos. Los entornos nuevos arrancan vacíos. Si existe un PostgreSQL compartido activo, migra sus datos antes de aplicar estos manifiestos.

## Acceder y consultar el estado

```bash
kubectl --kubeconfig ~/.kube/entradasya-eks -n entradasya get deploy,sts,pods,svc,pvc
kubectl --kubeconfig ~/.kube/entradasya-eks -n entradasya port-forward svc/web 18088:8080
```

Abre [EntradasYa](http://localhost:18088). Para ver el correo de prueba, ejecuta este comando en otra terminal y abre [Mailpit](http://localhost:18025).

```bash
kubectl --kubeconfig ~/.kube/entradasya-eks -n entradasya port-forward deployment/notifications 18025:8025
```

## Retirar el entorno de práctica

Si ya terminaste y puedes perder los datos de prueba, elimina primero el namespace para que el controlador elimine los discos EBS asociados a los PVC. Luego elimina el clúster y su infraestructura. Estos comandos son destructivos.

```bash
(
  set -e
  kube=(kubectl --kubeconfig "$HOME/.kube/entradasya-eks")
  volumes="$("${kube[@]}" -n entradasya get pvc -o jsonpath='{.items[*].spec.volumeName}')"
  "${kube[@]}" delete namespace entradasya --wait
  for volume in $volumes; do
    "${kube[@]}" wait --for=delete "pv/$volume" --timeout=5m
  done
  eksctl delete cluster --region us-east-2 --name entradasya --wait
)
```

Los repositorios e imágenes `entradasya/*` de ECR se administran por separado.
