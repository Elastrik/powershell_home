class ClassMenu {
    # choix de l'aptitude du run ; $true : quitter
    static [bool] Run([DungeRun] $run) {
        $catalog = [DungeCatalog]::GetInstance()
        $choice = $run.PendingChoice()
        $keys = @($choice['options'])
        $options = @()
        $i = 0
        foreach ($key in $keys) {
            $i++
            $class = $catalog.Class($key)
            $intent = $catalog.Intent([string]$class['intent'])
            $options += [PauseMenu]::Opt("$i", "$($intent['symbol']) $($class['label']) — $($class['description'])", [string]$intent['color'])
        }
        $rerolls = [int]$choice['rerolls']
        if ($rerolls -gt 0) { $options += [PauseMenu]::Opt('T', "Nouveau tirage ($rerolls)", 'Yellow') }
        $options += [PauseMenu]::CatchAll('!', 'Pause', 'DarkGray')

        $body = [PauseMenu]::MessageLines($run)
        $answer = [PauseMenu]::Ask([PauseMenu]::Json('~~ CLASSE ~~', 'Votre aptitude de combat pour ce run', $body, $options))
        if ($answer -eq '!') { return [PauseMenu]::Show() }
        if ($answer -eq 'T') { $run.RerollClass() }
        else { $run.AnswerClass($keys[[int]$answer - 1]) }
        return $false
    }
}
