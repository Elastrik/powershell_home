$market_config = Join-Path $global:PSScriptRoot "config"


$variables      = Join-Path $market_config "variables.ps1"
$functions      = Join-Path $market_config "functions.ps1"
$alias          = Join-Path $market_config "alias.ps1"

if (Test-Path $variables) { . $variables }
if (Test-Path $functions) { . $functions }
if (Test-Path $alias) { . $alias }
