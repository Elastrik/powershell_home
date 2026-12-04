#######################
# CLASSES PRINCIPALES #
#######################
# Type de poisson
class FishType {
    static [Hashtable] $fishSize = @{
        'krill'     = 0KB
        'maquereau' = 10KB
        'saumon'    = 1MB
        'daurade'   = 100MB
        'thon'      = 500MB
        'orque'     = 1GB
        'baleine'   = 10GB
    }
    static [Hashtable] $fishColor = @{
        'krill'     = 'DarkGray'
        'maquereau' = 'Gray'
        'saumon'    = 'White'
        'daurade'   = 'Green'
        'thon'      = 'Yellow'
        'orque'     = 'Red'
        'baleine'   = 'Magenta'
    }
    [String] $name
    [String] $color
    
    FishType([System.IO.FileInfo] $file) {
        $this.name = 'krill'  # valeur par défaut

        [FishType]::fishSize.GetEnumerator() |
        Sort-Object Value -Descending |
        ForEach-Object {
            if ($file.Length -ge $_.Value -and $this.name -eq 'krill') {
                $this.name = $_.Key
            }
        }
        $this.color = [FishType]::fishColor[$this.name]

    }

}
# Poissons
class FishFile {
    [System.IO.FileInfo] $file
    [FishType]           $fishType
    [string]             $displaySize
    [long]               $valeur
    [string]             $tag = ''   # '', 'epave', 'algue'

    # valeur de vente hors bonus d'items (epave x1.5), arrondie au superieur
    [int] GetBaseSaleValue() {
        $v = [double]$this.valeur
        if ($this.tag -eq 'algue') { $v = 1 }
        if ($this.tag -eq 'epave') { $v = $v * 1.5 }
        return [int][math]::Ceiling($v)
    }

    # valeur de vente : base -> epave x1.5 -> bonus FishValueBonus -> Ceiling final
    [int] GetSaleValue() {
        $v = [double]$this.valeur
        if ($this.tag -eq 'algue') { $v = 1 }
        if ($this.tag -eq 'epave') { $v = $v * 1.5 }
        $v = $v * (1 + ([Bag]::GetInstance().GetModifier('FishValueBonus') / 100))
        return [int][math]::Ceiling($v)
    }

    # constructeur
    FishFile([System.IO.FileInfo] $file) {
        $this.file = $file
        $this.fishType = New-Object -TypeName FishType -ArgumentList $file
        $this.valeur = [math]::Ceiling($this.file.Length / 1MB / 10) 
        if ($this.valeur -eq 0) { $this.valeur = 1 }
        $unit = 'Go'
        $size = [math]::Round($this.file.Length / 1GB, 2)
        if ($size -lt 1) { 
            $unit = 'Mo'
            $size = [math]::Round($this.file.Length / 1MB, 2)
            if ($size -lt 1) { 
                $unit = 'Ko'
                $size = [math]::Round($this.file.Length / 1KB, 2)
            } 
        }
        $this.displaySize = "$size" + $unit
    }


}

# Filet de poisson 
class FishNet {
    [System.Collections.Generic.List[FishFile]] $net
    [int] $capacity = 1
  

    FishNet() {
        $this.net = [System.Collections.Generic.List[FishFile]]::new()

    }

    [FishNet] AddFish([FishFile] $fish) {
        $this.net.Add($fish)
        $this.Persist()
        return $this
    }

    [bool] Contains([string] $path) {
        foreach ($f in $this.net) {
            if ($f.file.FullName -eq $path) { return $true }
        }
        return $false
    }

    # Envoie le fichier a la Corbeille (Vivier) ou le supprime
    [void] DisposeFile([FishFile] $fish) {
        if ([Bag]::GetInstance().HasFlag('CanRelease')) {
            Add-Type -AssemblyName Microsoft.VisualBasic
            $fs = 'Microsoft.VisualBasic.FileIO.FileSystem' -as [type]
            $fs::DeleteFile($fish.file.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin')
        }
        else {
            Remove-Item -LiteralPath $fish.file.FullName -ErrorAction Stop
        }
    }

    # Supprime puis credite les poissons de $toSell ; les echecs restent dans le filet
    hidden [void] SellList([FishFile[]] $toSell, [FishWallet] $wallet) {
        foreach ($fish in $toSell) {
            try {
                $this.DisposeFile($fish)
            }
            catch {
                Write-Host "  Echec de suppression : $($fish.file.Name) ($($_.Exception.Message))" -ForegroundColor Red
                continue
            }
            $wallet.AddCatch($fish) | Out-Null
            $this.net.Remove($fish) | Out-Null
        }
        $this.Persist()
    }

    [Fishnet] Sell([fishWallet] $wallet) {
        $this.SellList(@($this.net), $wallet)
        return $this
    }

    [FishNet] SellByType([string] $typename, [FishWallet] $wallet) {
        $this.SellList(@($this.net | Where-Object { $_.fishType.name -eq $typename }), $wallet)
        return $this
    }

    [Fishnet] empty() {

        $this.net.clear()
        $this.Persist()
        return $this
    }
    [int] getCapacity() {
        return $this.capacity + [Bag]::GetInstance().GetModifier('NetCapacity')
    }
    [int] getDeepCapacity() {
        return $this.getCapacity() + [Bag]::GetInstance().GetModifier('DeepNetCapacity')
    }
    # places restantes (capacite normale ou profonde)
    [int] Remaining([bool] $deep) {
        $cap = $this.getCapacity()
        if ($deep) { $cap = $this.getDeepCapacity() }
        return [math]::Max(0, $cap - $this.net.Count)
    }

    # Glaciere : persistance du filet
    [void] Persist() {
        if (-not [Bag]::GetInstance().HasFlag('CanKeepNet')) {
            [SailorDb]::GetInstance().Query('DELETE FROM bigfish_net') | Out-Null
            return
        }
        $rows = [System.Collections.Generic.List[hashtable]]::new(); $i = 0
        foreach ($f in $this.net) { $rows.Add(@{ path = $f.file.FullName; tag = [string]$f.tag; pos = $i }); $i++ }
        $db = [SailorDb]::GetInstance()
        $body = {
            $db.Query('DELETE FROM bigfish_net') | Out-Null
            foreach ($r in $rows) { $db.Query('INSERT OR IGNORE INTO bigfish_net (path,tag,position) VALUES (@p,@t,@pos)', @{ p = $r.path; t = $r.tag; pos = $r.pos }) | Out-Null }
        }.GetNewClosure()
        $db.InTx($body)
    }
    [void] Restore() {
        if (-not [Bag]::GetInstance().HasFlag('CanKeepNet')) { return }
        $rows = @([SailorDb]::GetInstance().Query('SELECT path, tag FROM bigfish_net ORDER BY position'))
        foreach ($entry in $rows) {
            if ($entry.path -and (Test-Path -LiteralPath $entry.path -PathType Leaf) -and -not $this.Contains([string]$entry.path)) {
                $fish = [FishFile]::new((Get-Item -LiteralPath $entry.path))
                $fish.tag = [string]$entry.tag
                $this.net.Add($fish)
            }
        }
    }




}
# Le pecheur
class Fisher {
    [FishNet]   $net
    
