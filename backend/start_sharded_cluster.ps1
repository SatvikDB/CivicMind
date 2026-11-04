# CivicMind - MongoDB Sharded Cluster Setup (No Docker)
# MongoDB 9.0  |  Windows PowerShell
#
# Topology:
#   Config Server RS  : localhost:27019
#   Shard 0 (INFRA)   : localhost:27100  Road + Water
#   Shard 1 (SANIT.)  : localhost:27110  Waste + Streetlight
#   Shard 2 (SAFETY)  : localhost:27120  Drainage + Safety
#   mongos Router     : localhost:27017  (app connects here)

$MONGOD  = "C:\Program Files\MongoDB\Server\9.0\bin\mongod.exe"
$MONGOS  = "C:\Program Files\MongoDB\Server\9.0\bin\mongos.exe"
$MONGOSH = "C:\Users\Asus\Downloads\mongosh-2.13.0-win32-x64\mongosh-2.13.0-win32-x64\bin\mongosh.exe"
$BASE    = "C:\data\civicmind_cluster"

# ── 1. Create directories ────────────────────────────────────
Write-Host ""
Write-Host "[1/6] Creating data directories..." -ForegroundColor Cyan
$dirs = @("$BASE\configsvr","$BASE\shard0","$BASE\shard1","$BASE\shard2","$BASE\logs")
foreach ($d in $dirs) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
Write-Host "      Done: $BASE" -ForegroundColor Green

# ── Helper: wait for a port to be ready ─────────────────────
function Wait-Port {
    param([int]$port, [string]$label)
    Write-Host "      Waiting for $label on port $port ..." -ForegroundColor Yellow -NoNewline
    $tries = 0
    $ready = $false
    while ($tries -lt 40) {
        Start-Sleep -Milliseconds 700
        $conn = Test-NetConnection -ComputerName localhost -Port $port -WarningAction SilentlyContinue -ErrorAction SilentlyContinue
        if ($conn.TcpTestSucceeded) { $ready = $true; break }
        $tries++
        Write-Host "." -NoNewline -ForegroundColor Yellow
    }
    if ($ready) {
        Write-Host " ready!" -ForegroundColor Green
    } else {
        Write-Host " TIMEOUT - check $BASE\logs" -ForegroundColor Red
        exit 1
    }
}

# ── 2. Kill anything on our ports ───────────────────────────
Write-Host ""
Write-Host "[2/6] Clearing ports 27017 27019 27100 27110 27120..." -ForegroundColor Cyan
foreach ($p in @(27017, 27019, 27100, 27110, 27120)) {
    $pids = Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty OwningProcess -ErrorAction SilentlyContinue
    if ($pids) {
        foreach ($pid in $pids) {
            Stop-Process -Id $pid -Force -ErrorAction SilentlyContinue
            Write-Host "      Stopped PID $pid on port $p" -ForegroundColor Yellow
        }
    }
}
Start-Sleep -Seconds 2
Write-Host "      Ports cleared" -ForegroundColor Green

# ── 3. Start Config Server ───────────────────────────────────
Write-Host ""
Write-Host "[3/6] Starting Config Server on port 27019..." -ForegroundColor Cyan
Start-Process -FilePath $MONGOD -ArgumentList `
    "--configsvr",
    "--replSet", "configReplSet",
    "--port", "27019",
    "--dbpath", "$BASE\configsvr",
    "--logpath", "$BASE\logs\configsvr.log",
    "--logappend",
    "--bind_ip", "localhost" `
    -WindowStyle Hidden

Wait-Port 27019 "ConfigServer"

& $MONGOSH --port 27019 --quiet --eval `
    "rs.initiate({_id:'configReplSet',configsvr:true,members:[{_id:0,host:'localhost:27019'}]}); print('configReplSet initiated');"

Start-Sleep -Seconds 3

# ── 4. Start 3 Shards ────────────────────────────────────────
Write-Host ""
Write-Host "[4/6] Starting 3 shard replica sets..." -ForegroundColor Cyan

$shards = @(
    [PSCustomObject]@{ name="shard0"; port=27100; path="$BASE\shard0"; log="$BASE\logs\shard0.log" },
    [PSCustomObject]@{ name="shard1"; port=27110; path="$BASE\shard1"; log="$BASE\logs\shard1.log" },
    [PSCustomObject]@{ name="shard2"; port=27120; path="$BASE\shard2"; log="$BASE\logs\shard2.log" }
)

foreach ($s in $shards) {
    Start-Process -FilePath $MONGOD -ArgumentList `
        "--shardsvr",
        "--replSet", $s.name,
        "--port", "$($s.port)",
        "--dbpath", $s.path,
        "--logpath", $s.log,
        "--logappend",
        "--bind_ip", "localhost" `
        -WindowStyle Hidden

    Wait-Port $s.port $s.name

    & $MONGOSH --port $s.port --quiet --eval `
        "rs.initiate({_id:'$($s.name)',members:[{_id:0,host:'localhost:$($s.port)'}]}); print('$($s.name) initiated');"

    Start-Sleep -Seconds 2
}

