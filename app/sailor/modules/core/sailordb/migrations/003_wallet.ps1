@{
    Version = 3
    Name    = 'wallet'
    Up      = {
        param([SailorDb]$db)
        $db.Query("CREATE TABLE IF NOT EXISTS wallet (id INTEGER PRIMARY KEY CHECK (id = 1), valeur INTEGER NOT NULL);") | Out-Null
        $db.Query("CREATE TABLE IF NOT EXISTS wallet_metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);") | Out-Null

        $f = Join-Path $global:persistent_data 'wallet.json'
        $expV = $null
        $expN = $null
        if ((Test-Path -LiteralPath $f) -and ($null -eq $db.GetMeta('legacy.wallet'))) {
            $d = Get-Content -LiteralPath $f -Raw -Encoding utf8 | ConvertFrom-Json
            $expV = [long]$d.valeur
            $expN = 0
            $db.Query("INSERT OR REPLACE INTO wallet (id,valeur) VALUES (1,@v)", @{ v = $expV }) | Out-Null
            if ($d.PSObject.Properties['Metadata'] -and $null -ne $d.Metadata) {
                foreach ($p in $d.Metadata.PSObject.Properties) {
                    $db.Query("INSERT OR REPLACE INTO wallet_metadata (key,value) VALUES (@k,@j)", @{
                        k = [string]$p.Name
                        j = [SailorDb]::ToJson($p.Value)
                    }) | Out-Null
                    $expN++
                }
            }
            $db.SetMeta('legacy.wallet', [SailorDb]::Now()) | Out-Null
        }
        elseif ([int]$db.Scalar('SELECT COUNT(*) FROM wallet') -eq 0) {
            $db.Query("INSERT INTO wallet (id,valeur) VALUES (1,1000)") | Out-Null
            $expV = 1000
            $expN = 0
        }

        $v = $db.Scalar('SELECT valeur FROM wallet WHERE id=1')
        if ($null -eq $v) { return $false }
        if ($null -eq $expV) { return $true }
        return (([long]$v -eq $expV) -and ([int]$db.Scalar('SELECT COUNT(*) FROM wallet_metadata') -eq $expN))
    }
    PostCommit = {
        param($db)
        [SailorDb]::RenameLegacy((Join-Path $global:persistent_data 'wallet.json')) | Out-Null
    }
}