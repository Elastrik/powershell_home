class MenuItem {
    [string] $Key
    [string] $Label
    [string[]] $Command
    [string] $Submenu
    [string] $Color
    [bool]   $CatchAll   # option selectionnee si aucune autre Key ne correspond (defaut $false)
    [bool]   $Input      # mode select : saisie sur la ligne, renvoie <Key><saisie> (defaut $false)
    [object[]] $Segments # facultatif : liste de @{ Text; Color } ; Label = concatenation des textes

    MenuItem([PSCustomObject] $data) {
        $this.Key = $data.key
        $this.Label = $data.label
        $this.Command = if ($data.command) { $data.command } else { "" }
        $this.Submenu = if ($data.submenu) { $data.submenu } else { "" }
        $this.Color = if ($data.color) { $data.color } else { "White" }
        # Actif uniquement si catchAll vaut explicitement true (bool ou "true") ; absent => $false
        $this.CatchAll = ($null -ne $data.catchAll) -and ($data.catchAll -eq $true)
        $this.Input = ($null -ne $data.input) -and ($data.input -eq $true)
        # Segments colores : un segment sans couleur prend la couleur de l'option
        $this.Segments = @()
        if ($data.segments) {
            $this.Segments = @($data.segments | ForEach-Object {
                @{ Text = [string]$_.text; Color = $(if ($_.color) { [string]$_.color } else { $this.Color }) }
            })
            $this.Label = -join ($this.Segments | ForEach-Object { $_.Text })
        }
    }
}

# Ligne de contenu de la zone body : chaîne, { text, color } ou { segments: [ { text, color } ] }
class MenuLine {
    [object[]] $Segments   # liste de @{ Text; Color } ; couleur absente : White

    MenuLine([object] $data) {
        if ($data -isnot [System.Management.Automation.PSCustomObject] -and $data -isnot [System.Collections.IDictionary]) {
            $this.Segments = @([MenuLine]::Segment($data, $null))
        }
        elseif ($null -ne $data.segments) {
            $this.Segments = @($data.segments | ForEach-Object { [MenuLine]::Segment($_.text, $_.color) })
        }
        else {
            $this.Segments = @([MenuLine]::Segment($data.text, $data.color))
        }
    }

    hidden static [hashtable] Segment([object] $text, [object] $color) {
        return @{ Text = [string]$text; Color = $(if ($color) { [string]$color } else { "White" }) }
    }

    [string] Text() {
        return -join ($this.Segments | ForEach-Object { $_.Text })
    }
}

class Menu {
    [string]      $Title
    [string]      $Subtitle
    [string]      $Header
    [MenuItem[]]  $Options
    [scriptblock] $HeaderBlock   # bloc de code à exécuter avant le rendu
    [string]      $Color
    [string]      $Mode          # 'text' (saisie) ou 'select' (flèches)
    [MenuLine[]]  $Body          # lignes de contenu affichées entre sous-titre et options (vide si absent)

    # État du dernier rendu (calculé par Render, utilisé par FormatOption et le redessin)
    hidden [int]    $Width        # largeur intérieure du cadre
    hidden [string] $FrameColor
    hidden [bool]   $Selecting    # navigation au clavier active pour ce rendu
    hidden [int]    $WindowWidth
    hidden [bool]   $Scrolling    # liste plus haute que la zone d'options
    hidden [int]    $Visible      # nombre d'options affichées
    hidden [int]    $Top          # première option affichée
    hidden [int]    $Cursor       # option surlignée (-1 : aucune)
    hidden [string] $Buffer       # saisie tampon de navigation
    hidden [bool]   $Editing      # saisie sur la ligne en cours
    hidden [string] $Typed        # texte de la saisie sur la ligne
    hidden [System.Collections.Generic.List[object[]]] $BodyRows   # lignes physiques du body (segments)
    hidden [bool]   $BodyScrolling   # body plus haut que sa zone
    hidden [int]    $BodyVisible     # nombre de lignes du body affichées
    hidden [int]    $BodyTop         # première ligne du body affichée