    Fisher() {
        $this.net = [Fishnet]::New()
    }
    # Ajoute au filet (sans doublon) les plus gros fichiers, bornes par $max ; type optionnel
    hidden [void] FillNet([object[]] $files, [string] $typename, [int] $max) {
        if ($max -le 0) { return }
        $added = 0
        foreach ($f in ($files | Sort-Object Length -Descending)) {
            if ($added -ge $max) { break }
            if ($this.net.Contains($f.FullName)) { continue }
            $fish = [FishFile]::new($f)
            if ($typename -and $fish.fishType.name -ne $typename) { continue }
            $this.net.net.Add($fish)
            $added++
        }
        $this.net.Persist()
    }

    [Fisher] Fish() {
        $files = @(Get-ChildItem -File -ErrorAction SilentlyContinue)
        $this.FillNet($files, '', $this.net.Remaining($false))
        return $this
    }

    [Fisher] FishByCount([int] $n) {
        $files = @(Get-ChildItem -File -ErrorAction SilentlyContinue)
        $max = [math]::Min($n, $this.net.Remaining($false))
        $this.FillNet($files, '', $max)
        return $this
    }

    [Fisher] FishByType([string] $typename) {
        $files = @(Get-ChildItem -File -ErrorAction SilentlyContinue)
        $this.FillNet($files, $typename, $this.net.Remaining($false))
        return $this
    }
    [Fisher] DeepFish() {
        $files = @(Get-ChildItem -Recurse -File -ErrorAction SilentlyContinue)
        $this.FillNet($files, '', $this.net.Remaining($true))
        return $this
    }
    [Fisher] DeepFishByType([string] $typename) {
        $files = @(Get-ChildItem -File -Recurse -ErrorAction SilentlyContinue)
        $this.FillNet($files, $typename, $this.net.Remaining($true))
        return $this
    }

    # Ajoute un poisson si place restante et absent du filet
    [bool] AddIfRoom([FishFile] $fish, [string] $tag) {
        if ($this.net.Remaining($false) -le 0) { return $false }
        if ($this.net.Contains($fish.file.FullName)) { return $false }
        $fish.tag = $tag
        $this.net.AddFish($fish)
        return $true
    }

    # Harpon : choisir un fichier du dossier courant
    [int] Harpoon() {
        $files = @(Get-ChildItem -File)
        if ($files.Count -eq 0) {
            Write-Host "  Aucun fichier ici." -ForegroundColor DarkGray
            return 0
        }
        $i = 1
        foreach ($f in $files) {
            Write-Host "  $($i.ToString().PadLeft(3,' ')). $($f.Name)" -ForegroundColor Yellow
            $i++
        }
        $choice = Read-Host "  Numero du fichier a harponner (vide = annuler)"
        if ($choice -notmatch '^\d+$' -or [int]$choice -lt 1 -or [int]$choice -gt $files.Count) { return 0 }
        if ($this.AddIfRoom([FishFile]::new($files[[int]$choice - 1]), '')) { return 1 }
        Write-Host "  Filet plein ou fichier deja present." -ForegroundColor Red
        return 0
    }

    # Epaves : fichiers non modifies depuis plus de 365 jours
    [int] FishWrecks() {
        $limit = (Get-Date).AddDays(-365)
        $added = 0
        $candidates = @(Get-ChildItem -File | Where-Object { $_.LastWriteTime -lt $limit } | Sort-Object Length -Descending)
        foreach ($f in $candidates) {
            if ($this.AddIfRoom([FishFile]::new($f), 'epave')) { $added++ }
        }
        return $added
    }

