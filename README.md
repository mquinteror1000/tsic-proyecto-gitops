# cafetsic.com · Repositorio GitOps

Este repositorio es **lo único que Argo CD lee**: describe el estado deseado de la tienda
cafetsic.com y de su monitoreo en Kubernetes. Nadie aplica manifiestos a mano: todo cambio entra
por Git y Argo CD lo sincroniza (con `prune` y `selfHeal`). El código y el pipeline de Tekton
viven en [tsic-proyecto-app](https://github.com/mquinteror1000/tsic-proyecto-app).

> Tekton construye · Argo CD despliega · Prometheus vigila · Telegram avisa

| Dominio | Qué es |
|---|---|
| https://cafetsic.com | la tienda |
| https://grafana.cafetsic.com | dashboards, logs (Loki) y trazas (Tempo) |
| https://argocd.cafetsic.com | Argo CD |
| https://webhook.cafetsic.com | EventListener de Tekton (webhook de GitHub) |
| https://pgadmin.cafetsic.com | administración de la BD (protegido por Cloudflare Access) |

## Arquitectura

```mermaid
flowchart TB
    internet([Internet]) --> cf[Cloudflare<br/>DNS + túnel + Access]

    subgraph cluster[Clúster kubeadm v1.30 · 1 control plane + 3 workers]
        cfd[cloudflared<br/>ns: cloudflared · 2 réplicas]
        ing[ingress-nginx]
        subgraph tienda[ns: tienda]
            fe[frontend ×2]
            cat[svc-catalogo ×2]
            ped[svc-pedidos ×2]
            lea[svc-lealtad]
            pg[(postgres<br/>StatefulSet)]
            pga[pgAdmin]
        end
        subgraph monitoring[ns: monitoring]
            prom[Prometheus]
            am[Alertmanager]
            graf[Grafana]
            alloy[Alloy]
            loki[Loki]
            tempo[Tempo]
        end
        subgraph argocd[ns: argocd]
            argo[Argo CD]
        end
        subgraph tekton[ns: tekton-pipelines]
            el[EventListener]
            pr[PipelineRun]
        end
        nfs[(NFS en pmaster<br/>StorageClass nfs-csi)]
    end

    cf --> cfd --> ing
    ing --> fe & graf & argo & el & pga
    fe --> cat & ped & lea
    ped --> lea
    cat & ped & lea --> pg
    pga --> pg
    prom --> am --> tg([Telegram])
    alloy --> loki
    el --> pr
    pr -- nuevo tag --> repo[(este repo)]
    argo -- observa --> repo
    pg & prom & graf & loki & tempo -.-> nfs
```

## Estructura

```text
tsic-proyecto-gitops/
├── apps/          # Applications de Argo CD (app-of-apps: cafetsic-root + una por microservicio)
├── tienda/        # Deployments, Services, StatefulSet, Ingress, ConfigMaps de la tienda
├── monitoring/    # ServiceMonitors, PrometheusRule, AlertmanagerConfig, dashboards, datasources
├── plataforma/    # NO lo sincroniza Argo: values de Helm, StorageClass, cloudflared
└── README.md
```

### Argo CD: patrón app-of-apps

`cafetsic-root` es la única Application que se aplica a mano (una vez). Despliega todas las
Applications de `apps/`: **una por microservicio**, más la BD, el Ingress, pgAdmin y el monitoreo.
Agregar o quitar un archivo en `apps/` crea o elimina su Application.

```mermaid
flowchart LR
    root[cafetsic-root] --> fe[cafetsic-frontend]
    root --> cat[cafetsic-svc-catalogo]
    root --> ped[cafetsic-svc-pedidos]
    root --> lea[cafetsic-svc-lealtad]
    root --> pg[cafetsic-postgres]
    root --> ing[cafetsic-ingress]
    root --> pga[cafetsic-pgadmin]
    root --> mon[cafetsic-monitoring]
```

| Application | Archivos que despliega | Namespace |
|---|---|---|
| `cafetsic-root` | `apps/*.yaml` (las demás Applications) | argocd |
| `cafetsic-frontend` | `tienda/frontend-deployment.yaml`, `tienda/frontend-service.yaml` | tienda |
| `cafetsic-svc-catalogo` | `tienda/svc-catalogo.yaml` | tienda |
| `cafetsic-svc-pedidos` | `tienda/svc-pedidos.yaml` | tienda |
| `cafetsic-svc-lealtad` | `tienda/svc-lealtad.yaml` | tienda |
| `cafetsic-postgres` | `tienda/postgres-*.yaml` | tienda |
| `cafetsic-ingress` | `tienda/ingress.yaml` | tienda |
| `cafetsic-pgadmin` | `tienda/pgadmin*.yaml` | tienda |
| `cafetsic-monitoring` | `monitoring/` | monitoring |

- Todas con sincronización automática, `prune` y `selfHeal`: un cambio manual en el clúster se
  revierte en segundos.
- Cada Application filtra sus archivos de `tienda/` con `directory.include`. **Un archivo nuevo
  en `tienda/` debe coincidir con el filtro de alguna Application** o Argo no lo desplegará.
- Ninguna tiene *finalizer*: borrar una Application no borra en cascada lo que despliega.

## El clúster

| | |
|---|---|
| Servidor físico | Lenovo M91 · Intel Core i7 · 16 GB RAM · SSD · Fedora 45 · KVM/libvirt |
| Nodos (VMs Rocky Linux 10.3) | `pmaster` (control plane + servidor NFS, 4 GB) · `pworker1-3` (3.5 GB c/u) |
| Kubernetes | kubeadm **v1.30.14** · containerd 2.4.2 · flannel v0.28.10 |
| Almacenamiento | NFS en `pmaster:/srv/nfs/k8s` + csi-driver-nfs → StorageClass `nfs-csi` (aprovisionamiento dinámico) |
| Acceso desde internet | túnel de Cloudflare (`cloudflared`), sin abrir puertos ni IP pública |

**Por qué así** (tiempo, riesgo, costo, control): un solo equipo físico propio, sin costo de nube,
con control total del clúster; las VMs se respaldan y restauran con libvirt. El túnel de
Cloudflare publica los dominios con HTTPS sin IP pública ni puertos abiertos.

> ✏️ *Por completar: pasos de instalación de kubeadm/flannel que usamos (o enlace a la guía).*

### Versiones fijadas

Todas probadas en Kubernetes v1.30.14. Detalle y values de Helm en
[plataforma/README.md](plataforma/README.md).

| Componente | Versión |
|---|---|
| ingress-nginx (chart) | 4.15.1 (controller 1.15.1) |
| csi-driver-nfs (chart) | 4.13.6 |
| Argo CD (chart argo-cd) | 10.20.0 (Argo CD v3.6.3) |
| Tekton Pipelines / Triggers | v0.65.2 / v0.30.1 |
| kube-prometheus-stack | 94.3.0 (Prometheus operator v0.95.2) |
| Loki (chart) | 7.7.0 (Loki 3.6.20) |
| Grafana Alloy (chart) | 1.16.0 (Alloy v1.22.0) |
| Grafana Tempo (chart tempo) | 1.24.4 (Tempo 2.9.0) |
| PostgreSQL | 15-alpine |
| pgAdmin | 9.19.0 |

## Cómo reproducir la instalación

Con el clúster ya creado (3+ nodos Ready) y `helm` configurado:

```bash
# 1. Repos de Helm
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana              https://grafana.github.io/helm-charts
helm repo add argo                 https://argoproj.github.io/argo-helm
helm repo add ingress-nginx        https://kubernetes.github.io/ingress-nginx
helm repo add csi-driver-nfs       https://kubernetes-csi.github.io/csi-driver-nfs
helm repo update

# 2. Almacenamiento e Ingress
helm upgrade --install csi-driver-nfs csi-driver-nfs/csi-driver-nfs -n kube-system --version 4.13.6 -f plataforma/helm/csi-driver-nfs-values.yaml
kubectl apply -f plataforma/storageclass-nfs-csi.yaml
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx -n ingress-nginx --create-namespace --version 4.15.1 -f plataforma/helm/ingress-nginx-values.yaml

# 3. Túnel de Cloudflare (el token se crea a mano)
kubectl create namespace cloudflared
kubectl -n cloudflared create secret generic cloudflared-tunnel-token --from-literal=token='<TOKEN>'
kubectl apply -f plataforma/cloudflared.yaml

# 4. Monitoreo, logs y trazas
kubectl create namespace monitoring
kubectl -n monitoring create secret generic grafana-admin-secret --from-literal=admin-user=admin --from-literal=admin-password='<PASSWORD>'
kubectl -n monitoring create secret generic telegram-bot-secret --from-literal=bot-token='<TOKEN_BOT>'
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack -n monitoring --version 94.3.0 -f plataforma/helm/monitoring-values.yaml
helm upgrade --install loki  grafana/loki  -n monitoring --version 7.7.0  -f plataforma/helm/loki-values.yaml
helm upgrade --install alloy grafana/alloy -n monitoring --version 1.16.0 -f plataforma/helm/alloy-values.yaml
helm upgrade --install tempo grafana/tempo -n monitoring --version 1.24.4 -f plataforma/helm/tempo-values.yaml

# 5. Argo CD
helm upgrade --install argocd argo/argo-cd -n argocd --create-namespace --version 10.20.0 -f plataforma/helm/argocd-values.yaml

# 6. Secrets de la tienda (valores reales nunca en Git)
kubectl create namespace tienda
kubectl -n tienda create secret generic postgres-secret --from-literal=POSTGRES_USER='<USUARIO>' --from-literal=POSTGRES_PASSWORD='<PASSWORD>'
kubectl -n tienda create secret generic cafetsic-auth-secret --from-literal=JWT_SECRET="$(openssl rand -hex 32)" --from-literal=TRABAJADORES_PASSWORD='<PASSWORD>'
kubectl -n tienda create secret generic pgadmin-secret --from-literal=PGADMIN_DEFAULT_EMAIL='<EMAIL>' \
  --from-literal=PGADMIN_DEFAULT_PASSWORD='<PASSWORD>' --from-literal=DB_PASSWORD='<PASSWORD_ROL_PGADMIN>'

# 7. Raíz de Argo CD (app-of-apps): desde aquí, todo lo demás lo despliega Argo
kubectl apply -f apps/cafetsic-root.yaml

# 8. Tekton: ver el README del repo de la app (carpeta tekton/)
```

Pasos manuales que no viven en el clúster: reglas del túnel y la aplicación de **Cloudflare
Access** para `pgadmin.cafetsic.com` (dashboard de Cloudflare) y el webhook del repo de la app en
GitHub. El rol de BD de pgAdmin se crea con el SQL de [plataforma/README.md](plataforma/README.md).

## La tienda (`tienda/`)

| Archivo | Contenido |
|---|---|
| `frontend-deployment.yaml`, `frontend-service.yaml` | frontend ×2 + sidecar nginx-prometheus-exporter |
| `svc-catalogo.yaml`, `svc-pedidos.yaml`, `svc-lealtad.yaml` | Deployment + Service de cada backend |
| `postgres-statefulset.yaml` | PostgreSQL como StatefulSet con `volumeClaimTemplates` (nfs-csi) |
| `postgres-configmap.yaml` | configuración de conexión (`postgres-config`) |
| `postgres-init-configmap.yaml` | script de inicialización: esquema y 20 productos de ejemplo |
| `ingress.yaml` | `cafetsic.com`: `/` → frontend, `/api/*` → cada backend |
| `pgadmin.yaml`, `pgadmin-ingress.yaml` | pgAdmin con usuario de BD propio, sin permisos de DDL |

Todos los contenedores tienen `requests` y `limits`. La configuración vive en ConfigMaps; las
credenciales, en Secrets creados a mano.

## Monitoreo y alertas (`monitoring/`)

- **Trazas del navegador** (`otlp-ingress.yaml`): `cafetsic.com/otlp/v1/traces` → Tempo (solo esa ruta, cuerpo ≤ 256 KB, límite de peticiones). El frontend se registra en Tempo como `frontend-web`.
- **ServiceMonitors** (`servicemonitors.yaml`): frontend, svc-catalogo, svc-pedidos y svc-lealtad.
- **Dashboards** (ConfigMaps con el JSON del dashboard, cargados por el sidecar de Grafana):

| Dashboard | Paneles |
|---|---|
| 1. Infraestructura | nodos Ready, CPU, memoria, disco por nodo, pods con problemas, pods Running por namespace y por nodo |
| 2. Aplicación | targets UP, reinicios, % errores 5xx, peticiones/s, réplicas disponibles, **latencia p95 por servicio**, errores 5xx por servicio |
| 3. Negocio | pedidos acumulados, pedidos últimos 10 min, **pedidos por minuto** (actual y en el tiempo), servicios core activos, ventas por hora |
| 4. Trazas | mapa de servicios (Tempo service graph), pedidos de punta a punta, trazas del navegador, trazas con errores, detalle de una traza |
| 5. Logs (Loki) | volumen de logs por nivel, 5xx por servicio, causas de los errores (excepciones), errores con enlace a su traza, visor de logs filtrable (servicio, nivel, texto) |

- **Alertas** (`prometheus-rules.yaml`, todas con label `equipo: cafetsic`):

| Alerta | Severidad | Condición |
|---|---|---|
| MicroservicioCaido | critical | target `up == 0` o Deployment sin réplicas disponibles (1 min) |
| PodReiniciandoRepetidamente | warning | más de 3 reinicios en 15 min |
| NodoNotReady | critical | nodo sin condición Ready (1 min) |
| DiscoNodoAlto | warning | disco de un nodo (incluye pmaster, servidor NFS) arriba de 80 % (5 min) |
| Errores5xxAltos | critical | más de 5 % de respuestas 5xx (ventana 2 min) sostenido 1 min |
| SinPedidosEn10Minutos | warning | 0 pedidos en 10 min **en horario de servicio** (7:00–11:00, hora de CDMX) |

- **Telegram** (`alertmanager-config.yaml`): agrupa por alerta y namespace, envía alerta y
  resuelta (`send_resolved: true`) con nombre, severidad, namespace y servicio. El token del bot
  vive en el Secret `telegram-bot-secret`.
- **Logs y trazas**: datasources de Loki y Tempo enlazados (log → traza por `trace_id` y
  traza → logs). Consultas útiles en [plataforma/README.md](plataforma/README.md#observabilidad-métricas-logs-y-trazas).

## Verificación rápida (rúbrica)

```bash
kubectl get nodes -o wide                                   # nodos Ready
kubectl get deploy,svc,sts -n tienda                        # 4+ servicios + BD
kubectl get pvc -A                                          # todos Bound
kubectl -n argocd get applications                          # 9 Applications Synced / Healthy
kubectl -n tekton-pipelines get pipelinerun                 # corridas exitosas

# BD persistente: borrar el pod y comprobar que los pedidos siguen ahí
kubectl -n tienda delete pod postgres-0
kubectl -n tienda exec postgres-0 -- sh -c 'psql -U $POSTGRES_USER -d cafetsic -c "select count(*) from pedidos"'

# Self-heal: escalar a mano y ver cómo Argo CD lo regresa al estado de Git
kubectl -n tienda scale deploy svc-catalogo --replicas=0
kubectl -n tienda get deploy svc-catalogo -w
```

## Reglas del repositorio

- **Ningún secreto en Git**: los manifiestos solo nombran Secrets. La lista de Secrets que se
  crean a mano está en [plataforma/README.md](plataforma/README.md).
- Los tags de imagen los actualiza Tekton (commits `ci: actualizar ...`); no se editan a mano.
- Cambios de plataforma (Helm) se aplican con `helm upgrade --version ... -f plataforma/helm/...`,
  nunca con `--set` ni `--reuse-values`, para que Git siga siendo la fuente de verdad.