    Menu([string] $input_data) {
        $this.Load($input_data)
    }

    Menu([string] $input_data, [scriptblock] $block) {
        $this.Load($input_data)
        $this.HeaderBlock = $block
    }

    # Lecture commune aux constructeurs : chaîne JSON, chemin absolu ou relatif
    hidden [void] Load([string] $input_data) {
        $resolvedInput = $input_data
        $data = $null

        # Teste d'abord si ça ressemble à du JSON
        if ($input_data.TrimStart().StartsWith("{")) {
            try {
                $data = $input_data | ConvertFrom-Json
            }
            catch {
                throw "JSON invalide : $_"
            }
        }
        else {
            # C'est un chemin de fichier
            if (-not [System.IO.Path]::IsPathRooted($input_data)) {
                $resolvedInput = Join-Path $global:powershell_folder $input_data
            }

            if (Test-Path $resolvedInput -PathType Leaf) {
                $data = Get-Content $resolvedInput | ConvertFrom-Json
            }
            else {
                throw "Fichier introuvable : $resolvedInput"
            }
        }

        $this.Title = $data.title
        $this.Subtitle = $data.subtitle
        $this.Header = $data.header
        $this.Options = $data.options | ForEach-Object { [MenuItem]::new($_) }
        $this.HeaderBlock = $null
        $this.Color = $data.color
        $this.Body = @()
        if ($null -ne $data.body) {
            $this.Body = @(foreach ($item in $data.body) { [MenuLine]::new($item) })
        }

        $requested = if ($null -ne $data.mode) { $data.mode } else { $global:menu_mode }
        $this.Mode = if ($requested -eq "select") { "select" } else { "text" }
    }


    [void] SetHeader([scriptblock] $block) {
        $this.HeaderBlock = $block
    }


    # Écrit des éléments au format body hors cadre : mêmes couleurs, sans découpage ni attente
    static [void] WriteBody([object[]] $lines) {
        foreach ($item in $lines) {
            foreach ($segment in [MenuLine]::new($item).Segments) {
                # couleur inconnue : aucune, comme dans le cadre
                $style = @{}
                if ($null -ne ($segment.Color -as [System.ConsoleColor])) { $style.ForegroundColor = $segment.Color }
                Write-Host $segment.Text @style -NoNewline
            }
            Write-Host ""
        }
    }

    static [string] ResolvePath([string]$path) {
        if ($path -like "*:*") {
            # Chemin absolu (ex: C:\...)
            return $path
        }
        return Join-Path $global:PSConfigRoot $path
    }

    # Tronque avec « … » un texte plus long que $max
    hidden static [string] Fit([string] $text, [int] $max) {
        if ($max -le 0) { return "" }
        if ($text.Length -le $max) { return $text }
        return $text.Substring(0, $max - 1) + "…"
    }

    # Fin d'un texte, limitée à $max caractères (défilement horizontal des saisies)
    hidden static [string] Tail([string] $text, [int] $max) {
        if ($max -le 0) { return "" }
        if ($text.Length -le $max) { return $text }
        return $text.Substring($text.Length - $max)
    }

    # Séquence ANSI d'une couleur console ; couleur inconnue : aucune
    hidden static [string] Ansi([string] $color) {
        $consoleColor = $color -as [System.ConsoleColor]
        if ($null -eq $consoleColor) { return "" }
        return $global:PSStyle.Foreground.FromConsoleColor($consoleColor)
    }

    # Largeur du terminal ; 80 si elle n'est pas lisible (sortie redirigée)
    hidden static [int] TerminalWidth() {
        try {
            $columns = [Console]::WindowWidth
            if ($columns -gt 0) { return $columns }
        }
        catch { }
        return 80
    }

    hidden [bool] UseKeys() {
        return $this.Mode -eq "select" -and -not [Console]::IsInputRedirected -and $this.KeyedIndexes().Count -gt 0
    }

