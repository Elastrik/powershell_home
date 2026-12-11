# config/wallet.ps1
class Wallet {
    [long] $valeur
    [hashtable] $Metadata
    [string] $devise

    static [Wallet] getInstance() {
        if ($null -eq $global:economy_wallet) {
            $global:economy_wallet = [Wallet]::new()
        }
        return $global:economy_wallet
    }

    Wallet() {
        $db = [EconomyDb]::GetInstance()
        $this.Metadata = @{}
        $this.devise = $global:economy_devise
        $this.valeur = [Wallet]::ReadValue()
        foreach ($r in $db.Query('SELECT key,value FROM wallet_metadata')) {
            $this.Metadata[[string]$r.key] = [EconomyDb]::FromJson([string]$r.value)
        }
    }

    # Solde entier du compte 'wallet' (le core bank stocke des centimes)
    static [long] ReadValue() {
        $a = [Bank]::GetInstance().Get('wallet')
        if ($null -eq $a) { return 0 }
        return [long][Math]::Floor([decimal]$a.balance / $global:economy_minor_units)
    }

    # Relit le solde dans le cache (apres un rollback ou un mouvement externe)
    [void] Reload() {
        $this.valeur = [Wallet]::ReadValue()
    }

    # Ecriture relative : le decouvert reste permis
    hidden [void] ApplyDelta([long] $delta) {
        [Bank]::GetInstance().Post('wallet', $delta * $global:economy_minor_units, 'wallet', '', $null, $true)
        $this.Reload()
        $global:economy_wallet = $this
    }

    [void] Save() {
        # valeur du cache != base : applique l'ecart (relatif) puis relit
        $delta = [long]$this.valeur - [Wallet]::ReadValue()
        if ($delta -ne 0) { $this.ApplyDelta($delta) } else { $this.Reload() }
    }

    [void] AddValue([long] $amount) {
        $this.ApplyDelta($amount)
    }

    [void] SetMetadata([string] $key, [object] $value) {
        $this.Metadata[$key] = $value
        $db = [EconomyDb]::GetInstance()
        $db.Query('INSERT INTO wallet_metadata (key,value) VALUES (@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value', @{
            k = $key
            v = [EconomyDb]::ToJson($value)
        }) | Out-Null
    }

    [object] GetMetadata([string] $key) {
        return $this.Metadata[$key]
    }
}
