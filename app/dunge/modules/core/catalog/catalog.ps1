# Catalogues JSON de seed/, charges une fois au premier usage ; la base ne stocke que les cles
class DungeCatalog {
    [hashtable] $Monsters
    [hashtable] $Items      # key -> item
    [object[]]  $ItemList
    [hashtable] $Loot       # poids de rarete, salle au tresor
    [object[]]  $Events
    [System.Collections.IDictionary] $ClassData   # key -> aptitude, dans l'ordre du fichier

    static [DungeCatalog] GetInstance() {
        if ($null -eq $global:dunge_catalog) {
            $global:dunge_catalog = [DungeCatalog]::new()
        }
        return $global:dunge_catalog
    }

    DungeCatalog() {
        $this.Monsters = [DungeCatalog]::Read($global:dunge_monsters_catalog)
        $data = [DungeCatalog]::Read($global:dunge_items_catalog)
        $this.ItemList = @($data['items'])
        $this.Items = @{}
        foreach ($i in $this.ItemList) { $this.Items[[string]$i['key']] = $i }
        $this.Loot = $data['loot']
        $this.Events = @(([DungeCatalog]::Read($global:dunge_events_catalog))['events'])
        $this.ClassData = ([DungeCatalog]::Read($global:dunge_classes_catalog))['classes']
    }

    [string[]] Classes() {
        return @($this.ClassData.Keys)
    }

    # $null si la cle est vide ou inconnue
    [hashtable] Class([string] $key) {
        if (-not $key) { return $null }
        return $this.ClassData[$key]
    }

    static [hashtable] Read([string] $path) {
        return (ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($path)) -AsHashtable)
    }

    [hashtable] Item([string] $key) {
        return $this.Items[$key]
    }

    [hashtable] EventByKey([string] $key) {
        return ($this.Events | Where-Object { $_['key'] -eq $key } | Select-Object -First 1)
    }

    [hashtable] Intent([string] $key) {
        return $this.Monsters['intents'][$key]
    }

    # Type d'un monstre (types, guardian, boss)
    [hashtable] Type([string] $key) {
        if ($key -eq 'guardian' -or $key -eq 'boss') { return $this.Monsters[$key] }
        foreach ($t in $this.Monsters['types']) {
            if ($t['key'] -eq $key) { return $t }
        }
        return $this.Type([string]$this.Monsters['default'])
    }

    [string] TypeForExtension([string] $extension) {
        if ([string]::IsNullOrEmpty($extension)) { return [string]$this.Monsters['noext'] }
        $ext = $extension.ToLowerInvariant()
        if ($this.Monsters['extensions'].ContainsKey($ext)) { return [string]$this.Monsters['extensions'][$ext] }
        return [string]$this.Monsters['default']
    }
}
