# Plataforma: componentes instalados con Helm

Esta carpeta respalda **cómo está instalada la plataforma** del clúster de cafetsic.com.
Argo CD **no** la sincroniza: solo observa `tienda/` y `monitoring/`. Aquí viven los values
de Helm y la StorageClass, para poder reproducir la instalación y fijar versiones.

> **Regla:** ningún secreto en Git. Los values solo nombran Secrets (`existingSecret`, etc.);
> los Secrets se crean a mano en el clúster (ver abajo).

## Versiones fijadas

| Componente | Chart / versión | App | Namespace | Values |
|---|---|---|---|---|
| Kubernetes (kubeadm) | v1.30.14 | — | — | — |
| Nodos | Rocky Linux 10.3, containerd 2.4.2 | — | — | — |
| CNI flannel | v0.28.10 | — | kube-flannel | — |
| kube-prometheus-stack | 94.3.0 | operator v0.95.2 | monitoring | [monitoring-values.yaml](helm/monitoring-values.yaml) |
| Loki | 7.7.0 | 3.6.20 | monitoring | [loki-values.yaml](helm/loki-values.yaml) |
| Grafana Tempo | tempo 1.24.4 (chart deprecated, fijado) | 2.9.0 | monitoring | [tempo-values.yaml](helm/tempo-values.yaml) |
| Grafana Alloy | 1.16.0 | v1.22.0 | monitoring | [alloy-values.yaml](helm/alloy-values.yaml) |
| Argo CD | argo-cd 10.20.0 | v3.6.3 | argocd | [argocd-values.yaml](helm/argocd-values.yaml) |
| ingress-nginx | 4.15.1 | 1.15.1 | ingress-nginx | [ingress-nginx-values.yaml](helm/ingress-nginx-values.yaml) |
| csi-driver-nfs | 4.13.6 | 4.13.6 | kube-system | [csi-driver-nfs-values.yaml](helm/csi-driver-nfs-values.yaml) |
| Tekton Pipelines | v0.65.2 (release YAML) | — | tekton-pipelines | — |
| Tekton Triggers | v0.30.1 (release YAML) | — | tekton-pipelines | — |

Túnel de Cloudflare (todos los dominios): [cloudflared.yaml](cloudflared.yaml), namespace `cloudflared`,
2 conectores fijados por digest. Se aplica con `kubectl apply -f`.

StorageClass por defecto: [storageclass-nfs-csi.yaml](storageclass-nfs-csi.yaml)
(servidor NFS en `pmaster:/srv/nfs/k8s`).

## Repos de Helm

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana              https://grafana.github.io/helm-charts
helm repo add argo                 https://argoproj.github.io/argo-helm
helm repo add ingress-nginx        https://kubernetes.github.io/ingress-nginx
helm repo add csi-driver-nfs       https://kubernetes-csi.github.io/csi-driver-nfs
helm repo update
```

## Cómo aplicar un cambio

1. Editar el values en esta carpeta y hacer commit.
2. Desde un checkout del repo en pmaster, aplicar el comando de la cabecera del archivo. Ejemplo:

```bash
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  -n monitoring --version 94.3.0 -f plataforma/helm/monitoring-values.yaml
```

Usar siempre `--version` y `-f`, **no** `--reuse-values` ni `--set`: así el archivo es la
fuente de verdad y lo instalado coincide con Git.

## Secrets que se crean a mano (no viven en Git)

| Namespace | Secret | Llaves | Lo usa |
|---|---|---|---|
| monitoring | `grafana-admin-secret` | `admin-user`, `admin-password` | Grafana (login admin) |
| monitoring | `telegram-bot-secret` | `bot-token` | AlertmanagerConfig `cafetsic-telegram` |
| tienda | `postgres-secret` | `POSTGRES_USER`, `POSTGRES_PASSWORD` | Postgres y los 3 microservicios |
| tienda | `cafetsic-auth-secret` | `JWT_SECRET`, `TRABAJADORES_PASSWORD` | firma de sesiones (JWT) en los 3 microservicios; contraseña inicial de las cuentas de trabajadores |
| tienda | `pgadmin-secret` | `PGADMIN_DEFAULT_EMAIL`, `PGADMIN_DEFAULT_PASSWORD`, `DB_PASSWORD` | pgAdmin (login web) y contraseña del rol de BD `pgadmin_cafetsic` |
| tekton-pipelines | `dockerhub-kaniko` | `.dockerconfigjson` | kaniko (push a Docker Hub) |
| tekton-pipelines | `dockerhub-credentials` | `username`, `password` | pipelines |
| tekton-pipelines | `github-credentials` | `username`, `password` | task que actualiza el repo GitOps |
| cloudflared | `cloudflared-tunnel-token` | `token` | túnel de Cloudflare (todos los dominios), ver [cloudflared.yaml](cloudflared.yaml) |

Ejemplo (los valores reales nunca se escriben en este repo):

```bash
kubectl -n monitoring create secret generic telegram-bot-secret --from-literal=bot-token='<TOKEN>'
kubectl -n monitoring create secret generic grafana-admin-secret \
  --from-literal=admin-user=admin --from-literal=admin-password='<PASSWORD>'
