# Lecture seule du systeme de fichiers (metadonnees uniquement)
class FloorListing {
    [System.IO.FileInfo[]]      $Files = @()
    [System.IO.DirectoryInfo[]] $Dirs = @()
    [bool] $Readable = $true
}

class FloorScanner {

    static [bool] Visible([System.IO.FileSystemInfo] $entry, [bool] $showHidden) {
        try {
            $a = $entry.Attributes
            # jonctions et liens symboliques : jamais
            if ($a -band [System.IO.FileAttributes]::ReparsePoint) { return $false }
            if (-not $showHidden -and ($a -band ([System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System))) { return $false }
            return $true
        } catch { return $false }
    }

    # Fichiers et sous-dossiers, tries par nom (ordinal, insensible a la casse)
    static [FloorListing] Scan([string] $path, [bool] $showHidden) {
        $listing = [FloorListing]::new()
        try {
            $dir = [System.IO.DirectoryInfo]::new($path)
            $files = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
            foreach ($f in $dir.EnumerateFiles()) {
                if ([FloorScanner]::Visible($f, $showHidden)) { $files.Add($f) }
            }
            $dirs = [System.Collections.Generic.List[System.IO.DirectoryInfo]]::new()
            foreach ($d in $dir.EnumerateDirectories()) {
                if ([FloorScanner]::Visible($d, $showHidden)) { $dirs.Add($d) }
            }
            $listing.Files = [FloorScanner]::SortByName($files.ToArray())
            $listing.Dirs = [FloorScanner]::SortByName($dirs.ToArray())
        } catch {
            $listing.Readable = $false
        }
        return $listing
    }

    static [object[]] SortByName([object[]] $entries) {
        if ($entries.Count -lt 2) { return $entries }
        $names = [string[]]@(foreach ($e in $entries) { $e.Name })
        [Array]::Sort($names, $entries, [System.StringComparer]::OrdinalIgnoreCase)
        return $entries
    }

    # Nombre d'entrees (plafonne) ; -1 si le dossier est illisible (porte verrouillee)
    static [int] CountEntries([string] $path, [int] $cap) {
        try {
            $n = 0
            foreach ($e in [System.IO.Directory]::EnumerateFileSystemEntries($path)) {
                $n++
                if ($n -ge $cap) { break }
            }
            return $n
        } catch {
            return -1
        }
    }

    static [bool] IsReadable([string] $path) {
        return ([FloorScanner]::CountEntries($path, 1) -ge 0)
    }

    # $size fichiers au plus parmi ceux qui ne sont pas encore generes
    static [System.IO.FileInfo[]] NextPage([System.IO.FileInfo[]] $files, [string[]] $generated, [int] $size) {
        $done = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($n in $generated) { $done.Add($n) | Out-Null }
        $page = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
        foreach ($f in $files) {
            if ($page.Count -ge $size) { break }
            if (-not $done.Contains($f.Name)) { $page.Add($f) }
        }
        return $page.ToArray()
    }

    # Nom du plus gros fichier du listing complet (premier en cas d'egalite)
    static [string] Biggest([System.IO.FileInfo[]] $files) {
        $best = $null
        $size = -1L
        foreach ($f in $files) {
            try {
                if ($f.Length -gt $size) { $best = $f.Name; $size = $f.Length }
            } catch {}
        }
        return $best
    }
}