    # Bancs : doublons (taille puis hash), garde le plus ancien, copies au filet
    [int] DetectSchools() {
        $added = 0
        $bySize = Get-ChildItem -File | Where-Object { $_.Length -gt 0 } | Group-Object Length | Where-Object { $_.Count -gt 1 }
        $schoolNo = 0
        foreach ($sizeGroup in $bySize) {
            $byHash = @($sizeGroup.Group | Get-FileHash -ErrorAction SilentlyContinue | Group-Object Hash | Where-Object { $_.Count -gt 1 })
            foreach ($school in $byHash) {
                $schoolNo++
                $files = @($school.Group | ForEach-Object { Get-Item -LiteralPath $_.Path } | Sort-Object LastWriteTime)
                Write-Host "  Banc $schoolNo ($($files.Count) copies)" -ForegroundColor Cyan
                Write-Host "    garde : $($files[0].Name)" -ForegroundColor Green
                foreach ($copy in ($files | Select-Object -Skip 1)) {
                    if ($this.AddIfRoom([FishFile]::new($copy), '')) {
                        $added++
                        Write-Host "    filet : $($copy.Name)" -ForegroundColor Yellow
                    }
                    else {
                        Write-Host "    ignore : $($copy.Name)" -ForegroundColor DarkGray
                    }
                }
            }
        }
        if ($schoolNo -eq 0) { Write-Host "  Aucun banc detecte." -ForegroundColor DarkGray }
        return $added
    }

    # Algues : extensions listees par l'item
    [int] FishAlgae() {
        $raw = [Bag]::GetInstance().GetData('AlgaeExtensions')
        $extensions = @()
        if ($raw) { $extensions = @(([string]$raw).Split(',') | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ }) }
        $added = 0
        $candidates = @(Get-ChildItem -File | Where-Object { $extensions -contains $_.Extension.ToLower() })
        foreach ($f in $candidates) {
            if ($this.AddIfRoom([FishFile]::new($f), 'algue')) { $added++ }
        }
        return $added
    }



    [Fisher] Sell([fishWallet] $wallet) {
        $this.net.Sell($wallet)
        return $this
    }
    [Fisher] SellByType([string] $typename, [FishWallet] $wallet) {
        $this.net.SellByType($typename, $wallet)
        return $this
    }
    [System.Collections.Generic.List[FishFile]] Scan() {
        $result = [System.Collections.Generic.List[FishFile]]::new()
        

        Get-ChildItem -File 
        | Sort-Object Length -Descending 
        | ForEach-Object {
            $fish = [FishFile]::new($_)
            $result.add($fish)

        }
        Write-host "Scan made " -ForegroundColor Green
        return $result 
    }
    [System.Collections.Generic.List[FishFile]] DeepScan() {
        $result = [System.Collections.Generic.List[FishFile]]::new()
        

        Get-ChildItem -File -Recurse 
        | Sort-Object DirectoryName -Descending 
        | ForEach-Object {
            $fish = [FishFile]::new($_)
            $result.add($fish)

        }
        Write-host "Scan made " -ForegroundColor Green
        return $result 
    }

}


########################
# CLASSES DE RENDERING #
########################
class FishRenderer {

    [void] RenderNet([BigFish] $bf, [bool] $selling = $false, [string] $type) {
        $this.RenderHeader($bf)
        $this.renderWallet($bf)
        $netColor = 'Cyan'
        Write-Host ""
        if ($selling) {
            $netColor = 'Red'
            Write-Host "~~ A VENDRE ~~" -ForegroundColor $netColor    
        }
        Write-Host "#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#" -ForegroundColor $netColor
        Write-Host "-#-#- [$(([String]$bf.fisher.net.net.count).PadLeft(4,' '))/$(([String]$bf.fisher.net.getCapacity()).PadLeft(4,' '))] poissons dans le filet -#-#-" -ForegroundColor $netColor
        if ([string]::IsNullOrEmpty($type)) {

            foreach ($fish in $bf.Fisher.net.net) {
                $this.RenderFish($fish)
            }
        }
        else {
            foreach ($fish in $bf.Fisher.net.net) {
                if ($fish.fishtype.name -eq $type) {
                    $this.RenderFish($fish)
                }
            }
        }
        Write-Host "#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#-#" -ForegroundColor $netColor
        if ($selling -eq $false) { $this.RenderFooter() }
    }
    # surcharge pour le mode par défaut
    [void] RenderNet([BigFish] $bf) {
        $this.RenderNet($bf, $false, $null)
        Read-Host "[Entrée pour continuer]"
    }

    [void] RenderFish([FishFile] $fish) {
        $padding = 50
        $filler = '-'
        $fishLabel = "[$($fish.fishType.name)]" 

        $color = $fish.fishType.color

        Write-Host "~>$($fishLabel.padRight(12,'~')) " -ForegroundColor $color -NoNewline
        Write-Host "$($fish.file.Name.PadRight($padding,$filler))" -ForegroundColor $color -NoNewline
        $tagLabel = ''
        if ($fish.tag -eq 'epave') { $tagLabel = ' [épave]' }
        elseif ($fish.tag -eq 'algue') { $tagLabel = ' [algue]' }
        Write-Host " — $($fish.displaySize) -$($fish.GetSaleValue())$([Wallet]::GetInstance().devise)$tagLabel" -ForegroundColor $color
    }
    static [string] FormatSize([long] $bytes) {
        $unit = 'Go'
        $size = [math]::Round($bytes / 1GB, 2)
        if ($size -lt 1) {
            $unit = 'Mo'
            $size = [math]::Round($bytes / 1MB, 2)
            if ($size -lt 1) {
                $unit = 'Ko'
                $size = [math]::Round($bytes / 1KB, 2)
            }
        }
        return "$size$unit"
    }
    [void] RenderWallet([BigFish] $bf) {
        [WalletRenderer]::RenderWallet()
        
    }