    # Positions des options sélectionnables (avec Key)
    hidden [int[]] KeyedIndexes() {
        $indexes = @(for ($i = 0; $i -lt $this.Options.Count; $i++) {
            if (-not [string]::IsNullOrEmpty($this.Options[$i].Key)) { $i }
        })
        return $indexes
    }

    [void] Render() {
        # exécute le header custom si défini
        if ($null -ne $this.HeaderBlock) {
            & $this.HeaderBlock
        }

        $boxWidth = 50
        $this.Options | ForEach-Object {
            $optionLength = $_.Label.Length + 4
            if ($optionLength -gt $boxWidth) {
                $boxWidth = $optionLength
            }
        }
        $boxWidth += 4
        $boxWidth = [math]::Max($boxWidth, [math]::Max($this.Title.Length + 4, $this.Subtitle.Length + 4))
        # Garantit que la ligne "  Key.  Label" tient dans le cadre pour des Key longues
        # (sans effet pour les Key d'1 ou 2 caracteres : largeur historique inchangee)
        foreach ($option in $this.Options) {
            $boxWidth = [math]::Max($boxWidth, $option.Key.Length + $option.Label.Length + 6)
        }
        # Le body élargit le cadre jusqu'à sa plus longue ligne, sans dépasser le terminal
        if ($this.Body.Count -gt 0) {
            $bodyWidth = 0
            foreach ($bodyLine in $this.Body) {
                $bodyWidth = [math]::Max($bodyWidth, $bodyLine.Text().Length + 1)
            }
            $boxWidth = [math]::Max($boxWidth, [math]::Min($bodyWidth, [Menu]::TerminalWidth() - 3))
        }

        $barLength = 80
        $this.Selecting = $this.UseKeys()
        if ($this.Selecting) {
            # Aucune ligne ne doit passer à la ligne : cadre borné au terminal moins 1
            $this.WindowWidth = [Console]::WindowWidth
            $boxWidth = [math]::Max(8, [math]::Min($boxWidth, $this.WindowWidth - 3))
            $barLength = [math]::Max(1, [math]::Min($barLength, $this.WindowWidth - 1))
        }
        $this.Width = $boxWidth
        $this.FrameColor = if ($this.Color) { $this.Color } else { "Blue" }
        $this.WrapBody()
        $this.ResetSelection()

        $bar = "_" * $barLength
        write-host $bar -ForegroundColor DarkGray

        $line = "═" * $this.Width

        Write-Host "╔$line╗" -ForegroundColor $this.FrameColor

        Write-Host "║ " -ForegroundColor $this.FrameColor -NoNewline
        write-host "$([Menu]::Fit($this.Title, $this.Width - 1).PadRight($this.Width - 1))" -ForegroundColor Cyan -NoNewline
        write-host "║" -ForegroundColor $this.FrameColor

        Write-Host "║ " -ForegroundColor $this.FrameColor -NoNewline
        Write-Host "$([Menu]::Fit($this.Subtitle, $this.Width - 1).PadRight($this.Width - 1))" -ForegroundColor white -NoNewline
        Write-Host "║" -ForegroundColor $this.FrameColor
        Write-Host "╠$line╣" -ForegroundColor $this.FrameColor
        if ($this.BodyRows.Count -gt 0) {
            foreach ($bodyLine in $this.BodyLines()) {
                Write-Host $bodyLine
            }
            Write-Host "╠$line╣" -ForegroundColor $this.FrameColor
        }
        foreach ($optionLine in $this.ZoneLines()) {
            Write-Host $optionLine
        }
        Write-Host "╚$line╝" -ForegroundColor $this.FrameColor
        Write-Host ""

        if ($this.Selecting) {
            Write-Host $this.InputLine()
            # Sans retour à la ligne : le menu complet tient dans la hauteur du terminal
            Write-Host $this.HintLine() -NoNewline
        }
    }

