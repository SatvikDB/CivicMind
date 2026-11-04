# CivicMind — MongoDB Sharding Guide

## Architecture

```
Client (FastAPI) → mongos router → Config Server Replica Set
                                  ├── Shard 0 (INFRA)       → Road, Water, Electricity
                                  ├── Shard 1 (SANITATION)  → Garbage, Sewage
                                  └── Shard 2 (SAFETY)      → Public Safety, Parks
```

**Shard Key:** `{ category: 1, created_at: 1 }`
- `category` routes civic complaint types to dedicated shards
- `created_at` prevents write hotspotting on the "latest" chunk

---

## Option A — Local Sharded Cluster (Dev/Testing)

### Step 1: Start Config Server Replica Set

```bash
# Create data directories
mkdir -p C:/data/configsvr/rs0
mkdir -p C:/data/configsvr/rs1
mkdir -p C:/data/configsvr/rs2

# Start 3 config server members
mongod --configsvr --replSet configReplSet --port 27019 --dbpath C:/data/configsvr/rs0 --logpath C:/data/logs/configsvr0.log --fork
mongod --configsvr --replSet configReplSet --port 27020 --dbpath C:/data/configsvr/rs1 --logpath C:/data/logs/configsvr1.log --fork
mongod --configsvr --replSet configReplSet --port 27021 --dbpath C:/data/configsvr/rs2 --logpath C:/data/logs/configsvr2.log --fork

# Initialize the config replica set
mongosh --port 27019
rs.initiate({
  _id: "configReplSet",
  configsvr: true,
  members: [
    { _id: 0, host: "localhost:27019" },
    { _id: 1, host: "localhost:27020" },
    { _id: 2, host: "localhost:27021" }
  ]
})
```

### Step 2: Start Shard Replica Sets

```bash
# Shard 0 — INFRA
mkdir -p C:/data/shard0/rs0 C:/data/shard0/rs1
mongod --shardsvr --replSet shard0 --port 27100 --dbpath C:/data/shard0/rs0 --logpath C:/data/logs/shard0-rs0.log --fork
mongod --shardsvr --replSet shard0 --port 27101 --dbpath C:/data/shard0/rs1 --logpath C:/data/logs/shard0-rs1.log --fork

mongosh --port 27100
rs.initiate({ _id: "shard0", members: [{ _id: 0, host: "localhost:27100" }, { _id: 1, host: "localhost:27101" }] })

# Shard 1 — SANITATION
mkdir -p C:/data/shard1/rs0 C:/data/shard1/rs1
mongod --shardsvr --replSet shard1 --port 27110 --dbpath C:/data/shard1/rs0 --logpath C:/data/logs/shard1-rs0.log --fork
mongod --shardsvr --replSet shard1 --port 27111 --dbpath C:/data/shard1/rs1 --logpath C:/data/logs/shard1-rs1.log --fork

mongosh --port 27110
rs.initiate({ _id: "shard1", members: [{ _id: 0, host: "localhost:27110" }, { _id: 1, host: "localhost:27111" }] })

# Shard 2 — SAFETY
mkdir -p C:/data/shard2/rs0 C:/data/shard2/rs1
mongod --shardsvr --replSet shard2 --port 27120 --dbpath C:/data/shard2/rs0 --logpath C:/data/logs/shard2-rs0.log --fork
mongod --shardsvr --replSet shard2 --port 27121 --dbpath C:/data/shard2/rs1 --logpath C:/data/logs/shard2-rs1.log --fork

mongosh --port 27120
rs.initiate({ _id: "shard2", members: [{ _id: 0, host: "localhost:27120" }, { _id: 1, host: "localhost:27121" }] })
```

### Step 3: Start mongos Router

```bash
mongos --configdb configReplSet/localhost:27019,localhost:27020,localhost:27021 --port 27017 --logpath C:/data/logs/mongos.log --fork
```

### Step 4: Add Shards to the Cluster

```bash
mongosh --port 27017   # connect to mongos

sh.addShard("shard0/localhost:27100,localhost:27101")
sh.addShard("shard1/localhost:27110,localhost:27111")
sh.addShard("shard2/localhost:27120,localhost:27121")
```

### Step 5: Run the Sharding Setup Script

```bash
mongosh "mongodb://localhost:27017" --file backend/sharding_setup.js
```

### Step 6: Update your .env

```env
MONGO_URI=mongodb://localhost:27017
```

---

## Option B — MongoDB Atlas Sharding (Production)

Atlas M30+ tiers support sharding natively.

1. Create an M30 (or higher) cluster in Atlas
2. In Cluster Settings → enable **Sharding**
3. Connect via Atlas Shell or Compass
4. Run `backend/sharding_setup.js` against your Atlas cluster
5. Update `MONGO_URI` in `backend/.env` with your Atlas connection string

---

## Connecting MongoDB Compass to Your Sharded Cluster

1. Open MongoDB Compass
2. Paste your connection URI:
   - **Local:** `mongodb://localhost:27017`
   - **Atlas:** `mongodb+srv://user:pass@cluster.mongodb.net/`
3. Click **Connect**
4. Navigate to **civicmind** → **complaints**
5. In the **Explain Plan** tab you'll see `SHARD_MERGE` in query plans, confirming sharding is active

---

## Verifying Sharding is Working

Run in mongosh:
```js
use civicmind
sh.status()                          // shows shard distribution
db.complaints.getShardDistribution() // shows chunk counts per shard
db.complaints.explain().find({ category: "Road & Infrastructure" })
// Should show: winningPlan.stage = "SHARD_MERGE"
```

---

## Why This Shard Key?

| Field | Reason |
|-------|--------|
| `category` | CivicMind queries almost always filter by category (dashboard, map, analytics). This routes queries to a single shard. |
| `created_at` | Distributes writes over time, avoids monotonic hotspotting on the "current" chunk. |

**Cardinality:** 8 complaint categories → sufficient for 3 shards with zone mapping.  
**Query isolation:** Category-based filters hit exactly 1 shard instead of scatter-gather across all.
