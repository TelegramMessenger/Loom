param([string]$LoomGraphics = (Join-Path $PSScriptRoot '..\..\LoomGraphics'))
$idl = Join-Path $LoomGraphics 'src\LoomGraphics.idl'
Select-String -Path $idl -Pattern '^\s*(?:static\s+)?runtimeclass\s+(\w+)' -ErrorAction Stop | ForEach-Object { "LoomGraphics.$($_.Matches[0].Groups[1].Value)" }