    # Curseur sur la première option sélectionnable, tampon vide, zone d'options dimensionnée
    hidden [void] ResetSelection() {
        $this.Buffer = ""
        $this.Typed = ""
        $this.Editing = $false
        $this.Top = 0
        $this.Cursor = -1
        $this.Scrolling = $false
        $this.Visible = $this.Options.Count
        $this.BodyTop = 0
        $this.BodyScrolling = $false
        $this.BodyVisible = $this.BodyRows.Count
        if (-not $this.Selecting) { return }

        $this.Cursor = $this.KeyedIndexes()[0]
        $hasBody = $this.BodyRows.Count -gt 0
        if ($hasBody) {
            # Lignes fixes : trait, ╔, titre, sous-titre, ╠ (×2), ╚, ligne vide, saisie, rappel = 10 ;
            # au moins 3 lignes laissées au body
            $zoneHeight = [math]::Min($this.Options.Count, [math]::Max(3, [Console]::WindowHeight - 10 - 3))
        }
        else {
            # Lignes fixes : trait, ╔, titre, sous-titre, ╠, ╚, ligne vide, saisie, rappel
            $zoneHeight = [math]::Max(3, [Console]::WindowHeight - 9)
        }
        if ($this.Options.Count -gt $zoneHeight) {
            $this.Scrolling = $true
            $this.Visible = $zoneHeight - 2   # lignes ▲ et ▼
        }
        if ($hasBody) {
            $bodyHeight = [math]::Max(3, [Console]::WindowHeight - 10 - $zoneHeight)
            if ($this.BodyRows.Count -gt $bodyHeight) {
                $this.BodyScrolling = $true
                $this.BodyVisible = $bodyHeight - 2   # lignes ▲ et ▼
            }
        }
        $this.FollowCursor()
    }

    # Lignes de la zone d'options (▲ ▼ comprises)
    hidden [string[]] ZoneLines() {
        $lines = [System.Collections.Generic.List[string]]::new()
        if ($this.Scrolling) {
            $lines.Add($this.FormatMore("▲", $this.Top))
        }
        for ($i = $this.Top; $i -lt $this.Top + $this.Visible; $i++) {
            $lines.Add($this.FormatOption($this.Options[$i], $i -eq $this.Cursor))
        }
        if ($this.Scrolling) {
            $lines.Add($this.FormatMore("▼", $this.Options.Count - $this.Top - $this.Visible))
        }
        return $lines.ToArray()
    }

    # Lignes de la zone body (▲ ▼ comprises)
    hidden [string[]] BodyLines() {
        $lines = [System.Collections.Generic.List[string]]::new()
        if ($this.BodyScrolling) {
            $lines.Add($this.FormatMore("▲", $this.BodyTop))
        }
        for ($i = $this.BodyTop; $i -lt $this.BodyTop + $this.BodyVisible; $i++) {
            $lines.Add($this.FrameRow($this.BodyRows[$i], "White", ""))
        }
        if ($this.BodyScrolling) {
            $lines.Add($this.FormatMore("▼", $this.BodyRows.Count - $this.BodyTop - $this.BodyVisible))
        }
        return $lines.ToArray()
    }

