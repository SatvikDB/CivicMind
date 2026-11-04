/**
 * CivicMind MongoDB Sharding Setup
 * ---------------------------------
 * Run this script in the MongoDB shell (mongosh) connected to your mongos router:
 *   mongosh "mongodb://localhost:27017" --file sharding_setup.js
 *
 * Prerequisites:
 *   - A running sharded cluster (mongos + config servers + shards)
 *   - See README_SHARDING.md for local dev setup instructions
 */

// ─────────────────────────────────────────────
// 1. Enable sharding on the civicmind database
// ─────────────────────────────────────────────
sh.enableSharding("civicmind");
print("✅ Sharding enabled on database: civicmind");

// ─────────────────────────────────────────────
// 2. Create indexes BEFORE sharding the collection
//    MongoDB requires the shard key to be indexed first.
// ─────────────────────────────────────────────
use("civicmind");

// Compound index on shard key fields
db.complaints.createIndex({ category: 1, created_at: 1 });
print("✅ Index created on complaints: { category: 1, created_at: 1 }");

// Index for id lookups (used heavily by the API)
db.complaints.createIndex({ id: 1 }, { unique: true });
print("✅ Unique index created on complaints: { id: 1 }");

// Index for status + priority queries (dashboard stats)
db.complaints.createIndex({ status: 1, priority_level: 1 });
print("✅ Index created on complaints: { status: 1, priority_level: 1 }");

// Index for deadline/SLA tracking
db.complaints.createIndex({ deadline_at: 1, status: 1 });
print("✅ Index created on complaints: { deadline_at: 1, status: 1 }");

// ─────────────────────────────────────────────
// 3. Shard the complaints collection
//    Shard key: { category: 1, created_at: 1 }
//    - category  → distributes load across civic complaint types
//    - created_at → prevents hotspotting on recent inserts
// ─────────────────────────────────────────────
sh.shardCollection("civicmind.complaints", { category: 1, created_at: 1 });
print("✅ Sharding enabled on collection: civicmind.complaints");

// ─────────────────────────────────────────────
// 4. Shard the images collection (large binary data)
//    Hashed shard key for even distribution of image uploads
// ─────────────────────────────────────────────
db.images.createIndex({ _id: "hashed" });
sh.shardCollection("civicmind.images", { _id: "hashed" });
print("✅ Sharding enabled on collection: civicmind.images");

// ─────────────────────────────────────────────
// 5. Define zone-based sharding (optional but recommended)
//    Zones allow routing by complaint category to specific shards.
//    Adjust shard names to match your actual shard replica set names.
// ─────────────────────────────────────────────

// Tag your shards (replace shard names with yours from: sh.status())
sh.addShardTag("shard0", "INFRA");
sh.addShardTag("shard1", "SANITATION");
sh.addShardTag("shard2", "SAFETY");

// Route infrastructure-related categories to shard0
sh.addTagRange(
    "civicmind.complaints",
    { category: "Road & Infrastructure", created_at: MinKey },
    { category: "Road & Infrastructure", created_at: MaxKey },
    "INFRA"
);
sh.addTagRange(
    "civicmind.complaints",
    { category: "Water Supply", created_at: MinKey },
    { category: "Water Supply", created_at: MaxKey },
    "INFRA"
);
sh.addTagRange(
    "civicmind.complaints",
    { category: "Electricity", created_at: MinKey },
    { category: "Electricity", created_at: MaxKey },
    "INFRA"
);

// Route sanitation-related categories to shard1
sh.addTagRange(
    "civicmind.complaints",
    { category: "Garbage & Sanitation", created_at: MinKey },
    { category: "Garbage & Sanitation", created_at: MaxKey },
    "SANITATION"
);
sh.addTagRange(
    "civicmind.complaints",
    { category: "Sewage & Drainage", created_at: MinKey },
    { category: "Sewage & Drainage", created_at: MaxKey },
    "SANITATION"
);

// Route safety/public issues to shard2
sh.addTagRange(
    "civicmind.complaints",
    { category: "Public Safety", created_at: MinKey },
    { category: "Public Safety", created_at: MaxKey },
    "SAFETY"
);
sh.addTagRange(
    "civicmind.complaints",
    { category: "Parks & Recreation", created_at: MinKey },
    { category: "Parks & Recreation", created_at: MaxKey },
    "SAFETY"
);

print("✅ Zone ranges defined for category-based routing");

// ─────────────────────────────────────────────
// 6. Verify sharding status
// ─────────────────────────────────────────────
print("\n─── Sharding Status ───────────────────────────────");
sh.status();
print("───────────────────────────────────────────────────\n");
print("✅ CivicMind sharding setup complete!");
