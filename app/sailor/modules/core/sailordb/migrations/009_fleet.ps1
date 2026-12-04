@{
    Version = 9
    Name    = 'fleet'
    Up      = {
        param([SailorDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS fleet_boat (
  id INTEGER PRIMARY KEY, name TEXT UNIQUE NOT NULL,
  type TEXT NOT NULL,
  level INTEGER NOT NULL DEFAULT 1, capacity INTEGER NOT NULL, speed INTEGER NOT NULL,
  home_port TEXT NOT NULL,
  location TEXT NOT NULL,
  destination TEXT,
  state TEXT NOT NULL DEFAULT 'idle',
  distance_left INTEGER NOT NULL DEFAULT 0,
  trip_value INTEGER NOT NULL DEFAULT 0, trip_files INTEGER NOT NULL DEFAULT 0,
  hold_value INTEGER NOT NULL DEFAULT 0, hold_files INTEGER NOT NULL DEFAULT 0,
  cargo_payload TEXT,
  last_error TEXT,
  purchase_price INTEGER NOT NULL, total_earned INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL
);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS fleet_site (
  id INTEGER PRIMARY KEY,
  boat_id INTEGER NOT NULL REFERENCES fleet_boat(id) ON DELETE CASCADE,
  path TEXT NOT NULL,
  target_path TEXT,
  stop_mode TEXT NOT NULL,
  trips_planned INTEGER,
  trips_done INTEGER NOT NULL DEFAULT 0,
  filter TEXT,
  status TEXT NOT NULL DEFAULT 'active',
  created_at TEXT NOT NULL, ended_at TEXT
);") | Out-Null
        $db.Query("CREATE UNIQUE INDEX IF NOT EXISTS ux_fleet_site_path ON fleet_site(path COLLATE NOCASE) WHERE status='active';") | Out-Null
        $db.Query("CREATE UNIQUE INDEX IF NOT EXISTS ux_fleet_site_boat ON fleet_site(boat_id) WHERE status='active';") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS fleet_event (
  id INTEGER PRIMARY KEY, boat_id INTEGER,
  at TEXT NOT NULL, level TEXT NOT NULL,
  message TEXT NOT NULL, read INTEGER NOT NULL DEFAULT 0
);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS fleet_log (
  id INTEGER PRIMARY KEY, boat_id INTEGER, site_id INTEGER, at TEXT NOT NULL,
  action TEXT NOT NULL,
  source TEXT NOT NULL, destination TEXT, size INTEGER, value INTEGER, reason TEXT
);") | Out-Null

        $nT = [long]$db.Scalar("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name IN ('fleet_boat','fleet_site','fleet_event','fleet_log')")
        $nI = [long]$db.Scalar("SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name IN ('ux_fleet_site_path','ux_fleet_site_boat')")
        if ($nT -ne 4 -or $nI -ne 2) { throw "Migration 009_fleet : schema incomplet (tables=$nT, index=$nI)" }
        return $true
    }
}