# ── 5. Start mongos ──────────────────────────────────────────
Write-Host ""
Write-Host "[5/6] Starting mongos router on port 27017..." -ForegroundColor Cyan
Start-Process -FilePath $MONGOS -ArgumentList `
    "--configdb", "configReplSet/localhost:27019",
    "--port", "27017",
    "--logpath", "$BASE\logs\mongos.log",
    "--logappend",
    "--bind_ip", "localhost" `
    -WindowStyle Hidden

Wait-Port 27017 "mongos"
Start-Sleep -Seconds 3

# ── 6. Configure sharding ────────────────────────────────────
Write-Host ""
Write-Host "[6/6] Configuring sharding on civicmind database..." -ForegroundColor Cyan

$setupScript = @'
// Add shards to cluster
sh.addShard("shard0/localhost:27100");
sh.addShard("shard1/localhost:27110");
sh.addShard("shard2/localhost:27120");
print("Shards added");

// Enable sharding on the database
sh.enableSharding("civicmind");
print("Sharding enabled on civicmind");

// Switch to civicmind and create indexes
use("civicmind");
db.complaints.createIndex({ category: 1, created_at: 1 }, { name: "shard_key_idx" });
db.complaints.createIndex({ id: 1 }, { unique: true, name: "complaint_id_unique" });
db.complaints.createIndex({ status: 1, priority_level: 1 }, { name: "status_priority_idx" });
db.complaints.createIndex({ deadline_at: 1, status: 1 }, { name: "deadline_status_idx" });
print("Indexes created");

// Shard the complaints collection
sh.shardCollection("civicmind.complaints", { category: 1, created_at: 1 });
print("complaints collection sharded");

// Zone tagging
sh.addShardToZone("shard0", "INFRA");
sh.addShardToZone("shard1", "SANITATION");
sh.addShardToZone("shard2", "SAFETY");

sh.updateZoneKeyRange("civicmind.complaints", { category: "Road",        created_at: MinKey }, { category: "Road",        created_at: MaxKey }, "INFRA");
sh.updateZoneKeyRange("civicmind.complaints", { category: "Water",       created_at: MinKey }, { category: "Water",       created_at: MaxKey }, "INFRA");
sh.updateZoneKeyRange("civicmind.complaints", { category: "Waste",       created_at: MinKey }, { category: "Waste",       created_at: MaxKey }, "SANITATION");
sh.updateZoneKeyRange("civicmind.complaints", { category: "Streetlight", created_at: MinKey }, { category: "Streetlight", created_at: MaxKey }, "SANITATION");
sh.updateZoneKeyRange("civicmind.complaints", { category: "Drainage",    created_at: MinKey }, { category: "Drainage",    created_at: MaxKey }, "SAFETY");
sh.updateZoneKeyRange("civicmind.complaints", { category: "Safety",      created_at: MinKey }, { category: "Safety",      created_at: MaxKey }, "SAFETY");
print("Zone ranges configured");

print("\n=== sh.status() ===");
sh.status();
'@

$setupScript | Out-File -FilePath "$BASE\setup_sharding.js" -Encoding utf8
& $MONGOSH --port 27017 --quiet --file "$BASE\setup_sharding.js"

# ── Done ─────────────────────────────────────────────────────
Write-Host ""
Write-Host "============================================================" -ForegroundColor Green
Write-Host " CIVICMIND SHARDED CLUSTER IS RUNNING" -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Green
Write-Host " mongos  -> localhost:27017  (connect app + Compass here)" -ForegroundColor White
Write-Host " shard0  -> localhost:27100  (Road + Water  [INFRA])" -ForegroundColor White
Write-Host " shard1  -> localhost:27110  (Waste + Streetlight  [SANITATION])" -ForegroundColor White
Write-Host " shard2  -> localhost:27120  (Drainage + Safety  [SAFETY])" -ForegroundColor White
Write-Host " Logs    -> $BASE\logs\" -ForegroundColor White
Write-Host "============================================================" -ForegroundColor Green
Write-Host ""
Write-Host "NEXT: run reseed_to_cluster.ps1 to load your data" -ForegroundColor Yellow