    [void] RenderHeader([BigFish] $bf) {
        $logo = @(
            "  ██████╗ ██╗ ██████╗     ███████╗██╗███████╗██╗  ██╗"
            "  ██╔══██╗██║██╔════╝     ██╔════╝██║██╔════╝██║  ██║"
            "  ██████╔╝██║██║  ███╗    █████╗  ██║███████╗███████║"
            "  ██╔══██╗██║██║   ██║    ██╔══╝  ██║╚════██║██╔══██║"
            "  ██████╔╝██║╚██████╔╝    ██║     ██║███████║██║  ██║"
            "  ╚═════╝ ╚═╝ ╚═════╝     ╚═╝     ╚═╝╚══════╝╚═╝  ╚═╝"
        )

        $colors = @("Cyan", "Cyan", "Blue", "Blue", "Magenta", "Magenta")
        write-host ""
        for ($i = 0; $i -lt $logo.Length; $i++) {
            Write-Host $logo[$i] -ForegroundColor $colors[$i]
        }

        $here = (Get-Location).Path
        if ([Fleet]::IsSite($here)) {
            Write-Host "  EN_CHANTIER_$(Split-Path $here -Leaf)" -ForegroundColor Red
        }
    }
    [void] RenderScan([System.Collections.Generic.List[FishFile]] $scan, [BigFish] $bf) {
        
        $this.RenderHeader($bf)
        
        Write-Host ""
        Write-Host "~ Résultat du scan  ~" -ForegroundColor Yellow
        
        $count = 0
        $savedLocation = ""
        $value = 0
        $length = 0
        $totalValue = 0
        $totalLength = 0
        foreach ($fish in $scan) {
            $count++
            $location = $fish.file.DirectoryName

            if ($location -ne $savedLocation) {
                if ($savedLocation -ne "") {
                    Write-Host "Valeur totale : $($value) $([Wallet]::GetInstance().devise) ($([FishRenderer]::FormatSize($length))) "  -ForegroundColor DarkRed
                    $value = 0
                    $length = 0
                }

                Write-Host ""
                Write-Host "Emplacement : [$($location)] " -ForegroundColor Magenta
            }

            $saleValue = $fish.GetSaleValue()
            $value += $saleValue
            $length += $fish.file.Length
            $totalValue += $saleValue
            $totalLength += $fish.file.Length

            $this.RenderFish($fish)
            $savedLocation = $location
        }
        # dernier dossier
        Write-Host "Valeur totale : $($value) $([Wallet]::GetInstance().devise) ($([FishRenderer]::FormatSize($length))) "  -ForegroundColor DarkRed
        Write-Host "Total general : $($totalValue) $([Wallet]::GetInstance().devise) ($([FishRenderer]::FormatSize($totalLength))) "  -ForegroundColor DarkRed

        Write-Host "~ Total : $count poissons  ~" -ForegroundColor Yellow
        Read-Host "[Entrée pour continuer]"        

    }


    [void] RenderFooter() {
        Write-Host ""
        Write-Host "~ Belle prise ? ~" -ForegroundColor Cyan
    }

    [void] RenderError([string] $message) {
        Write-Host "  ~* $message *~" -ForegroundColor Red
    }

    [void] RenderSuccess([string] $message) {
        Write-Host "  ~* $message *~" -ForegroundColor Green
    }

    # Item requis entre crochets (vide si deja debloque ou item inconnu)
    [string] ReqLabel([string] $effectKey) {
        $item = [Merchant]::FindByEffect($effectKey)
        if (-not $item) { return '' }
        return "[$($item.name)]"
    }

