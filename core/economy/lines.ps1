# Contenus wallet, sac et équipement en lignes "body" de menu (core/menu : MenuLine).
# Aucun affichage ici : [Menu]::WriteBody ou le champ body d'un menu s'en chargent.
class EconomyLines {
    # Première ligne : le solde ; puis une ligne par métadonnée du wallet
    static [object[]] Wallet() {
        $wallet = [Wallet]::GetInstance()
        $lines = @(@{ segments = @(
                    @{ text = 'Solde : '; color = 'Gray' }
                    @{ text = "$($wallet.valeur) $($wallet.devise)"; color = 'Yellow' }
                ) })
        foreach ($entry in $wallet.Metadata.GetEnumerator()) {
            $lines += @{ segments = @(
                    @{ text = "$($entry.Key) : "; color = 'Magenta' }
                    @{ text = "$($entry.Value)"; color = 'White' }
                ) }
        }
        return $lines
    }

    static [object[]] Bag([Bag] $bag) {
        $lines = @()
        $devise = [Wallet]::GetInstance().devise
        foreach ($item in $bag.items) {
            $available = $item.IsAvailable()
            if ($available) {
                $lines += @{ segments = @(
                        @{ text = '  ✓ '; color = 'Yellow' }
                        @{ text = $item.name; color = [Item]::RarityColor($item.rarity, 'Yellow') }
                        @{ text = " (x$($item.quantity)) - $($item.price)$devise"; color = 'Yellow' }
                    ) }
            }
            else {
                $lines += @{ text = "  ✗ $($item.name) - INDISPONIBLE"; color = 'DarkGray' }
            }

            $descColor = if ($available) { 'Gray' } else { 'DarkGray' }
            $lines += @{ segments = @(
                    @{ text = '    └─ '; color = $descColor }
                    @{ text = $item.description; color = $descColor }
                ) }

            if ($item.Metadata.Count -eq 0) { continue }
            $lines += @{ text = '    └─ Effets :'; color = $(if ($available) { 'Magenta' } else { 'DarkGray' }) }
            $effectColor = if ($available) { 'White' } else { 'DarkGray' }
            foreach ($effect in [ItemEffects]::DescribeItem($item, $item.quantity)) {
                $lines += @{ segments = @(
                        @{ text = '       • '; color = $effectColor }
                        @{ text = $effect; color = $effectColor }
                    ) }
            }
        }
        if ($bag.items.Count -eq 0) {
            $lines += @{ text = '  ▢ Votre sac est vide...'; color = 'Gray' }
        }

        $total = $bag.GetItemCount()
        $summary = if ($bag.maxCapacity -eq 0) {
            "Total : $total (capacité illimitée)"
        }
        else {
            "Total : $total/$($bag.maxCapacity) ($([int]($total / $bag.maxCapacity * 100)) % plein)"
        }
        $lines += ''
        $lines += @{ text = $summary; color = 'Cyan' }
        return $lines
    }

    # Effets actifs d'une app (namespace item_effect.app)
    static [object[]] Equipment([string] $app) {
        $effects = [Bag]::GetInstance().GetActiveEffects($app)
        if ($effects.Count -eq 0) {
            return @(@{ text = '  Aucun équipement — visitez le marchand'; color = 'DarkGray' })
        }
        $lines = @()
        foreach ($fx in $effects) {
            $color = 'White'
            $suffix = ''
            if (-not $fx.active) {
                $color = 'DarkGray'
                $suffix = ' (inactif : prérequis manquant)'
            }
            $lines += @{ segments = @(
                    @{ text = '  • '; color = $color }
                    @{ text = "$($fx.text)$suffix"; color = $color }
                ) }
        }
        return $lines
    }
}