    # Découpe le body en lignes physiques de Width-1 colonnes : coupure sur un espace si possible,
    # couleurs conservées ; lignes de suite en retrait de la longueur du 1er segment (si 2 segments ou plus)
    hidden [void] WrapBody() {
        $this.BodyRows = [System.Collections.Generic.List[object[]]]::new()
        $room = $this.Width - 1
        foreach ($bodyLine in $this.Body) {
            $segments = @($bodyLine.Segments)
            $text = $bodyLine.Text()
            $colors = [string[]]::new($text.Length)
            $at = 0
            foreach ($segment in $segments) {
                for ($k = 0; $k -lt $segment.Text.Length; $k++) {
                    $colors[$at] = $segment.Color
                    $at++
                }
            }
            $indent = if ($segments.Count -ge 2) { $segments[0].Text.Length } else { 0 }
            # Retrait plus large que la moitié du cadre : la suite n'aurait presque plus de place
            if ($indent -gt [math]::Floor($room / 2)) { $indent = 0 }

            $pos = 0
            $first = $true
            do {
                $lead = if ($first) { 0 } else { $indent }
                $capacity = $room - $lead
                $end = $text.Length
                $next = $end
                if ($text.Length - $pos -gt $capacity) {
                    $end = $pos + $capacity
                    $next = $end
                    # Dernier espace coupable : au-delà du retrait sur la 1re ligne, au-delà du début ensuite
                    $floor = if ($first) { [math]::Max($pos, $indent) } else { $pos }
                    $space = $text.LastIndexOf(' ', $pos + $capacity, $capacity + 1)
                    if ($space -gt $floor) {
                        $end = $space
                        $next = $space
                        while ($next -lt $text.Length -and $text[$next] -eq ' ') { $next++ }
                    }
                }

                $row = [System.Collections.Generic.List[object]]::new()
                if ($lead -gt 0) { $row.Add(@{ Text = ' ' * $lead; Color = "White" }) }
                $k = $pos
                while ($k -lt $end) {
                    $runColor = $colors[$k]
                    $start = $k
                    while ($k -lt $end -and $colors[$k] -eq $runColor) { $k++ }
                    $row.Add(@{ Text = $text.Substring($start, $k - $start); Color = $runColor })
                }
                $this.BodyRows.Add($row.ToArray())
                $pos = $next
                $first = $false
            } while ($pos -lt $text.Length)
        }
    }

    hidden [string] FormatMore([string] $arrow, [int] $count) {
        $reset = $global:PSStyle.Reset
        $frame = [Menu]::Ansi($this.FrameColor)
        $text = if ($count -gt 0) { "  $arrow $count autres" } else { "" }
        $room = $this.Width - 1
        $text = [Menu]::Fit($text, $room).PadRight($room)
        return "$frame║ $reset$([Menu]::Ansi('DarkGray'))$text$reset$frame║$reset"
    }

    # Ligne complète d'une option, cadre compris
    hidden [string] FormatOption([MenuItem] $option, [bool] $highlighted) {
        $room = $this.Width - 1
        $parts = [System.Collections.Generic.List[object]]::new()
        # Sans Key : retrait de la largeur de « K.  » d'une Key d'un caractère
        $prefix = if ([string]::IsNullOrEmpty($option.Key)) { ' ' * 6 } else { "  $($option.Key).  " }

        if ($highlighted -and $this.Editing) {
            # Réserve 10 colonnes à la saisie ; au-delà, seule sa fin est affichée
            $prompt = "  $([Menu]::Fit($option.Label, [math]::Max(1, $room - 15))) : "
            $shown = [Menu]::Tail($this.Typed, $room - $prompt.Length - 1)
            $parts.Add(@{ Text = "$prompt${shown}_"; Color = $option.Color })
        }
        elseif ($option.Segments.Count -gt 0) {
            $parts.Add(@{ Text = $prefix; Color = $option.Color })
            $parts.AddRange($option.Segments)
        }
        else {
            $parts.Add(@{ Text = "$prefix$($option.Label)"; Color = $option.Color })
        }

        $style = if ($highlighted) { $global:PSStyle.Reverse } else { "" }
        return $this.FrameRow($parts.ToArray(), $option.Color, $style)
    }