    [void] RenderHelp([Bigfish] $bf) {
        $this.RenderHeader($bf)
        Write-Host ""
        Write-Host "  COMMANDES DISPONIBLES" -ForegroundColor White
        Write-Host "  ──────────────────────────────────────────────────────" -ForegroundColor DarkGray
        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "fish <n>         " -ForegroundColor Yellow -NoNewline
        Write-Host "Peche les n plus gros fichiers du repertoire" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "fish <type>      " -ForegroundColor Yellow -NoNewline
        Write-Host "Peche les fichiers d'un type donne $($this.ReqLabel('CanFishByType'))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "deepfish <n>     " -ForegroundColor Yellow -NoNewline
        Write-Host "Peche les n plus gros fichiers du repertoire et sous dossier $($this.ReqLabel('CanGoDeep'))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "deepfish <type>  " -ForegroundColor Yellow -NoNewline
        Write-Host "Peche les fichiers d'un type donne du repertoire et sous dossier $($this.ReqLabel('CanGoDeep'))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "scan             " -ForegroundColor Yellow -NoNewline
        Write-Host "Scanne le repertoire $($this.ReqLabel('CanScan'))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "deepscan         " -ForegroundColor Yellow -NoNewline
        Write-Host "Scanne le repertoire et sous dossier $($this.ReqLabel('CanDeepScan'))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "harpoon          " -ForegroundColor Yellow -NoNewline
        Write-Host "Choisit un fichier du repertoire a mettre au filet $($this.ReqLabel('CanHarpoon'))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "wrecks           " -ForegroundColor Yellow -NoNewline
        Write-Host "Peche les epaves (fichiers > 365 j, +50 %) $($this.ReqLabel('CanFishWrecks'))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "schools          " -ForegroundColor Yellow -NoNewline
        Write-Host "Detecte les doublons, copies au filet $($this.ReqLabel('CanDetectSchools'))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "algae            " -ForegroundColor Yellow -NoNewline
        Write-Host "Peche les algues (extensions de l'item, valeur 1) $($this.ReqLabel('CanFishAlgae'))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "gear             " -ForegroundColor Yellow -NoNewline
        Write-Host "Affiche l'equipement actif" -ForegroundColor Gray


        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "net              " -ForegroundColor Yellow -NoNewline
        Write-Host "Affiche le contenu du filet" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "net empty        " -ForegroundColor Yellow -NoNewline
        Write-Host "Vide le filet sans supprimer les fichiers" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "sell             " -ForegroundColor Yellow -NoNewline
        Write-Host "Supprime les fichiers du filet et credite le wallet (Corbeille avec $($this.ReqLabel('CanRelease')))" -ForegroundColor Gray

        Write-Host "  bigfish " -ForegroundColor Cyan -NoNewline
        Write-Host "help             " -ForegroundColor Yellow -NoNewline
        Write-Host "Affiche cette aide" -ForegroundColor Gray

        Write-Host "  ──────────────────────────────────────────────────────" -ForegroundColor DarkGray
        Write-Host ""
        Write-Host "  TYPES DE POISSONS" -ForegroundColor White
        Write-Host "  ──────────────────────────────────────────────────────" -ForegroundColor DarkGray

        $types = @(
            @{ Name = "krill"; Size = "< 10 Ko"; Color = "DarkGray" }
            @{ Name = "maquereau"; Size = "> 10 Ko"; Color = "Gray" }
            @{ Name = "saumon"; Size = "> 1 Mo"; Color = "White" }
            @{ Name = "daurade"; Size = "> 100 Mo"; Color = "Green" }
            @{ Name = "thon"; Size = "> 500 Mo"; Color = "Yellow" }
            @{ Name = "orque"; Size = "> 1 Go"; Color = "Red" }
            @{ Name = "baleine"; Size = "> 10 Go"; Color = "Magenta" }
        )
        foreach ($t in $types) {
            Write-Host "  ~>[$($t.Name.PadRight(10))]  $($t.Size)" -ForegroundColor $t.Color
        }
        Write-Host "  ──────────────────────────────────────────────────────" -ForegroundColor DarkGray
        Write-Host ""
    }
}

class BigFishMenu {
    # Positionne l'ecran suivant de la boucle BigFish.Execute
    static [void] Go([string] $screen) {
        $global:sailor_bigfish_screen = $screen
    }

    # Resout une saisie en sous-dossier du repertoire courant : nom exact puis prefixe unique
    static [string] ResolveFolder([string] $typed) {
        if ([string]::IsNullOrWhiteSpace($typed)) { return "" }
        $typed = $typed.Trim()
        $dirs = @(Get-ChildItem -Directory -ErrorAction SilentlyContinue)
        $exact = @($dirs | Where-Object { $_.Name -ieq $typed })
        if ($exact.Count -ge 1) { return $exact[0].FullName }
        $prefix = @($dirs | Where-Object { $_.Name.StartsWith($typed, [System.StringComparison]::OrdinalIgnoreCase) })
        if ($prefix.Count -eq 1) { return $prefix[0].FullName }
        return ""
    }

    static [hashtable] QuitOption() {
        return [BigFishMenu]::QuitOption($false)
    }

    # $catchAll : Entree / toute touche non prevue quitte aussi
    static [hashtable] QuitOption([bool] $catchAll) {
        $option = @{
            key     = "Q"
            label   = "Quitter le programme"
            command = @("[BigFishMenu]::Go('quit')", "exit")
            color   = "Gray"
        }
        if ($catchAll) {
            $option.label = "Quitter (Entrée)"
            $option.catchAll = $true
        }
        return $option
    }

    # Emplacement court : "📍 dossier [PORT]"
    static [string] Location() {
        $path = (Get-Location).Path
        $name = Split-Path -Path $path -Leaf
        if ([string]::IsNullOrEmpty($name)) { $name = $path }
        $portTag = ""
        if ([DockMap]::isDock($path)) { $portTag = " [PORT]" }
        return "📍 $name$portTag"
    }

    # Options de port (vente + marchand) si on est a quai
    static [object[]] PortOptions() {
        $list = @()
        if ([DockMap]::isDock((Get-Location).Path)) {
            $list += @{
                key     = "V"
                label   = "Vendre les poissons"
                command = @("bigfish sell", "exit")
                color   = "Green"
            }
            $list += @{
                key     = "M"
                label   = "Marchand"
                command = @("merchant", "exit")
                color   = "DarkYellow"
            }
        }
        return $list
    }

