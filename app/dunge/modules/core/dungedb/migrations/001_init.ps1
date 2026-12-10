@{
    Version = 1
    Name    = 'init'
    Up      = {
        param([DungeDb]$db)
        $statements = @(
            'CREATE TABLE dunge_meta (key TEXT PRIMARY KEY, value TEXT);'
            'CREATE TABLE setting (key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TEXT);'
            "CREATE TABLE run (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                seed INTEGER NOT NULL,
                rng_counter INTEGER NOT NULL DEFAULT 0,
                start_dir TEXT NOT NULL,
                floors_target INTEGER NOT NULL,
                status TEXT NOT NULL CHECK (status IN ('active','won','dead','abandoned')),
                current_floor_id INTEGER,
                combat_monster_id INTEGER,
                pending_event TEXT,
                floors_cleared INTEGER NOT NULL DEFAULT 0,
                kills INTEGER NOT NULL DEFAULT 0,
                octets_earned INTEGER NOT NULL DEFAULT 0,
                yen_earned INTEGER NOT NULL DEFAULT 0,
                started_at TEXT NOT NULL,
                ended_at TEXT
            );"
            "CREATE UNIQUE INDEX run_one_active ON run(status) WHERE status = 'active';"
            "CREATE TABLE run_player (
                run_id INTEGER PRIMARY KEY REFERENCES run(id) ON DELETE CASCADE,
                hp INTEGER NOT NULL, hp_max INTEGER NOT NULL,
                atk INTEGER NOT NULL, def INTEGER NOT NULL, crit INTEGER NOT NULL,
                dodge INTEGER NOT NULL, spd INTEGER NOT NULL,
                octets INTEGER NOT NULL DEFAULT 0,
                class_key TEXT,
                statuses TEXT
            );"
            "CREATE TABLE run_floor (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                run_id INTEGER NOT NULL REFERENCES run(id) ON DELETE CASCADE,
                path TEXT NOT NULL COLLATE NOCASE,
                parent_floor_id INTEGER REFERENCES run_floor(id) ON DELETE CASCADE,
                depth INTEGER NOT NULL,
                page INTEGER NOT NULL DEFAULT 0,
                exhausted INTEGER NOT NULL DEFAULT 0,
                first_cleared INTEGER NOT NULL DEFAULT 0,
                is_boss INTEGER NOT NULL DEFAULT 0,
                visits INTEGER NOT NULL DEFAULT 0,
                entered_at TEXT NOT NULL,
                UNIQUE (run_id, path)
            );"
            "CREATE TABLE run_monster (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                floor_id INTEGER NOT NULL REFERENCES run_floor(id) ON DELETE CASCADE,
                kind TEXT NOT NULL CHECK (kind IN ('file','elite','guardian','boss')),
                source_name TEXT NOT NULL,
                type_key TEXT NOT NULL,
                page INTEGER NOT NULL,
                level INTEGER NOT NULL,
                hp INTEGER NOT NULL, hp_max INTEGER NOT NULL,
                atk INTEGER NOT NULL, def INTEGER NOT NULL, crit INTEGER NOT NULL,
                dodge INTEGER NOT NULL, spd INTEGER NOT NULL,
                statuses TEXT,
                reward_octets INTEGER NOT NULL,
                status TEXT NOT NULL DEFAULT 'alive' CHECK (status IN ('alive','dead')),
                UNIQUE (floor_id, kind, source_name)
            );"
            "CREATE TABLE run_door (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                floor_id INTEGER NOT NULL REFERENCES run_floor(id) ON DELETE CASCADE,
                name TEXT NOT NULL,
                state TEXT NOT NULL CHECK (state IN ('guarded','open','locked','looted')),
                guardian_id INTEGER REFERENCES run_monster(id) ON DELETE SET NULL,
                UNIQUE (floor_id, name)
            );"
            "CREATE TABLE run_inventory (
                run_id INTEGER NOT NULL REFERENCES run(id) ON DELETE CASCADE,
                item_key TEXT NOT NULL,
                qty INTEGER NOT NULL,
                PRIMARY KEY (run_id, item_key)
            );"
            "CREATE TABLE run_equipment (
                run_id INTEGER NOT NULL REFERENCES run(id) ON DELETE CASCADE,
                slot TEXT NOT NULL,
                item_key TEXT NOT NULL,
                PRIMARY KEY (run_id, slot)
            );"
            "CREATE TABLE run_shop (
                run_id INTEGER NOT NULL REFERENCES run(id) ON DELETE CASCADE,
                floor_id INTEGER NOT NULL REFERENCES run_floor(id) ON DELETE CASCADE,
                item_key TEXT NOT NULL,
                price INTEGER NOT NULL,
                qty INTEGER NOT NULL
            );"
            "CREATE TABLE run_log (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                run_id INTEGER NOT NULL REFERENCES run(id) ON DELETE CASCADE,
                floor_id INTEGER,
                kind TEXT NOT NULL CHECK (kind IN ('combat','loot','event','shop','move','yen')),
                message TEXT NOT NULL,
                payload TEXT,
                created_at TEXT NOT NULL
            );"
        )
        foreach ($s in $statements) { $db.Query($s) | Out-Null }
        return $db.db.TableExists('run_log')
    }
}
