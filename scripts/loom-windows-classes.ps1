param([string]$LoomWindows = (Join-Path $PSScriptRoot '..\..\LoomWindows'))
$idl = Join-Path $LoomWindows 'src\LoomWindows.idl'
Select-String -Path $idl -Pattern '^\s*(?:static\s+)?runtimeclass\s+(\w+)' -ErrorAction Stop | ForEach-Object { "LoomWindows.$($_.Matches[0].Groups[1].Value)" }
