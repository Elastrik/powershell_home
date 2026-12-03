# config/wallet.ps1
class Wallet {
    [long] $valeur
    [hashtable] $Metadata
    [string] $devise = '¥'

    static [Wallet] getInstance() {
        if ($null -eq $global:sailor_wallet) {
            $global:sailor_wallet = [Wallet]::new()
        }
        return $global:sailor_wallet
    }

    Wallet() {
        $db = [SailorDb]::GetInstance()
        $this.Metadata = @{}
        $v = $db.Scalar('SELECT valeur FROM wallet WHERE id=1')
        if ($null -eq $v) {
            $this.valeur = 1000
            $db.Query('INSERT OR IGNORE INTO wallet (id,valeur) VALUES (1,1000)') | Out-Null
        }
        else {
            $this.valeur = [long]$v
        }
        foreach ($r in $db.Query('SELECT key,value FROM wallet_metadata')) {
            $this.Metadata[[string]$r.key] = [SailorDb]::FromJson([string]$r.value)
        }
    }

    [void] Save() {
        $db = [SailorDb]::GetInstance()
        $db.Query('UPDATE wallet SET valeur=@v WHERE id=1', @{ v = [long]$this.valeur }) | Out-Null
        $global:sailor_wallet = $this
    }

    [void] AddValue([long] $amount) {
        $this.valeur += $amount
        $this.Save()
    }

    [void] SetMetadata([string] $key, [object] $value) {
        $this.Metadata[$key] = $value
        $db = [SailorDb]::GetInstance()
        $db.Query('INSERT INTO wallet_metadata (key,value) VALUES (@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value', @{
            k = $key
            v = [SailorDb]::ToJson($value)
        }) | Out-Null
    }

    [object] GetMetadata([string] $key) {
        return $this.Metadata[$key]
    }
}

class WalletRenderer {
    static [void] RenderWallet() {
        $w= [Wallet]::GetInstance()
        $inner = 40  # largeur intérieure fixe
        $top = "═" * ($inner + 2)
        $pad = 20
        
        Write-Host "  ╔══[ " -ForegroundColor DarkGray -NoNewline
        Write-Host "WALLET" -ForegroundColor Yellow -NoNewline
        Write-Host " ]$("═" * ($inner - 10))╗" -ForegroundColor DarkGray

        # solde
        $solde = "$($w.valeur) $($w.devise)"
        Write-Host "  ║  " -ForegroundColor DarkGray -NoNewline
        Write-Host "Solde      : " -ForegroundColor Gray -NoNewline
        Write-Host $solde.PadRight($inner - 13) -ForegroundColor Yellow -NoNewline
        Write-Host "║" -ForegroundColor DarkGray

        # metadata
        if ($w.Metadata.Count -gt 0) {
            Write-Host "  ╠$top╣" -ForegroundColor DarkGray
            $w.Metadata.GetEnumerator() | ForEach-Object {
                $val = "$($_.Value)"
                Write-Host "  ║  " -ForegroundColor DarkGray -NoNewline

                Write-Host "$($_.Key.PadRight($pad)) : " -ForegroundColor Magenta -NoNewline
                Write-Host $val.PadRight($inner - $pad - 3) -ForegroundColor White -NoNewline
                Write-Host "║" -ForegroundColor DarkGray
            }
        }

        Write-Host "  ╚$top╝" -ForegroundColor DarkGray
    }
}