kubectl -n tienda create secret generic cafetsic-auth-secret \
  --from-literal=JWT_SECRET="$(openssl rand -hex 32)" --from-literal=TRABAJADORES_PASSWORD='<PASSWORD>'
```

Rol de BD de pgAdmin (se crea una vez, con la contraseña `DB_PASSWORD` del Secret; puede
modificar datos pero no alterar ni borrar tablas):

```sql
CREATE ROLE pgadmin_cafetsic LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE CONNECTION LIMIT 5 PASSWORD '<DB_PASSWORD>';
GRANT CONNECT ON DATABASE cafetsic TO pgadmin_cafetsic;
GRANT USAGE ON SCHEMA public TO pgadmin_cafetsic;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO pgadmin_cafetsic;
GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA public TO pgadmin_cafetsic;
-- tablas/secuencias que creen despues los microservicios (dueño = POSTGRES_USER):
ALTER DEFAULT PRIVILEGES FOR ROLE <POSTGRES_USER> IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO pgadmin_cafetsic;
ALTER DEFAULT PRIVILEGES FOR ROLE <POSTGRES_USER> IN SCHEMA public GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO pgadmin_cafetsic;
```

## Decisiones importantes

- **Grafana y Prometheus en PVC** (nfs-csi). Grafana usa SQLite dentro de su PVC
  (`monitoring-grafana`, 1Gi) con estrategia `Recreate` para que nunca haya dos pods escribiendo
  la misma base. Los dashboards se provisionan desde Git (ConfigMaps `grafana_dashboard: "1"`
  en `monitoring/`), así que el PVC guarda usuarios, preferencias y lo creado desde la UI.
- **Métricas del plano de control desactivadas** (etcd, scheduler, controller-manager,
  kube-proxy): kubeadm las expone solo en `127.0.0.1`, lo que generaba alertas falsas permanentes.
- **Ambiente de entrenamiento retirado (2026-12-03):** se borraron `proyecto-test`
  (sample.cafetsic.com, pgadmin.cafetsic.com, su Postgres `sampledb` y la BD `grafana` ya sin uso),
  la app Argo `tsic-sample-demo` y los pipelines/triggers de Tekton de tsic-sample. cafetsic.com
  nunca usó ese Postgres: tiene el suyo en `tienda/postgres-0`. Respaldos en
  `pmaster:/root/respaldos/limpieza-sample-20261203-1045/`.
- **firewalld**: el puerto 9100/tcp (node-exporter) está abierto para 172.27.0.0/16 y
  10.244.0.0/16 en los 4 nodos, mediante el playbook de Ansible
  `/root/ansible-proyecto/monitoreo/p-01-abrir-puerto-node-exporter.yml` en el hipervisor fed45.

## Observabilidad: métricas, logs y trazas

| Señal | Quién la produce | Dónde se guarda | Cómo se ve en Grafana |
|---|---|---|---|
| Métricas | `/metrics` de los servicios, nginx-exporter, node-exporter | Prometheus (PVC) | dashboards `monitoring/dashboard-*.yaml` |
| Logs (JSON) | stdout de los pods de `tienda` → Alloy (DaemonSet, cada instancia solo su nodo) | Loki | Explore → Loki |
| Trazas | OpenTelemetry en los 3 microservicios (Flask, psycopg2, requests) → OTLP HTTP | Tempo (`tempo-cafetsic`, PVC 2Gi, 72h) | Explore → Tempo |

- **Log → traza:** cada log JSON trae `trace_id`; el campo derivado *TraceID* del datasource
  Loki abre la traza en Tempo. **Traza → logs:** desde un span, botón *Logs for this span*.
- **Errores por servicio en Loki:**
  `sum by (container) (count_over_time({namespace="tienda"} | json | level="ERROR" [1h]))`
  o, para verlos: `{namespace="tienda", container="svc-pedidos"} | json | level="ERROR"`.
- **Cambiar de Tempo a Jaeger** (u otro backend OTLP): solo cambia
  `OTEL_EXPORTER_OTLP_ENDPOINT` en `tienda/svc-*.yaml`; el código no cambia.
- **Interruptor de emergencia:** `OTEL_SDK_DISABLED: "true"` en el manifiesto del servicio
  (commit + Argo). El servicio sigue funcionando, solo deja de mandar trazas. Si Tempo se cae,
  los servicios siguen respondiendo y descartan spans en segundo plano.
- **Rollback de Tempo:** `helm uninstall tempo -n monitoring` (el PVC `storage-tempo-cafetsic-0` se conserva).
