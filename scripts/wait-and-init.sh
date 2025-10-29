\
#!/usr/bin/env bash
set -euo pipefail

echo "[setup] Waiting for mongo1 to accept connections..."
until mongosh --host mongo1 --username "$MONGO_INITDB_ROOT_USERNAME" --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --eval "db.adminCommand('ping')" >/dev/null 2>&1; do
  sleep 2
done
echo "[setup] mongo1 is reachable."

echo "[setup] Initiating replica set (if not already initiated)..."
mongosh --host mongo1 -u "$MONGO_INITDB_ROOT_USERNAME" -p "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --quiet --eval '
try {
  const name = process.env.MONGO_REPLICA_SET_NAME || "rs0";
  const cfg = {
    _id: name,
    members: [
      { _id: 0, host: "mongo1:27017", priority: 2 },
      { _id: 1, host: "mongo2:27017", priority: 1 },
      { _id: 2, host: "mongo3:27017", priority: 1 }
    ]
  };
  const status = rs.status();
  if (status.ok !== 1) {
    print("[setup] rs.status() not ok yet, attempting rs.initiate");
    rs.initiate(cfg);
  } else {
    print("[setup] rs.status() ok. Replica set may already be initiated.");
  }
} catch (e) {
  print("[setup] rs.initiate attempt (may be already initiated): " + e);
}
'

echo "[setup] Waiting for PRIMARY..."
mongosh --host mongo1 -u "$MONGO_INITDB_ROOT_USERNAME" -p "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --quiet --eval '
while (true) {
  try {
    const s = rs.status();
    const primary = s.members && s.members.find(m => m.stateStr === "PRIMARY");
    if (primary) { print("[setup] PRIMARY is " + primary.name); break; }
  } catch (e) {}
  sleep(1000);
}
'

echo "[setup] Creating/ensuring metrics user..."
mongosh admin -u "$MONGO_INITDB_ROOT_USERNAME" -p "$MONGO_INITDB_ROOT_PASSWORD" --quiet --eval '
try {
  db.createUser({
    user: process.env.MONGODB_EXPORTER_USER || "metrics",
    pwd: process.env.MONGODB_EXPORTER_PASS || "metricspassword",
    roles: [
      { role: "clusterMonitor", db: "admin" },
      { role: "read", db: "local" }
    ]
  });
  print("[setup] Created metrics user.");
} catch (e) {
  if ((""+e).includes("already exists")) {
    print("[setup] metrics user already exists, continuing.");
  } else {
    throw e;
  }
}
'

echo "[setup] Done."
