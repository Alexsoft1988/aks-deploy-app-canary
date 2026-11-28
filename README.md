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

## Manifiestos simplificados

Todos los recursos de Kubernetes de la aplicación están consolidados en un único archivo: `k8s/app.yml`. Incluye el namespace, ambos Deployments, ambos Services, `TraefikService` e `IngressRoute`. El Deployment canary empieza con cero réplicas y Traefik enruta inicialmente 100 % a stable.

Mantenemos dos Deployments porque stable y canary deben coexistir para poder probar dos versiones al mismo tiempo; no hace falta mantener un YAML por recurso.

### Configurar la aprobación manual de GitHub

El workflow usa el GitHub Environment `canary-approval` en el job `validate`. Para que GitHub pause el job y muestre el botón de aprobación, configura el environment en el repositorio:

1. Ve a **Settings → Environments**.
2. Selecciona o crea **`canary-approval`**.
3. Activa **Required reviewers** y añade tu usuario (o los revisores que correspondan).
4. Guarda los cambios.

Cuando una actualización despliegue canary al 5 %, el job de aprobación quedará en espera. Al aprobarlo desde la página de la ejecución, se ejecutarán las validaciones; si pasan, continuará la promoción. La primera instalación al 100 % stable omite ese job porque no hay canary que aprobar.

## Pipeline secuencial

El workflow se ejecuta manualmente desde **Actions → Canary delivery to AKS → Run workflow**. Detecta si ya existe el Deployment stable:

1. **Primera ejecución:** instala Traefik, aplica `k8s/app.yml` y deja el tráfico en 100 % stable / 0 % canary. No solicita aprobación porque todavía no hay una nueva versión canary que promover.
2. **Ejecuciones posteriores:** actualiza la imagen del Deployment canary y dirige 5 % del tráfico a canary y 95 % a stable.
3. **Approval + Validate canary** (`validate`): espera aprobación manual del environment `canary-approval`; después valida los Services y el endpoint público de Traefik.
4. **Promote** (`promote`): solo si la validación pasa, actualiza stable con la imagen validada, dirige 100 % del tráfico a stable y escala canary a cero.
5. **Rollback** (`rollback`): si falla el despliegue, la validación o la promoción, intenta dirigir el tráfico a stable al 100 %. También se puede lanzar manualmente.

En **Settings → Environments**, crea `canary-approval` y configura **Required reviewers** para que GitHub pause la validación hasta que una persona apruebe.

### Cómo ejecutarlo

1. Abre **Actions → Canary delivery to AKS → Run workflow**.
2. Selecciona la acción `deploy`.
3. En la primera ejecución, el campo `canary_image` se ignora y el tráfico queda 100 % en stable.
4. En ejecuciones posteriores, indica la imagen de la nueva versión en `canary_image` (para este laboratorio, una imagen `argoproj/rollouts-demo:*`).
5. Cuando canary esté al 5 %, el job `validate` quedará esperando aprobación. Aprueba para iniciar las pruebas; si pasan, el job `promote` pasa esa imagen a stable y deja el tráfico al 100 % en stable.
6. Para ejecutar solo un rollback manual, selecciona la acción `rollback`.

El workflow no se ha ejecutado contra tu clúster desde estos cambios; la primera ejecución real confirmará permisos, disponibilidad de recursos e IP pública.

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

Para ver explícitamente los pesos configurados en Traefik (primera instalación: stable = 100 y canary = 0; durante canary: stable = 95 y canary = 5):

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

Al ejecutar el workflow con la acción `deploy`, indica una imagen distinta en `canary_image`, por ejemplo `argoproj/rollouts-demo:yellow`. Para practicar con otras variantes, revisa las etiquetas disponibles en [Docker Hub](https://hub.docker.com/r/argoproj/rollouts-demo/tags).

## Limpieza

Elimina los recursos del laboratorio cuando termines:

```bash
kubectl delete namespace canary-demo
helm uninstall traefik -n traefik
kubectl delete namespace traefik
```

Esto elimina el proxy y sus recursos asociados. Azure puede tardar unos minutos en liberar la IP pública. No elimina el clúster AKS.
