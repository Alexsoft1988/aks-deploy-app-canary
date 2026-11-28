# AKS Canary Delivery Lab — GitHub Actions + Traefik

Laboratorio para practicar despliegues canary en un clúster AKS existente. **GitHub Actions controla los porcentajes de tráfico** y Traefik enruta las solicitudes HTTP entre stable y canary.

No se construyen imágenes ni se necesita un Container Registry propio. El laboratorio utiliza imágenes públicas de Argo Rollouts Demo App.

## Qué vas a practicar

- Desplegar una versión stable y una versión canary.
- Repartir tráfico HTTP entre ambas usando pesos de Traefik.
- Cambiar el porcentaje desde `workflow_dispatch` en GitHub Actions.
- Promover canary al 100 % o ejecutar rollback inmediato a stable.
- Volver a stable automáticamente si fallan las validaciones del pipeline.

## Arquitectura

- Namespace de la aplicación: `canary-demo`.
- Namespace del proxy: `traefik`.
- Stable: `argoproj/rollouts-demo:blue`.
- Canary: `argoproj/rollouts-demo:yellow`.
- Traefik se instala mediante el Helm chart oficial y se expone con un Service `LoadBalancer` de Kubernetes.
- Un `TraefikService` ponderado distribuye solicitudes entre `rollouts-demo-stable` y `rollouts-demo-canary`.
- Un `IngressRoute` publica la aplicación a través del entrypoint HTTP `web`.

Traefik admite Weighted Round Robin entre Services de Kubernetes; los pesos representan la distribución configurada y la proporción observada puede variar en muestras pequeñas. Referencia: [documentación oficial de TraefikService](https://doc.traefik.io/traefik/reference/routing-configuration/kubernetes/crd/http/traefikservice/).

## Requisitos previos

1. Un clúster AKS existente y con capacidad para ejecutar dos pods de la aplicación y Traefik.
2. GitHub Actions habilitado en este repositorio.
3. Un Service Principal con permisos suficientes para iniciar sesión, obtener contexto AKS y desplegar recursos Kubernetes.
4. Las cuentas locales de AKS deben estar habilitadas para el modo de autenticación configurado en este workflow (`admin: "true"`). Si no lo están, configura autenticación Microsoft Entra ID/`kubelogin` según la política de tu organización; no habilites cuentas locales sin aprobación.
5. Permisos en Azure para crear el recurso de IP pública asociado al Service `LoadBalancer`, si AKS todavía no tiene uno disponible.
6. Para exigir aprobación antes de promover, crea el environment `canary-approval` en **Settings → Environments** y configura **Required reviewers**. Sin esa protección, GitHub no pausará el job para pedir aprobación.

## Configuración de GitHub

### Secret

En **Settings → Secrets and variables → Actions → Secrets**, configura:

| Nombre | Contenido |
|---|---|
| `AZURE_CREDENTIALS` | JSON del Service Principal con los campos `appId`, `displayName`, `password` y `tenant` |

Ejemplo de estructura (usa tus valores reales en el secreto, no en el repo):

```json
{
  "appId": "<appId>",
  "displayName": "sp-github-aks-deploy-app",
  "password": "<password>",
  "tenant": "<tenant>"
}
```

### Variables

En **Settings → Secrets and variables → Actions → Variables**, configura:

| Variable | Contenido |
|---|---|
| `AZURE_SUBSCRIPTION_ID` | ID de la suscripción que contiene AKS |
| `AZURE_RESOURCE_GROUP` | Resource Group del clúster |
| `AKS_CLUSTER_NAME` | Nombre del clúster |

El workflow usa un Service Principal con secreto y no OIDC, para mantener el ejercicio sencillo.

## Pipeline secuencial

El workflow está dividido en jobs separados y conectados mediante `needs`:

1. **Deploy canary al 5 %** (`deploy-canary`): instala/actualiza Traefik, despliega stable y canary y configura 95 % / 5 %.
2. **Approval + Validate canary** (`validate`): espera la aprobación manual del environment protegido `canary-approval` y, después, valida ambos Services y el endpoint público de Traefik.
3. **Promote** (`promote`): solo empieza si la validación aprobada termina correctamente; entonces envía el 100 % del tráfico a canary.
4. **Rollback** (`rollback`): se ejecuta si falla el despliegue, la validación o la promoción, e intenta devolver el 100 % del tráfico a stable. También puedes lanzarlo manualmente.

### Cómo ejecutarlo

1. Abre **Actions → Canary delivery to AKS → Run workflow**.
2. Selecciona `deploy-canary` para iniciar el flujo secuencial completo.
3. Tras desplegar el 5 %, el job `validate` quedará esperando la aprobación manual.
4. Aprueba el job `validate` desde GitHub; recién entonces se ejecutarán las validaciones.
5. Si las validaciones pasan, `promote` enviará el 100 % del tráfico a canary. Si falla el despliegue, la validación o la promoción, el job de rollback intentará restaurar stable al 100 %.

Para ejecutar solo un rollback manual, lanza el workflow con la acción `rollback`.

El workflow no se ha ejecutado contra tu clúster desde este cambio; la primera ejecución real confirmará permisos, disponibilidad de recursos e IP pública.

## Observar el resultado

Obtén la IP pública de Traefik:

```bash
kubectl get service traefik -n traefik
```

Abre `http://<EXTERNAL-IP>/` y envía varias solicitudes para observar las versiones. La IP puede tardar unos minutos en asignarse.

Para revisar la configuración:

```bash
kubectl get deployments,pods,services -n canary-demo
kubectl get traefikservice,ingressroute -n canary-demo
kubectl get service traefik -n traefik
```

Para ver explícitamente los pesos configurados en Traefik (por ejemplo, stable = 95 y canary = 5):

```bash
kubectl get traefikservice rollouts-demo-split \
  -n canary-demo \
  -o jsonpath='{range .spec.weighted.services[*]}{.name}{" = "}{.weight}{"%"}{"\\n"}{end}'
```

El resultado esperado al inicio es:

```text
rollouts-demo-stable = 95%
rollouts-demo-canary = 5%
```

Esto muestra los pesos configurados, no el porcentaje exacto observado en una muestra de solicitudes.

Para consultar o modificar el reparto manualmente, usa preferentemente GitHub Actions. Así queda el cambio registrado en la ejecución del workflow.

## Rollback automático

Si la validación de los backends o del endpoint público falla después de un cambio de tráfico, el workflow intenta volver a stable al 100 % y escala canary a cero. La ejecución queda fallida para que el problema no pase inadvertido.

El rollback manual está disponible en el selector de acciones de GitHub Actions.

## Simular una versión defectuosa

Cambia la imagen canary en `k8s/canary-deployment.yml` a una variante de prueba publicada por el proyecto, por ejemplo `argoproj/rollouts-demo:bad-yellow`, y vuelve a ejecutar `deploy`. Verifica el resultado en los logs y el comportamiento del rollback. Revisa las etiquetas disponibles en [Docker Hub](https://hub.docker.com/r/argoproj/rollouts-demo/tags).

## Limpieza

Elimina los recursos del laboratorio cuando termines:

```bash
kubectl delete namespace canary-demo
helm uninstall traefik -n traefik
kubectl delete namespace traefik
```

Esto elimina el proxy y sus recursos asociados. Azure puede tardar unos minutos en liberar la IP pública. No elimina el clúster AKS.