    static [string] FishingMenu() {
        $bf = [BigFish]::GetInstance()
        $capacity = $bf.fisher.net.getCapacity()
        $menu = @{
            title    = "~~ BIGFISH - menu de pêche ~~"
            subtitle = [BigFishMenu]::Location()
            color    = "DarkCyan"
            options  = @()
        }

        $optionKey = 1

        # peche classique
        [EquipmentRenderer]::Render('bigfish')

        $bag = [Bag]::GetInstance()
        $deepCapacity = $bf.fisher.net.getDeepCapacity()
        $options = @{
            key     = ($optionKey++).toString()
            label   = "Remplir le filet (capacité:$($capacity))"
            command = @("bigfish fish", "exit")
            color   = "Yellow"
        }
        $menu.options += $options

        # fonctions debloquees par items : active ou verrouillee
        $features = @(
            @{ flag = 'CanGoDeep'; label = "Pêcher en profondeur (capacité:$($deepCapacity))"; lock = "Pêche en profondeur"; command = @("bigfish deepfish", "exit"); color = "DarkYellow" }
            @{ flag = 'CanFishByType'; label = "Pêcher par type de poisson"; lock = "Pêche par type"; command = @("[BigFishMenu]::Go('type')", "exit"); color = "yellow" }
            @{ flag = 'CanScan'; label = "Scanner cet emplacement"; lock = "Scan"; command = @("bigfish scan", "exit"); color = "yellow" }
            @{ flag = 'CanDeepScan'; label = "Scanner en profondeur"; lock = "Scan en profondeur"; command = @("bigfish deepscan", "exit"); color = "Darkyellow" }
            @{ flag = 'CanHarpoon'; label = "Harponner un fichier"; lock = "Harpon"; command = @("bigfish harpoon", "exit"); color = "yellow" }
            @{ flag = 'CanFishWrecks'; label = "Pêcher les épaves"; lock = "Épaves"; command = @("bigfish wrecks", "exit"); color = "yellow" }
            @{ flag = 'CanDetectSchools'; label = "Détecter les bancs (doublons)"; lock = "Bancs"; command = @("bigfish schools", "exit"); color = "yellow" }
            @{ flag = 'CanFishAlgae'; label = "Ratisser les algues"; lock = "Algues"; command = @("bigfish algae", "exit"); color = "yellow" }
        )
        foreach ($feature in $features) {
            if ($bag.HasFlag($feature.flag)) {
                $options = @{
                    key     = ($optionKey++).toString()
                    label   = $feature.label
                    command = $feature.command
                    color   = $feature.color
                }
            }
            else {
                $options = [Merchant]::LockedOption($feature.flag, $feature.lock, ($optionKey++).toString())
            }
            $menu.options += $options
        }

        $menu.options += @{
            key     = "F"
            label   = "Consulter le Filet"
            command = @("bigfish net", "exit")
            color   = "Cyan"
        }
        $menu.options += @{
            key     = "X"
            label   = "Vider le filet"
            command = @("bigfish net empty", "exit")
            color   = "Gray"
        }
        $menu.options += @{
            key     = "N"
            label   = "Lever l'ancre (naviguer)"
            command = @("[BigFishMenu]::Go('sailing')", "exit")
            color   = "Blue"
        }
        foreach ($o in [BigFishMenu]::PortOptions()) { $menu.options += $o }
        $menu.options += @{key='?'; label='Aide'; command=@("[BigFishMenu]::ShowHelp()","exit"); color='Cyan'}
        $menu.options += [BigFishMenu]::QuitOption($true)
        return $menu | ConvertTo-Json -Depth 5
    }

    static [void] ShowHelp() {
        Write-Host ""
        Write-Host "~~ AIDE BIGFISH ~~" -ForegroundColor Cyan
        Write-Host "Principe : remplir le filet supprime les fichiers du dossier (corbeille) et les transforme en poissons."
        Write-Host "Lever l'ancre permet de changer de dossier. Les options verrouillees s'achetent chez le marchand."
        Write-Host "Vente et marchand ne sont possibles qu'a un port (setDock). Un dossier en chantier est refuse."
        $bf = [BigFish]::GetInstance()
        $bf.Renderer.RenderHelp($bf)
        Read-Host 'Entree pour continuer' | Out-Null
    }

    static [string] FishByTypeMenu() {
        $menu = @{
            title    = "~~ BIGFISH - Peche par type ~~"
            subtitle = [BigFishMenu]::Location()
            color    = "DarkBlue"
            options  = @()
        }

        $optionKey = 1

        [FishType]::fishSize.GetEnumerator() |
        Sort-Object { $_.Value } |
        ForEach-Object {
            $options = @{
                key     = ($optionKey++).toString()
                label   = "$($_.key)"
                command = @("bigfish fish $($_.key)", "[BigFishMenu]::Go('fishing')", "exit")
                color   = "$([FishType]::fishColor[$_.key])"
            }
            $menu.options += $options
        }

        $menu.options += @{
            key      = "*"
            label    = "Retour (autre touche)"
            catchAll = $true
            command  = @("[BigFishMenu]::Go('fishing')", "exit")
            color    = "DarkYellow"
        }
        return $menu | ConvertTo-Json -Depth 5
    }


