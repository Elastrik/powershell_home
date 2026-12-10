class Reef {

    static [bool] CanDetect() {
        return [Bag]::GetInstance().HasFlag('CanBreakReefs')
    }

    # Recif = dossier vide strict (1 niveau), hors port, hors chantier de flotte, hors lien/jonction
    static [bool] IsReef([string] $path) {
        try {
            if ([string]::IsNullOrWhiteSpace($path)) { return $false }
            if (-not (Test-Path -LiteralPath $path -PathType Container)) { return $false }
            $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
            if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $false }
            if ([DockMap]::isDock($path)) { return $false }
            if ([Fleet]::IsSite($path) -ne '') { return $false }
            return (-not [System.IO.Directory]::EnumerateFileSystemEntries($path).GetEnumerator().MoveNext())
        }
        catch {
            return $false
        }
    }

    static [System.IO.DirectoryInfo[]] List([string] $dir) {
        $res = [System.Collections.Generic.List[System.IO.DirectoryInfo]]::new()
        foreach ($d in @(Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction SilentlyContinue)) {
            if ([Reef]::IsReef($d.FullName)) { $res.Add($d) }
        }
        return $res.ToArray()
    }

    static [int] Count([string] $dir) {
        return @([Reef]::List($dir)).Count
    }

    static [bool] Break([string] $path) {
        $name = Split-Path -Path $path -Leaf
        if (-not [Reef]::CanDetect()) {
            Write-Host "Il vous faut un Briseroc (marchand)." -ForegroundColor Red
            return $false
        }
        if (-not [Reef]::IsReef($path)) {
            Write-Host "Ce n'est pas (ou plus) un récif : $name" -ForegroundColor Red
            return $false
        }
        $recycle = [Bag]::GetInstance().HasFlag('CanRelease')
        try {
            if ($recycle) {
                Add-Type -AssemblyName Microsoft.VisualBasic
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($path, 'OnlyErrorDialogs', 'SendToRecycleBin')
            }
            else {
                Remove-Item -LiteralPath $path -ErrorAction Stop
            }
        }
        catch {
            Write-Host "Impossible de briser le récif : $($_.Exception.Message)" -ForegroundColor Red
            return $false
        }
        if (Test-Path -LiteralPath $path) {
            Write-Host "Le récif résiste : $name" -ForegroundColor Red
            return $false
        }
        $wallet = [Wallet]::GetInstance()
        $wallet.AddValue([long]$global:sailor_reef_reward)
        $msg = "Récif brisé : $name (+$($global:sailor_reef_reward)$($wallet.devise))"
        if ($recycle) { $msg += " — à la Corbeille" }
        Write-Host $msg -ForegroundColor Green
        return $true
    }
}

class ReefMenu {

    # une option numerotee par recif, dans l'ordre de la liste recue
    static [string] Menu([System.IO.DirectoryInfo[]] $reefs) {
        $devise = [Wallet]::GetInstance().devise
        $options = @()
        $i = 1
        foreach ($d in $reefs) {
            $options += @{
                key     = "$i"
                label   = "$($d.Name)  (+$($global:sailor_reef_reward)$devise)"
                command = "exit"
                color   = "DarkCyan"
            }
            $i++
        }
        $options += [SailorScreen]::Back('Retour navigation')
        return [SailorScreen]::Json("~~ BRISEROC - Récifs ~~", (Get-Location).Path, "DarkCyan", $options, @())
    }

    # boucle : liste relue apres chaque destruction ; ferme quand il ne reste aucun recif
    static [void] Run() {
        while ($true) {
            $reefs = @([Reef]::List((Get-Location).Path))
            if ($reefs.Count -eq 0) { return }
            $menu = [Menu]::new([ReefMenu]::Menu($reefs))
            $choice = ([string]$menu.Show()).Trim()
            if ([SailorScreen]::BadNumber($menu, $choice)) { continue }
            if ($choice -notmatch '^\d+$') { return }
            [void][Reef]::Break($reefs[[int]$choice - 1].FullName)
        }
    }
}
