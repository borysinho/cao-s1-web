# Despliegue continuo de EntradasYa en EKS

Un push a `development` ejecuta la CI de su repositorio. Tras publicar y verificar la imagen en GHCR, el job **Desplegar en Amazon EKS** conserva su digest al copiarla a ECR y espera a que Kubernetes tenga disponible el Deployment correspondiente. Los pull requests y los pushes a `main` ejecutan la CI y la publicación según las reglas existentes.

GitHub Actions usa OIDC para asumir un rol limitado a su repositorio ECR y a su función Lambda. Lambda accede al endpoint privado del clúster `entradasya` de `us-east-2`. Los ocho Deployments, los repositorios ECR y el namespace `entradasya` deben existir. Los Services, las instancias dedicadas de PostgreSQL y Mailpit se aprovisionan con los [manifiestos de Kubernetes](../kubernetes/README.md). Los despliegues de aplicación cambian la referencia a la imagen y conservan los datos y la configuración de Kubernetes.

## Configurar la infraestructura de CD

Desde este directorio, ejecuta `./bootstrap.sh` con acceso administrativo a AWS y a EKS. El script aplica el RBAC, reutiliza o crea el proveedor OIDC de GitHub y despliega el stack `entradasya-github-cd`. Usa `~/.kube/entradasya-eks` o el archivo indicado en `ENTRADASYA_KUBECONFIG`. Las funciones comparten subredes privadas y solo necesitan acceso al puerto 443 del plano de control.

## Verificar un push

Abre Actions en el repositorio donde se hizo el push y revisa **Desplegar en Amazon EKS**. El resumen indica el digest efectivo y si el rollout terminó. Una ejecución que llega después de una más nueva se marca como `superseded`.

```bash
kubectl --kubeconfig ~/.kube/entradasya-eks -n entradasya get deployments \
  -o custom-columns='SERVICIO:.metadata.name,LISTOS:.status.readyReplicas,IMAGEN:.spec.template.spec.containers[0].image'
```

Para retirar el CD, elimina primero el stack `entradasya-github-cd` antes de retirar la VPC. El proveedor OIDC de GitHub puede ser compartido por otros proyectos.
