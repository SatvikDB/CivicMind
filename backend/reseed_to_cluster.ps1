# ============================================================
# CivicMind — Reseed data into the sharded cluster (port 27017)
# Run this AFTER start_sharded_cluster.ps1 completes
# ============================================================

$MONGOSH = "C:\Users\Asus\Downloads\mongosh-2.13.0-win32-x64\mongosh-2.13.0-win32-x64\bin\mongosh.exe"

Write-Host "`nReseeding CivicMind data into sharded cluster (mongos :27017)..." -ForegroundColor Cyan

# Run the Python seed script — it uses MONGO_URI from .env
# We temporarily override the env so it points to mongos
$env:MONGO_URI = "mongodb://localhost:27017"

$result = py "d:\CivicMind\backend\seed.py" 2>&1
Write-Host $result

# Verify distribution
Write-Host "`n=== Verifying shard distribution ===" -ForegroundColor Cyan
& $MONGOSH --port 27017 --eval @"
use('civicmind');
print('Total complaints:', db.complaints.countDocuments());

print('\n--- Count by category (should match zone routing) ---');
db.complaints.aggregate([
  { \$group: { _id: '\$category', count: { \$sum: 1 } } },
  { \$sort: { _id: 1 } }
]).forEach(r => print(' ', r._id, ':', r.count));

print('\n--- Shard distribution ---');
db.complaints.getShardDistribution();
"@ --quiet

Write-Host "`n✅ Done. Connect MongoDB Compass to: mongodb://localhost:27017" -ForegroundColor Green
