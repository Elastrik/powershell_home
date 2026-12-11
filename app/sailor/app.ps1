$sailor_config  = Join-Path $global:PSScriptRoot "config"


$variables      = Join-Path $sailor_config "variables.ps1"
$functions       = Join-Path $sailor_config "functions.ps1"
$alias          = Join-Path $sailor_config "alias.ps1"

if (Test-Path $variables) { . $variables }
if (Test-Path $functions) { . $functions }
if (Test-Path $alias) { . $alias }