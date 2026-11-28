# AKS Canary Delivery Lab — Argo Rollouts Demo App

Laboratorio de la sesión 07 para practicar entrega progresiva con estrategia **canary**, validaciones post-despliegue y rollback controlado en un clúster AKS existente.

No se construyen imágenes ni se requiere un Container Registry propio. El laboratorio reutiliza imágenes públicas de Argo Rollouts Demo App.

## Qué vas a practicar

- Mantener una versión estable y desplegar una versión canary en paralelo.
- Ejecutar validaciones de disponibilidad y de endpoints después del despliegue.
- Hacer rollback de forma controlada apagando solamente la carga canary.
- Automatizar despliegue y recuperación con GitHub Actions.
- Observar los efectos operativos de una versión progresiva.

> **Alcance del ejercicio:** este laboratorio usa dos Deployments y Services separados para comparar stable y canary. El Service público selecciona solamente stable, mientras canary se valida internamente. Para dirigir un porcentaje concreto de tráfico público a canary se necesitaría un ingress/service mesh o un controlador de traffic splitting.

## Arquitectura

- Namespace: `canary-demo`
- Stable: `argoproj/rollouts-demo:blue`, 1 réplica para ajustarse a la capacidad disponible del node pool.
- Canary: `argoproj/rollouts-demo:yellow`, inicia con 0 réplicas y el pipeline la activa a 1 cuando stable ya está disponible.
- Services internos: `rollouts-demo-stable` y `rollouts-demo-canary` (ClusterIP).
- Service público: `rollouts-demo` (LoadBalancer), selecciona solamente `track: stable`.
- Pipeline: GitHub Actions, al hacer push a `main` cuando cambian `k8s/**`, `scripts/**` o el workflow. También admite ejecución manual para desplegar o hacer rollback.

