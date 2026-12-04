#!/usr/bin/env bash
# Reinicia los workers uno por uno sin tirar la tienda: drain -> virsh reboot -> Ready -> uncordon
# -> espera a que todos los pods estén sanos -> siguiente. Útil si fed45 lleva muchas horas
# encendido y se ve lento (memoria fragmentada, swap): el 2026-12-03 bajó la presión de memoria
# del host de ~45 % a ~0 % y el pipeline de ~5.5 min a ~3 min.
# Requisitos: ssh root@pmaster (kubectl) y ssh fed45 (virsh). Todos los datos viven en NFS;
# solo se pierde el emptyDir de Alertmanager (silencios).
set -uo pipefail
NODOS="${*:-pworker3 pworker1 pworker2}"
K(){ ssh -o BatchMode=yes -o ConnectTimeout=10 root@pmaster "kubectl $*"; }
# sanos: todo pod Running con sus contenedores listos (los pods de Tekton terminados no cuentan)
sanos(){ K get pods -A --no-headers 2>/dev/null | awk '$1=="tekton-pipelines" && ($4=="Error"||$4=="Completed") {next} $4!="Running" && $4!="Completed" {m=1} $4=="Running"{split($3,a,"/"); if(a[1]!=a[2]) m=1} END{exit m}'; }
for n in $NODOS; do
  t0=$(date +%s); echo "== $(date +%T) $n: drain"
  K drain "$n" --ignore-daemonsets --delete-emptydir-data --force --timeout=300s 2>&1 | grep -E "evicting pod|drained|error" | tail -12
  echo "   $(date +%T) reboot"; ssh -o BatchMode=yes fed45 "virsh reboot $n" | head -1
  for _ in $(seq 1 30); do sleep 5; K get node "$n" --no-headers | grep -q NotReady && break; done
  for _ in $(seq 1 60); do K get node "$n" --no-headers | grep -q " Ready" && break; sleep 5; done
  echo "   $(date +%T) $(K get node "$n" --no-headers)"; K uncordon "$n"
  for _ in $(seq 1 72); do sanos && break; sleep 5; done
  if sanos; then echo "   $(date +%T) todos los pods sanos ($(( $(date +%s)-t0 ))s)"
  else echo "   pods sin sanar (revisa antes de seguir):"; K get pods -A --no-headers | awk '$4!="Running" && $4!="Completed"'; exit 1; fi
done
echo "== fin"; K get nodes --no-headers; ssh fed45 'uptime; head -1 /proc/pressure/memory'
