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

## Desplegar la aplicación

1. Abre **Actions → Canary delivery to AKS**.
2. Pulsa **Run workflow**.
3. Selecciona `deploy`.
4. Ejecuta el workflow y espera a que terminen las validaciones.

El primer despliegue instala o actualiza Traefik, crea los Services de la aplicación, despliega stable y canary, configura inicialmente los pesos **95 % stable / 5 % canary** y valida ambos backends.

El workflow no se ha ejecutado contra tu clúster desde este cambio; la primera ejecución real confirmará permisos, disponibilidad de recursos e IP pública.

## Controlar el tráfico desde GitHub Actions

Abre **Actions → Canary delivery to AKS → Run workflow**.

| Acción | Efecto |
|---|---|
| `deploy` | Despliega ambas versiones y configura 95/5 |
| `set-traffic` con `5` | 95 % stable / 5 % canary |
| `set-traffic` con `10` | 90 % stable / 10 % canary |
| `set-traffic` con `25` | 75 % stable / 25 % canary |
| `set-traffic` con `50` | 50 % stable / 50 % canary |
| `set-traffic` con `75` | 25 % stable / 75 % canary |
| `set-traffic` con `100` | 0 % stable / 100 % canary |
| `promote` | Promueve canary al 100 % |
| `rollback` | Envía 100 % a stable y escala canary a cero |

La acción `set-traffic` vuelve a activar canary si estaba escalado a cero y espera a que esté disponible antes de modificar el reparto. Usa `promote` cuando ya hayas validado la versión y quieras enviar todo el tráfico a canary.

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
