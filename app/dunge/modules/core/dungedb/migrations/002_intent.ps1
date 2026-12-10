@{
    Version = 2
    Name    = 'intent'
    Up      = {
        param([DungeDb]$db)
        # intention annoncee du monstre (JSON) ; NULL = a tirer
        $db.Query('ALTER TABLE run_monster ADD COLUMN intent TEXT;') | Out-Null
        return (@($db.Query('PRAGMA table_info(run_monster);') | Where-Object { $_.name -eq 'intent' }).Count -eq 1)
    }
}