    # Ligne de cadre « ║ … ║ » : segments colorés (style ANSI en tête de chacun),
    # tronqués avec « … » ou bourrés jusqu'à Width-1 dans la couleur $fillColor
    hidden [string] FrameRow([object[]] $parts, [string] $fillColor, [string] $style) {
        $room = $this.Width - 1
        $reset = $global:PSStyle.Reset
        $frame = [Menu]::Ansi($this.FrameColor)

        $total = 0
        foreach ($part in $parts) { $total += $part.Text.Length }
        $truncated = $total -gt $room
        $limit = if ($truncated) { $room - 1 } else { $room }

        $line = "$frame║ $reset"
        $used = 0
        $lastColor = $fillColor
        foreach ($part in $parts) {
            if ($used -ge $limit) { break }
            $text = $part.Text
            if ($used + $text.Length -gt $limit) { $text = $text.Substring(0, $limit - $used) }
            $lastColor = $part.Color
            $line += "$style$([Menu]::Ansi($lastColor))$text$reset"
            $used += $text.Length
        }
        if ($truncated) {
            $line += "$style$([Menu]::Ansi($lastColor))…$reset"
            $used++
        }
        if ($used -lt $room) {
            $line += "$style$([Menu]::Ansi($fillColor))$(' ' * ($room - $used))$reset"
        }
        return "$line$frame║$reset"
    }

    hidden [string] InputLine() {
        $text = [Menu]::Tail($this.Buffer, $this.WindowWidth - 3)
        return "$([Menu]::Ansi('Yellow'))❯$($global:PSStyle.Reset) $text"
    }

    hidden [string] HintLine() {
        $hint = if ($this.Editing) {
            "Entrée valider · Échap annuler"
        }
        else {
            "↑↓ naviguer · Entrée valider · Échap retour"
        }
        if (-not $this.Editing) {
            if ($this.BodyScrolling) { $hint += " · PgPréc/PgSuiv contenu" }
            elseif ($this.Scrolling) { $hint += " · PgPréc/PgSuiv page" }
        }
        return "$([Menu]::Ansi('DarkGray'))$([Menu]::Fit($hint, $this.WindowWidth - 1))$($global:PSStyle.Reset)"
    }

    # Redessine (le body si $withBody), la zone d'options, la saisie et le rappel ;
    # curseur supposé sur la ligne de rappel
    hidden [void] Redraw([bool] $withBody) {
        $lines = $this.ZoneLines()
        if ($withBody) {
            $bodyLines = $this.BodyLines()
            # Remonte au-delà de la saisie, de la ligne vide, de ╚╝, de la zone d'options, du ╠╣ et du body
            [Console]::Write("`r`e[$($lines.Count + 4 + $bodyLines.Count)F")
            foreach ($bodyLine in $bodyLines) {
                [Console]::Write("`e[2K")
                Write-Host $bodyLine
            }
            [Console]::Write("`e[1E")   # ╠╣ entre body et options inchangé
        }
        else {
            # Remonte au-delà de la saisie, de la ligne vide, de ╚╝ et de la zone d'options
            [Console]::Write("`r`e[$($lines.Count + 3)F")
        }
        foreach ($optionLine in $lines) {
            [Console]::Write("`e[2K")
            Write-Host $optionLine
        }
        [Console]::Write("`e[2E")   # ╚╝ et ligne vide inchangées
        [Console]::Write("`e[2K")
        Write-Host $this.InputLine()
        [Console]::Write("`e[2K")
        Write-Host $this.HintLine() -NoNewline
    }

    # La fenêtre suit le curseur ; aux extrémités, montre aussi les lignes sans Key voisines
    hidden [void] FollowCursor() {
        if (-not $this.Scrolling) { return }
        $keyed = $this.KeyedIndexes()
        if ($this.Cursor -eq $keyed[0]) {
            $this.Top = [math]::Max(0, $this.Cursor - $this.Visible + 1)
        }
        elseif ($this.Cursor -eq $keyed[-1]) {
            $this.Top = [math]::Min($this.Options.Count - $this.Visible, $this.Cursor)
        }
        elseif ($this.Cursor -lt $this.Top) {
            $this.Top = $this.Cursor
        }
        elseif ($this.Cursor -ge $this.Top + $this.Visible) {
            $this.Top = $this.Cursor - $this.Visible + 1
        }
    }