    static [string] SailingMenu() {
        $path = (Get-Location).Path
        $isDock = [DockMap]::isDock($path)
        $menu = @{
            title    = "~~ BIGFISH - menu de Navigation ~~"
            subtitle = [BigFishMenu]::Location()
            color    = "Blue"
            options  = @()
        }
        if ([Bag]::GetInstance().HasFlag('CanShowMap')) {
            $menu.options += @{
                key     = "C"
                label   = "Afficher la carte"
                command = @("dock", "exit")
                color   = "DarkYellow"
            }
        }
        else {
            $menu.options += [Merchant]::LockedOption('CanShowMap', 'Afficher la carte', 'C')
        }

        $optionKey = 1
        $menu.options += @{
            key     = ".."
            label   = "Demi-tour (..)"
            command = @("Set-Location -LiteralPath '..'", "exit")
            color   = "Blue"
        }

        Get-ChildItem -Directory | ForEach-Object {
            $location = $_.FullName
            if ([DockMap]::isDock($location)) {
                $label = "$($_.Name) [PORT]"
                $color = "Green"
            }
            else {
                $label = $_.Name
                $color = "Blue"
            }
            $safe = $location.Replace("'", "''")
            $menu.options += @{
                key     = ($optionKey++).toString()
                label   = $label
                command = @("Set-Location -LiteralPath '$safe'", "exit")
                color   = $color
            }
        }

        if (-not $isDock) {
            if ([Bag]::GetInstance().HasFlag('CanSetDock')) {
                $menu.options += @{
                    key     = "S"
                    label   = "Poser un quai d'appoint"
                    command = @("setdock", "exit")
                    color   = "DarkGreen"
                }
            }
            else {
                $menu.options += [Merchant]::LockedOption('CanSetDock', "Poser un quai d'appoint", 'S')
            }
        }
        foreach ($o in [BigFishMenu]::PortOptions()) { $menu.options += $o }

        $menu.options += @{
            key      = "*"
            label    = "Poser l'ancre (Entrée) / nom de dossier"
            catchAll = $true
            command  = @("[BigFishMenu]::Go('anchor')", "exit")
            color    = "DarkYellow"
        }
        $menu.options += [BigFishMenu]::QuitOption()
        return $menu | ConvertTo-Json -Depth 5
    }
}

#############################
# Classes de gestion du jeu #
#############################
class FishWallet {
    [Wallet] $Wallet

    FishWallet() {
        $this.Wallet = [Wallet]::GetInstance()
    }

    [int] AddCatch([FishFile] $fish) {
        $amount = $fish.GetSaleValue()
        $this.Wallet.AddValue($amount)

        # Mettre à jour FishCount dans les métadonnées
        $currentCount = $this.Wallet.GetMetadata("FishCount")
        if ($null -eq $currentCount) { $currentCount = 0 }
        $this.Wallet.SetMetadata("FishCount", $currentCount + 1)
        return $amount
    }

    [int] GetFishCount() {
        $count = $this.Wallet.GetMetadata("FishCount")
        if ($null -eq $count) { return 0 }
        return $count
    }

    [long] GetValue() {
        return $this.Wallet.valeur
    }
}

class BigFish {
    [Fisher]       $Fisher
    [FishRenderer] $Renderer
    [FishWallet]   $wallet

    static [BigFish] GetInstance() {
        if ($null -eq $global:sailor_bigfish_instance ) {
            $global:sailor_bigfish_instance = [BigFish]::new()
        }
        return $global:sailor_bigfish_instance
    }

    BigFish() {
        $this.Fisher = [Fisher]::new()
        $this.Renderer = [FishRenderer]::new()
        $this.wallet = [FishWallet]::new()
        $this.Fisher.net.Restore()

    }

    # Garde 🔒 : true si l'effet est debloque, sinon message vers le marchand
    [bool] Require([string] $effectKey, [string] $label) {
        if ([Bag]::GetInstance().HasFlag($effectKey)) { return $true }
        $item = [Merchant]::FindByEffect($effectKey)
        if ($item) {
            Write-Host "  🔒 $label : $($item.name) chez le marchand ($($item.price)$([Wallet]::GetInstance().devise))" -ForegroundColor DarkGray
        }
        else {
            Write-Host "  🔒 $label : fonction verrouillee" -ForegroundColor DarkGray
        }
        return $false
    }

    [void] Harpoon() {
        if (-not $this.Require('CanHarpoon', 'Harpon')) { return }
        $this.Fisher.Harpoon() | Out-Null
        $this.Renderer.RenderNet($this)
    }
    [void] Wrecks() {
        if (-not $this.Require('CanFishWrecks', 'Epaves')) { return }
        $this.Fisher.FishWrecks() | Out-Null
        $this.Renderer.RenderNet($this)
    }
    [void] Schools() {
        if (-not $this.Require('CanDetectSchools', 'Bancs')) { return }
        $this.Fisher.DetectSchools() | Out-Null
        $this.Renderer.RenderNet($this)
    }
    [void] Algae() {
        if (-not $this.Require('CanFishAlgae', 'Algues')) { return }
        $this.Fisher.FishAlgae() | Out-Null
        $this.Renderer.RenderNet($this)
    }

