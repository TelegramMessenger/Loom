param(
    [string]$ScratchPath = (Join-Path $PSScriptRoot '..\.build'),
    [string]$Configuration = 'debug',
    [string]$LoomGraphics = (Join-Path $PSScriptRoot '..\..\LoomGraphics')
)
$ErrorActionPreference = 'Stop'
$products = Join-Path $ScratchPath $Configuration
$dll = Join-Path $LoomGraphics 'out\LoomGraphics.dll'
$idl = Join-Path $LoomGraphics 'src\LoomGraphics.idl'
foreach ($required in @($products, $dll, $idl)) {
    if (-not (Test-Path $required)) { throw "$required was not found" }
}
Copy-Item $dll $products -Force
$classes = Select-String -Path $idl -Pattern '^\s*(?:static\s+)?runtimeclass\s+(\w+)' | ForEach-Object { "LoomGraphics.$($_.Matches[0].Groups[1].Value)" }
$entries = $classes | ForEach-Object { "    <activatableClass name=""$_"" threadingModel=""both"" xmlns=""urn:schemas-microsoft-com:winrt.v1"" />" }
$manifest = @(
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">'
    '  <file name="LoomGraphics.dll">'
    $entries
    '  </file>'
    '</assembly>'
) -join "`r`n"
foreach ($runner in Get-ChildItem $products -Filter '*.exe' | Where-Object { $_.Name -like '*-test-runner.exe' -or $_.Name -eq 'loomc.exe' }) {
    $path = "$($runner.FullName).manifest"
    if ((Test-Path $path) -and ((Get-Content $path -Raw) -eq $manifest)) { continue }
    Set-Content -Path $path -Value $manifest -NoNewline -Encoding utf8NoBOM
    $runner.LastWriteTime = Get-Date
}
