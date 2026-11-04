import os
import certifi
from pymongo import MongoClient, ASCENDING
from pymongo.collection import Collection

# Load .env file if present
_env_path = os.path.join(os.path.dirname(__file__), ".env")
if os.path.exists(_env_path):
    with open(_env_path) as _f:
        for _line in _f:
            _line = _line.strip()
            if _line and not _line.startswith("#") and "=" in _line:
                _k, _v = _line.split("=", 1)
                os.environ.setdefault(_k.strip(), _v.strip())

MONGO_URI = os.environ.get("MONGO_URI")
if not MONGO_URI:
    raise RuntimeError("MONGO_URI not set. Add it to backend/.env")

# Use "civicmind" as the database name within the cluster
DB_NAME = "civicmind"

# Connect to MongoDB (works with standalone, replica set, or a sharded cluster via mongos)
# For a sharded cluster: MONGO_URI should point to the mongos router (default port 27017)
# Shard key for complaints collection: { category: 1, created_at: 1 }
_use_tls = MONGO_URI.startswith("mongodb+srv") or "tls=true" in MONGO_URI.lower()
if _use_tls:
    client = MongoClient(MONGO_URI, tlsCAFile=certifi.where())
else:
    client = MongoClient(MONGO_URI)

db = client[DB_NAME]


def ensure_indexes():
    """
    Create indexes required for sharding and query performance.
    Safe to call on every startup — MongoDB skips existing indexes.
    These indexes MUST exist before running sharding_setup.js.
    """
    complaints = db["complaints"]
    # Shard key index (compound)
    complaints.create_index([("category", ASCENDING), ("created_at", ASCENDING)], name="shard_key_idx")
    # id index for API lookups (non-unique: sharding requires shard key prefix for unique indexes)
    complaints.create_index([("id", ASCENDING)], unique=False, name="complaint_id_idx")
    # Status + priority (dashboard stats queries)
    complaints.create_index([("status", ASCENDING), ("priority_level", ASCENDING)], name="status_priority_idx")
    # SLA / deadline tracking
    complaints.create_index([("deadline_at", ASCENDING), ("status", ASCENDING)], name="deadline_status_idx")

    images = db["images"]
    # Images use a hashed shard key
    images.create_index([("_id", "hashed")], name="images_hashed_idx")


def get_complaints_collection() -> Collection:
    return db["complaints"]


def ping():
    """Quick connectivity check. Also reports sharding status if available."""
    client.admin.command("ping")
    return True


def get_shard_status() -> dict:
    """
    Returns sharding info for the civicmind database.
    Only works when connected to a mongos router; returns None otherwise.
    """
    try:
        config_db = client["config"]
        shards = list(config_db["shards"].find({}, {"_id": 1, "host": 1}))
        collections = list(config_db["collections"].find({"_id": {"$regex": "^civicmind\\."}}))
        return {
            "shards": [{"name": s["_id"], "host": s["host"]} for s in shards],
            "sharded_collections": [c["_id"] for c in collections],
        }
    except Exception:
        return {"shards": [], "sharded_collections": [], "note": "Not a sharded cluster or insufficient permissions"}
