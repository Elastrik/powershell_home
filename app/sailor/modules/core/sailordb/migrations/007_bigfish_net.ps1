@{
    Version = 7
    Name    = 'bigfish_net'
    Up      = {
        param([SailorDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS bigfish_net (path TEXT PRIMARY KEY, tag TEXT, position INTEGER NOT NULL);") | Out-Null

        $f = Join-Path $global:persistent_data 'net.json'
        $imported = $false
        $set = [System.Collections.Generic.HashSet[string]]::new()
        if ((Test-Path -LiteralPath $f) -and ($null -eq $db.GetMeta('legacy.net'))) {
            $imported = $true
            $raw = Get-Content -LiteralPath $f -Raw -Encoding utf8
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $arr = @($raw | ConvertFrom-Json)
                $i = 0
                foreach ($e in $arr) {
                    $pos = $i
                    $i++
                    $p = [string]$e.path
                    if ([string]::IsNullOrEmpty($p)) { continue }
                    $db.Query('INSERT OR IGNORE INTO bigfish_net (path,tag,position) VALUES (@p,@t,@pos)', @{ p = $p; t = [string]$e.tag; pos = $pos }) | Out-Null
                    $set.Add($p) | Out-Null
                }
            }
            $db.SetMeta('legacy.net', [SailorDb]::Now()) | Out-Null
        }

        if ($imported) {
            return ([long]$db.Scalar('SELECT COUNT(*) FROM bigfish_net') -eq $set.Count)
        }
        return $true
    }
    PostCommit = {
        param($db)
        [SailorDb]::RenameLegacy((Join-Path $global:persistent_data 'net.json')) | Out-Null
    }
}
