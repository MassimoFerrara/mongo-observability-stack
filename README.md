# MongoDB Replica Set + Prometheus + Grafana

## Avvio
1. Modifica eventualmente `.env` (password, nomi, ecc.).
2. Avvia:
   ```bash
   docker compose up -d
   ```
3. Grafana: http://localhost:3000 (utente/password predefiniti in `.env`)
4. Prometheus: http://localhost:9090

## Note
- Il job `mongo-setup` inizializza il replica set e crea l'utente `metrics` usato dagli exporter.
- Gli exporter espongono metriche su `9216`, `9217`, `9218` (host). Prometheus li scansiona automaticamente.
- In Grafana è già preconfigurata la datasource Prometheus. Puoi importare qualsiasi dashboard MongoDB (o usare l'esempio incluso "MongoDB - Exporters Up").
