@{
    Version = 6
    Name    = 'dock'
    Up      = {
        param([SailorDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS dock (path TEXT PRIMARY KEY, added_at TEXT);") | Out-Null

        $f = Join-Path $global:persistent_data 'docks.json'
        $imported = $false
        $set = [System.Collections.Generic.HashSet[string]]::new()
        if ((Test-Path -LiteralPath $f) -and ($null -eq $db.GetMeta('legacy.dock'))) {
            $imported = $true
            $d = Get-Content -LiteralPath $f -Raw -Encoding utf8 | ConvertFrom-Json
            foreach ($p in @($d.DockLocations)) {
                if ([string]::IsNullOrEmpty([string]$p)) { continue }
                $db.Query('INSERT OR IGNORE INTO dock (path,added_at) VALUES (@p,@a)', @{ p = [string]$p; a = [SailorDb]::Now() }) | Out-Null
                $set.Add([string]$p) | Out-Null
            }
            $db.SetMeta('legacy.dock', [SailorDb]::Now()) | Out-Null
        }

        if ($imported) {
            return ([long]$db.Scalar('SELECT COUNT(*) FROM dock') -eq $set.Count)
        }
        return $true
    }
    PostCommit = {
        param($db)
        [SailorDb]::RenameLegacy((Join-Path $global:persistent_data 'docks.json')) | Out-Null
    }
}
