\
#!/usr/bin/env bash
# init-mongo-rs-auto-v2.sh
# Nessun parametro. Autodetect IP host, init RS, reconfig per Studio 3T.
set -euo pipefail

RS_NAME="${MONGO_REPLICA_SET_NAME:-rs0}"
ADMIN_USER="${MONGO_INITDB_ROOT_USERNAME:-admin}"
ADMIN_PASS="${MONGO_INITDB_ROOT_PASSWORD:-adminpassword}"

log() { echo "[$(date +%H:%M:%S)] $*"; }

get_host_ip() {
  # Windows (Git Bash/Cygwin) via PowerShell
  if command -v powershell.exe >/dev/null 2>&1; then
    local ip
    ip="$(powershell.exe -NoProfile -Command "$(
      cat <<'PS'
$ips = Get-NetIPAddress -AddressFamily IPv4 |
  Where-Object { $_.IPAddress -notmatch '^(127|169\.254)' -and $_.InterfaceAlias -notmatch 'vEthernet|Docker|Loopback|VirtualBox|Hyper-V' } |
  Sort-Object -Property PrefixLength -Descending |
  Select-Object -First 1 -ExpandProperty IPAddress
if ($ips) { Write-Host $ips }
PS
    )" 2>/dev/null | tr -d '\r' | tail -n1)"
    if [[ -n "${ip:-}" ]]; then
      echo "$ip"; return 0
    fi
  fi
  # Linux/macOS via routing
  if command -v ip >/dev/null 2>&1; then
    local ipaddr
    ipaddr="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')" || true
    if [[ -n "${ipaddr:-}" ]]; then
      echo "$ipaddr"; return 0
    fi
  fi
  # Fallback
  if command -v hostname >/dev/null 2>&1; then
    local ipaddr
    ipaddr="$(hostname -I 2>/dev/null | awk '{print $1}')" || true
    if [[ -n "${ipaddr:-}" ]]; then
      echo "$ipaddr"; return 0
    fi
  fi
  echo "host.docker.internal"
}

TARGET_HOST="$(get_host_ip)"
log "Replica set: ${RS_NAME}"
log "Admin user: ${ADMIN_USER}"
log "Target host/IP per i membri: ${TARGET_HOST}"

# 0) Attendi ping
log "Attendo che mongo1 accetti connessioni..."
until docker exec -i mongo1 mongosh -u "$ADMIN_USER" -p "$ADMIN_PASS" --authenticationDatabase admin --quiet --eval 'db.adminCommand({ ping: 1 }).ok' | grep -q '^1$'; do
  sleep 2
done
log "mongo1 risponde al ping."

# 1) Inizializza RS se necessario
STATUS="$(docker exec -i mongo1 mongosh -u "$ADMIN_USER" -p "$ADMIN_PASS" --authenticationDatabase admin --quiet --eval 'try{ s=rs.status(); if(s.ok!==1) print("NOT_OK"); else print("OK") }catch(e){ print("NEED_INIT") }' || true)"
if ! echo "$STATUS" | grep -Eq 'OK|NOT_OK'; then
  log "Replica set non inizializzato: rs.initiate..."
  docker exec -i mongo1 mongosh -u "$ADMIN_USER" -p "$ADMIN_PASS" --authenticationDatabase admin --quiet <<'JS'
rs.initiate({
  _id: "rs0",
  members: [
    { _id: 0, host: "mongo1:27017", priority: 2 },
    { _id: 1, host: "mongo2:27017", priority: 1 },
    { _id: 2, host: "mongo3:27017", priority: 1 }
  ]
})
JS
else
  log "Replica set già inizializzato."
fi

# 2) Attendi PRIMARY
log "Attendo PRIMARY..."
for i in $(seq 1 60); do
  PRIMARY="$(docker exec -i mongo1 mongosh -u "$ADMIN_USER" -p "$ADMIN_PASS" --authenticationDatabase admin --quiet --eval 'try{ s=rs.status(); var p=s.members && s.members.find(m=>m.stateStr==="PRIMARY"); if(p){ print(p.name) } }catch(e){}' || true)"
  if [[ -n "$PRIMARY" ]]; then
    log "PRIMARY: $PRIMARY"; break
  fi
  sleep 2
done

# 3) Utente metrics
log "Creo/assicuro utente 'metrics'..."
docker exec -i mongo1 mongosh -u "$ADMIN_USER" -p "$ADMIN_PASS" --authenticationDatabase admin --quiet --eval 'try{ db.getSiblingDB("admin").createUser({user:"metrics",pwd:"metricspassword",roles:[{role:"clusterMonitor",db:"admin"},{role:"read",db:"local"}]}); print("created"); }catch(e){ if((""+e).includes("already exists")) print("exists"); else print(e) }' >/dev/null || true

# 4) Reconfig verso TARGET_HOST
log "rs.reconfig verso ${TARGET_HOST}:27017/27018/27019 ..."
docker exec -i mongo1 mongosh -u "$ADMIN_USER" -p "$ADMIN_PASS" --authenticationDatabase admin --quiet <<JS
cfg=rs.conf();
cfg.members[0].host="${TARGET_HOST}:27017";
cfg.members[1].host="${TARGET_HOST}:27018";
cfg.members[2].host="${TARGET_HOST}:27019";
rs.reconfig(cfg,{force:true});
JS

# 5) Show status + URI
log "Stato membri:"
docker exec -i mongo1 mongosh -u "$ADMIN_USER" -p "$ADMIN_PASS" --authenticationDatabase admin --quiet --eval 'try{ rs.status().members.forEach(m=>print(m.name+":"+m.stateStr)) }catch(e){ print(e) }' || true

echo ""
echo "URI Studio 3T:"
echo "  mongodb://${ADMIN_USER}:${ADMIN_PASS}@${TARGET_HOST}:27017,${TARGET_HOST}:27018,${TARGET_HOST}:27019/?replicaSet=${RS_NAME}&authSource=admin"
echo ""
log "Completato."
