class ShopMenu {
    # $true : l'utilisateur a quitte depuis la pause
    static [bool] Run([DungeRun] $run) {
        while ($true) {
            $floorId = [long]$run.Row().current_floor_id
            $stock = [RunShop]::new($run.Id).Stock($floorId)
            $octets = $run.Player().Octets
            $options = @()
            $i = 0
            foreach ($s in $stock) {
                $i++
                $item = [DungeCatalog]::GetInstance().Item([string]$s.item_key)
                $color = if ($octets -ge [int]$s.price) { $global:economy_state_colors.Available } else { $global:economy_state_colors.TooExpensive }
                $options += [InventoryRenderer]::ItemOption("$i", $item, " x$($s.qty) — $($s.price) o — $([InventoryRenderer]::Describe($item))", $color)
            }
            if ($stock.Count -eq 0) { $options += [PauseMenu]::Line('Étal vide', 'DarkGray') }
            $options += [PauseMenu]::CatchAll('Q', 'Retour', 'Gray')
            $options += [PauseMenu]::Opt('!', 'Pause', 'DarkGray')

            $body = @([PauseMenu]::MessageLines($run)) + @([PauseMenu]::FieldLine('Octets', [string]$octets, 'Yellow'))
            $choice = [PauseMenu]::Ask([PauseMenu]::Json('~~ MARCHAND ~~', 'Paiement en octets', $body, $options))

            if ($choice -eq 'Q') { break }
            if ($choice -eq '!') {
                if ([PauseMenu]::Show()) { return $true }
                continue
            }
            $run.Buy([string]$stock[[int]$choice - 1].item_key)
        }
        return $false
    }
}
