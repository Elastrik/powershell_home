@{
    Version = 8
    Name    = 'shortcut'
    Up      = {
        param([SailorDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS shortcut (id INTEGER PRIMARY KEY AUTOINCREMENT, path TEXT UNIQUE NOT NULL, label TEXT, use_count INTEGER DEFAULT 0, added_at TEXT, last_used TEXT);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS shortcut_reward (day TEXT PRIMARY KEY, earned INTEGER DEFAULT 0);") | Out-Null

        $f = Join-Path $global:persistent_data 'database/shortcut.sqlite'
        $imported = $false
        $s = @(); $r = @()
        if ((Test-Path -LiteralPath $f) -and ($null -eq $db.GetMeta('legacy.shortcut'))) {
            $imported = $true
            $old = [DataBaseManager]::new($f, $false)
            try {
                if ($old.TableExists('shortcuts')) { $s = @($old.Query('SELECT * FROM shortcuts ORDER BY id') | Where-Object { $null -ne $_ }) }
                if ($old.TableExists('rewards')) { $r = @($old.Query('SELECT * FROM rewards') | Where-Object { $null -ne $_ }) }
            } finally { $old.Disconnect() }

            $nz = { param($v) if ($null -eq $v -or $v -is [System.DBNull]) { [DBNull]::Value } else { $v } }
            $sumSrc = [long]0
            foreach ($row in $s) {
                $uc = if ($null -eq $row.use_count -or $row.use_count -is [System.DBNull]) { [long]0 } else { [long]$row.use_count }
                $sumSrc += [long]$row.id
                $db.Query('INSERT INTO shortcut (id,path,label,use_count,added_at,last_used) VALUES (@id,@p,@l,@u,@a,@lu)', @{
                    id = [long]$row.id
                    p  = [string]$row.path
                    l  = (& $nz $row.label)
                    u  = $uc
                    a  = (& $nz $row.added_at)
                    lu = (& $nz $row.last_used)
                }) | Out-Null
            }
            foreach ($row in $r) {
                $e = if ($null -eq $row.earned -or $row.earned -is [System.DBNull]) { [long]0 } else { [long]$row.earned }
                $db.Query('INSERT INTO shortcut_reward (day,earned) VALUES (@d,@e)', @{ d = [string]$row.day; e = $e }) | Out-Null
            }
            $db.SetMeta('legacy.shortcut', [SailorDb]::Now()) | Out-Null
        }

        if ($imported) {
            $okS = ([long]$db.Scalar('SELECT COUNT(*) FROM shortcut') -eq $s.Count)
            $okR = ([long]$db.Scalar('SELECT COUNT(*) FROM shortcut_reward') -eq $r.Count)
            $sumDb = $db.Scalar('SELECT COALESCE(SUM(id),0) FROM shortcut')
            $okSum = ([long]$sumDb -eq $sumSrc)
            return ($okS -and $okR -and $okSum)
        }
        return $true
    }
    PostCommit = {
        param($db)
        $f = Join-Path $global:persistent_data 'database/shortcut.sqlite'
        try { $t = 'System.Data.SQLite.SQLiteConnection' -as [type]; if ($t) { $t::ClearAllPools() } } catch {}
        [SailorDb]::RenameLegacy($f) | Out-Null
    }
}