Las variantes públicas disponibles incluyen colores (`blue`, `yellow`, etc.) y variantes de prueba con errores (`bad-*`) o latencia alta (`slow-*`). Para simular una versión defectuosa, cambia la imagen canary a `argoproj/rollouts-demo:bad-yellow` y vuelve a ejecutar el workflow. Se pueden revisar en [Docker Hub — Argo Rollouts Demo tags](https://hub.docker.com/r/argoproj/rollouts-demo/tags).

## Estructura del repositorio

```text
.github/workflows/canary-deploy.yml
k8s/namespace.yml
k8s/stable-deployment.yml
k8s/canary-deployment.yml
k8s/service-stable.yml
k8s/service-canary.yml
k8s/service-public.yml
scripts/validate-deployment.sh
scripts/rollback-canary.sh
README.md
```

## Requisitos previos

1. Un clúster AKS existente en ejecución.
2. El repositorio conectado a GitHub Actions.
3. Permiso del Service Principal para iniciar sesión en Azure, leer las credenciales administrativas del clúster y operar sobre los recursos Kubernetes. El workflow usa `admin: "true"`; las cuentas locales de AKS deben estar habilitadas. Si el entorno las tiene deshabilitadas, adapta la autenticación a Microsoft Entra ID y `kubelogin` según la política de seguridad, en lugar de habilitarlas sin revisión.
4. Capacidad disponible en el node pool para programar las réplicas stable y canary. La aplicación escucha en el puerto 8080. Los recursos declarados por pod son CPU request 50m y memoria request 64Mi. Se ejecuta una réplica stable y una canary a la vez; la validación usa `kubectl port-forward` desde el runner para no crear pods auxiliares en el clúster.

## 1. Configurar GitHub Actions

El workflow usa Service Principal con secreto, no OIDC. Configura el mismo secreto y las variables que ya usaste en el laboratorio anterior.

### Secret

En **Settings → Secrets and variables → Actions → Secrets**, crea o reutiliza:

| Nombre | Contenido |
|---|---|
| `AZURE_CREDENTIALS` | JSON devuelto por Azure CLI, con los campos originales |

El JSON debe conservar los nombres `appId`, `displayName`, `password` y `tenant`:

```json
{
  "appId": "<appId>",
  "displayName": "sp-github-aks-deploy-app",
  "password": "<password>",
  "tenant": "<tenant>"
}
```

No guardes el secreto real en el repositorio ni lo compartas en logs.

### Variables

En **Settings → Secrets and variables → Actions → Variables**, crea estas variables de repositorio:

| Variable | Valor |
|---|---|
| `AZURE_SUBSCRIPTION_ID` | ID de la suscripción de Azure que contiene AKS |
| `AZURE_RESOURCE_GROUP` | Resource Group de AKS; en el laboratorio anterior se usó `aksrg` |
| `AKS_CLUSTER_NAME` | Nombre del clúster; en el laboratorio anterior se usó `aks-cluster` |

Para obtener la suscripción activa con Azure CLI:

```bash
az account show --query id -o tsv
```

## 2. Desplegar stable y canary

El workflow se ejecuta con un push que cambie los manifiestos o scripts. También puedes lanzarlo manualmente:

1. Abre **Actions → Canary delivery to AKS**.
2. Pulsa **Run workflow**.
3. Elige `deploy`.
4. Ejecuta el workflow.

El pipeline valida sintaxis YAML, inicia sesión en Azure, conecta con AKS, aplica primero el namespace, despliega ambos tracks, espera sus rollouts y ejecuta las validaciones.

## 3. Validación post-despliegue

El script `scripts/validate-deployment.sh` comprueba:

- Que los Deployments stable y canary terminen el rollout.
- Que ambos Deployments estén disponibles.
- Que los endpoints internos `/` de ambos Services respondan correctamente mediante `kubectl port-forward` desde el runner, sin crear pods auxiliares.
- Que el endpoint público responda, si el LoadBalancer ya tiene IP asignada.

Puedes revisar los recursos:

```bash
kubectl get deployments,pods,services -n canary-demo
kubectl rollout status deployment/rollouts-demo-stable -n canary-demo
kubectl rollout status deployment/rollouts-demo-canary -n canary-demo
kubectl get service rollouts-demo -n canary-demo --watch
```

Cuando `EXTERNAL-IP` esté disponible, abre `http://<EXTERNAL-IP>`. Ese endpoint público sirve la versión stable; la versión canary se comprueba mediante su Service interno.

Si una validación post-despliegue falla, el pipeline ejecuta automáticamente el rollback del track canary y deja fallida la ejecución para que el error no pase inadvertido. Si falla el pull de la imagen o el rollout antes de llegar a la validación identificada, revisa los logs y realiza el rollback manual desde el workflow.

## 4. Rollback controlado

Para practicarlo manualmente:

1. Abre **Actions → Canary delivery to AKS → Run workflow**.
2. Selecciona `rollback`.
3. Ejecuta el workflow.
4. Comprueba que `rollouts-demo-canary` queda con 0 réplicas y `rollouts-demo-stable` sigue disponible.

Comandos para revisar el resultado:

```bash
kubectl get deployments,pods,services -n canary-demo
kubectl get deployment rollouts-demo-stable -n canary-demo
kubectl get deployment rollouts-demo-canary -n canary-demo
```

El rollback solo escala a cero el Deployment canary; no modifica el Deployment stable ni elimina el namespace. Para volver a desplegar canary, ejecuta el workflow con la opción `deploy`.

## 5. Ejercicio guiado sugerido

1. Despliega ambas versiones y comprueba los recursos.
2. Obtén la IP del LoadBalancer y realiza varias peticiones.
3. Revisa por separado los endpoints stable y canary desde dentro del clúster.
4. Ejecuta el rollback y confirma que stable continúa disponible.
5. Vuelve a desplegar canary con la opción `deploy`.
6. Como reto, cambia el tag canary por otro tag publicado y repite la validación.

## Limpieza

Cuando termines, elimina los recursos de este laboratorio:

```bash
kubectl delete namespace canary-demo
```

Esto elimina deployments, pods y Services del laboratorio, incluido el LoadBalancer asociado. No elimina el clúster AKS. Azure puede tardar algunos minutos en retirar los recursos de red facturables.