    # Avance d'au plus |$step| lignes, sur une option sélectionnable, sans bouclage
    hidden [void] MoveCursor([int] $step) {
        $ahead = @($this.KeyedIndexes() | Where-Object { ($_ - $this.Cursor) * $step -gt 0 })
        if ($ahead.Count -eq 0) { return }
        if ($step -lt 0) { [array]::Reverse($ahead) }   # de la plus proche à la plus éloignée
        $within = @($ahead | Where-Object { [math]::Abs($_ - $this.Cursor) -le [math]::Abs($step) })
        $this.Cursor = if ($within.Count -gt 0) { $within[-1] } else { $ahead[0] }
    }

    # Place le curseur sur la première Key commençant par le tampon
    hidden [void] SeekBuffer() {
        if ($this.Buffer.Length -eq 0) { return }
        foreach ($i in $this.KeyedIndexes()) {
            if ($this.Options[$i].Key.StartsWith($this.Buffer, [System.StringComparison]::OrdinalIgnoreCase)) {
                $this.Cursor = $i
                return
            }
        }
    }

    hidden [System.ConsoleKeyInfo] ReadKey() {
        return [Console]::ReadKey($true)
    }

    # Choix de l'utilisateur ; $null = annulation (Échap/Ctrl+C sans option catchAll)
    hidden [object] ReadChoice() {
        if (-not $this.Selecting) {
            write-Host "Votre choix" -ForegroundColor Yellow -NoNewline
            return [string](Read-Host " ")
        }

        $treatControlC = [Console]::TreatControlCAsInput
        try {
            [Console]::TreatControlCAsInput = $true
            [Console]::CursorVisible = $false

            while ($true) {
                $press = $this.ReadKey()
                $ctrl = $press.Modifiers.HasFlag([System.ConsoleModifiers]::Control)
                $alt = $press.Modifiers.HasFlag([System.ConsoleModifiers]::Alt)
                $cancel = $press.Key -eq [System.ConsoleKey]::Escape -or ($ctrl -and $press.Key -eq [System.ConsoleKey]::C)
                # AltGr (Ctrl+Alt) produit des caractères ordinaires (@, #, \ en AZERTY)
                $printable = $ctrl -eq $alt -and $press.KeyChar -ne [char]0 -and -not [char]::IsControl($press.KeyChar)

                if ($this.Editing) {
                    if ($cancel) {
                        $this.Editing = $false
                        $this.Typed = ""
                    }
                    elseif ($printable) {
                        $this.Typed += $press.KeyChar
                    }
                    elseif ($ctrl -or $alt) {
                        continue
                    }
                    elseif ($press.Key -eq [System.ConsoleKey]::Enter) {
                        return $this.Options[$this.Cursor].Key + $this.Typed
                    }
                    elseif ($press.Key -eq [System.ConsoleKey]::Backspace -and $this.Typed.Length -gt 0) {
                        $this.Typed = $this.Typed.Substring(0, $this.Typed.Length - 1)
                    }
                    else {
                        continue
                    }
                }
                elseif ($cancel) {
                    $catchAllOption = $this.Options | Where-Object { $_.CatchAll } | Select-Object -First 1
                    if ($null -ne $catchAllOption) { return $catchAllOption.Key }
                    return $null
                }
                elseif ($printable) {
                    $this.Buffer += $press.KeyChar
                    $this.SeekBuffer()
                }
                elseif ($ctrl -or $alt) {
                    continue
                }
                elseif ($press.Key -eq [System.ConsoleKey]::Enter) {
                    if ($this.Buffer.Length -gt 0) {
                        $match = $this.KeyedIndexes() | Where-Object { $this.Options[$_].Key -eq $this.Buffer } | Select-Object -First 1
                        if ($null -eq $match) { return $this.Buffer }
                        $this.Cursor = $match
                    }
                    if (-not $this.Options[$this.Cursor].Input) { return $this.Options[$this.Cursor].Key }
                    $this.Editing = $true
                    $this.Buffer = ""
                }
                elseif ($press.Key -eq [System.ConsoleKey]::Backspace) {
                    if ($this.Buffer.Length -eq 0) { continue }
                    $this.Buffer = $this.Buffer.Substring(0, $this.Buffer.Length - 1)
                    $this.SeekBuffer()
                }
                elseif ($this.BodyScrolling -and ($press.Key -eq [System.ConsoleKey]::PageUp -or $press.Key -eq [System.ConsoleKey]::PageDown)) {
                    # Body plus haut que sa zone : PgPréc/PgSuiv le font défiler d'une page, bornées
                    $step = if ($press.Key -eq [System.ConsoleKey]::PageUp) { -$this.BodyVisible } else { $this.BodyVisible }
                    $bodyStart = [math]::Max(0, [math]::Min($this.BodyRows.Count - $this.BodyVisible, $this.BodyTop + $step))
                    if ($bodyStart -eq $this.BodyTop) { continue }
                    $this.BodyTop = $bodyStart
                    $this.Redraw($true)
                    continue
                }
                else {
                    $keyed = $this.KeyedIndexes()
                    if ($press.Key -eq [System.ConsoleKey]::UpArrow) { $this.MoveCursor(-1) }
                    elseif ($press.Key -eq [System.ConsoleKey]::DownArrow) { $this.MoveCursor(1) }
                    elseif ($press.Key -eq [System.ConsoleKey]::PageUp) { $this.MoveCursor(-$this.Visible) }
                    elseif ($press.Key -eq [System.ConsoleKey]::PageDown) { $this.MoveCursor($this.Visible) }
                    elseif ($press.Key -eq [System.ConsoleKey]::Home) { $this.Cursor = $keyed[0] }
                    elseif ($press.Key -eq [System.ConsoleKey]::End) { $this.Cursor = $keyed[-1] }
                    else { continue }
                    $this.Buffer = ""
                }

                $this.FollowCursor()
                $this.Redraw($false)
            }
        }
        finally {
            [Console]::TreatControlCAsInput = $treatControlC
            [Console]::CursorVisible = $true
            Write-Host ""   # quitte la ligne de rappel
        }
        return $null
    }