    [void] Execute( $cmd) {
        switch ($cmd[0]) {
            "fish" { $this.Fish($cmd[1]) }
            "deepfish" { $this.DeepFish($cmd[1]) }
            "sell" { $this.Sell($cmd[1]) }
            "scan" { $this.Scan($cmd[1]) }
            "deepscan" { $this.DeepScan($cmd[1]) }
            "net" { $this.Net($cmd[1]) }
            "harpoon" { $this.Harpoon() }
            "wrecks" { $this.Wrecks() }
            "schools" { $this.Schools() }
            "algae" { $this.Algae() }
            "gear" { [EquipmentRenderer]::Render('bigfish'); Read-Host "[Entrée pour continuer]" }
            "help" { $this.Renderer.RenderHelp($this) }
            default {
                $this.Renderer.RenderHeader($this)
                [BigFishMenu]::Go('fishing')
                while ($global:sailor_bigfish_screen -ne 'quit') {
                    $screen = $global:sailor_bigfish_screen
                    $json = switch ($screen) {
                        'sailing' { [BigFishMenu]::SailingMenu() }
                        'type' { [BigFishMenu]::FishByTypeMenu() }
                        default { [BigFishMenu]::FishingMenu() }
                    }
                    $choice = [Menu]::New($json).Show()
                    if ($global:sailor_bigfish_screen -eq 'quit') {
                        # fixe par l'option Quitter du menu ; 'q' seul n'quitte plus
                        continue
                    }
                    elseif ($screen -eq 'sailing' -and $global:sailor_bigfish_screen -eq 'anchor') {
                        # catch-all de Navigation : nom/prefixe de dossier => on avance, sinon ancre
                        [BigFishMenu]::Go('sailing')
                        $dir = [BigFishMenu]::ResolveFolder([string]$choice)
                        if ($dir) {
                            Set-Location -LiteralPath $dir
                        }
                        else {
                            [BigFishMenu]::Go('fishing')
                        }
                    }
                }
                $global:sailor_bigfish_screen = $null
            }
        }
    }

    [void] Fish([string] $param) {
        $site = [Fleet]::IsSite((Get-Location).Path)
        if ($site) {
            Write-Host "Dossier en chantier (bateau $site)" -ForegroundColor Red
            return
        }
        if (-not $param) {
            $this.Fisher.Fish() | Out-Null
        }
        else {
            # arg peut être un nombre ou un type de poisson

            if ($param -match '^\d+$') {
                $this.Fisher.FishByCount([int]$param) | Out-Null
            }
            else {
                if (-not $this.Require('CanFishByType', 'Pêche par type')) { return }
                $this.Fisher.FishByType($param) | Out-Null
            }
        }
        $this.Renderer.RenderNet($this)
    }
    [void] DeepFish([string] $param) {
        $site = [Fleet]::IsSite((Get-Location).Path)
        if ($site) {
            Write-Host "Dossier en chantier (bateau $site)" -ForegroundColor Red
            return
        }
        if (-not $this.Require('CanGoDeep', 'Pêche en profondeur')) { return }
        # arg vide/numérique : pêche profonde ; sinon type de poisson
        if ([string]::IsNullOrWhiteSpace($param) -or $param -match '^\d+$') {
            $this.Fisher.DeepFish() | Out-Null
        }
        else {
            if (-not $this.Require('CanFishByType', 'Pêche par type')) { return }
            $this.Fisher.DeepFishByType($param) | Out-Null
        }
        $this.Renderer.RenderNet($this)
    }
    [void] Scan([string] $param) {
        if (-not $this.Require('CanScan', 'Scan')) { return }
        $this.Renderer.RenderScan($this.Fisher.Scan(), $this)
    }

    [void] DeepScan([string] $param) {
        if (-not $this.Require('CanDeepScan', 'Scan en profondeur')) { return }
        $this.Renderer.RenderScan($this.Fisher.DeepScan(), $this)
    }

    [void] Sell([string] $param) {
        $this.Renderer.RenderNet($this, $true, $param)
        $sold = @($this.Fisher.net.net)
        if ($param -and $param -ne "") {
            $sold = @($sold | Where-Object { $_.fishType.name -eq $param })
        }
        $total = 0
        $baseTotal = 0
        foreach ($f in $sold) {
            $total += $f.GetSaleValue()
            $baseTotal += $f.GetBaseSaleValue()
        }
        $devise = [Wallet]::GetInstance().devise
        if ($sold.Count -eq 0) {
            Write-Host "  Aucun poisson a vendre." -ForegroundColor DarkGray
            return
        }
        Write-Host " "
        Write-Host "  Vendre $($sold.Count) poissons pour $total$devise ? (O/n)" -ForegroundColor Yellow -NoNewline
        $confirm = Read-Host " "
        if ($sold.Count -gt 0 -and ($confirm -eq '' -or $confirm -match '^[oOyY]')) {
            $bonus = [Bag]::GetInstance().GetModifier('FishValueBonus')
            $released = [Bag]::GetInstance().HasFlag('CanRelease')
            if ($param -and $param -ne "") {
                $this.Fisher.SellByType($param, $this.wallet)
            }
            else {
                $this.Fisher.Sell($this.wallet)
            }
            if ($bonus -gt 0) {
                $this.Renderer.RenderSuccess("Appât doré : +$bonus % (+$($total - $baseTotal)$devise)")
            }
            if ($released) {
                $this.Renderer.RenderSuccess("Vivier : $($sold.Count) fichiers envoyés à la Corbeille")
            }
            else {
                $this.Renderer.RenderSuccess("Fichiers supprimes !")
            }
        }
        if ( $this.Fisher.net.net.count -gt 0) {
            Write-Host " "
            Write-Host "  Relacher les autres ? (o/N)" -ForegroundColor Yellow -NoNewline
            $confirm = Read-Host " "

            if ($confirm -match '^[oOyY]') {
                $this.Fisher.net.empty()
            }
        }
    }


    [void] Net([string] $param) {
        if ($param -eq "empty") {
            $this.fisher.net.empty()
        }
        $this.Renderer.RenderNet($this)
        
    }

}