    [String] Show() {
        $stop = $false
        $choice = ""
        while ($true -and -not $stop) {

            $this.Render()
            $choice = $this.ReadChoice()
            if ($null -eq $choice) { return "" }

            $bar = "_" * 80
            if ($this.Selecting) { $bar = "_" * [math]::Max(1, [math]::Min(80, $this.WindowWidth - 1)) }
            write-host $bar -ForegroundColor DarkGray

            # Les options sans clé (ex. affichage seul) ne sont jamais sélectionnables
            $selected = $this.Options | Where-Object { -not [string]::IsNullOrEmpty($_.Key) -and $_.Key -eq $choice } | Select-Object -First 1

            if ($null -eq $selected) {
                # Option catch-all (premiere declaree gagne) ; sinon comportement historique
                $catchAllOption = $this.Options | Where-Object { $_.CatchAll } | Select-Object -First 1
                if ($null -ne $catchAllOption) {
                    $selected = $catchAllOption
                }
                else {
                    Write-Host "  Choix invalide" -ForegroundColor Red
                    Start-Sleep 1
                    continue
                }
            }

            if (-not [string]::IsNullOrEmpty($selected.Submenu)) {
                $sub = [Menu]::new($selected.Submenu)
                $sub.Show()
                return $choice
            }


            $shouldExit = $false

            $selected.Command | ForEach-Object {
                $cmd = $_
                if ([string]::IsNullOrWhiteSpace($cmd)) { return }

                if ($cmd -eq "exit" -or $cmd -eq "back") {
                    $shouldExit = $true
                    return $choice   # quitte le ForEach
                }

                $cmdReturn = Invoke-Expression $cmd
                if ($cmdReturn -eq "Q" -or $cmdReturn -eq "q") {
                    $shouldExit = $true
                    return $choice   # quitte le ForEach
                }
            }

            if ($shouldExit) {
                return $choice
            }

        }

        return $choice

    }
}
