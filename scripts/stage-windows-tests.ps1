param(
    [string]$ScratchPath = (Join-Path $PSScriptRoot '..\.build'),
    [string]$Configuration = 'debug',
    [string]$LoomWindows = (Join-Path $PSScriptRoot '..\..\LoomWindows')
)
$ErrorActionPreference = 'Stop'
$products = Join-Path $ScratchPath $Configuration
$dll = Join-Path $LoomWindows 'out\LoomWindows.dll'
foreach ($required in @($products, $dll)) {
    if (-not (Test-Path $required)) { throw "$required was not found" }
}
Copy-Item $dll $products -Force
$classes = & (Join-Path $PSScriptRoot 'loom-windows-classes.ps1') -LoomWindows $LoomWindows
$entries = $classes | ForEach-Object { "    <activatableClass name=""$_"" threadingModel=""both"" xmlns=""urn:schemas-microsoft-com:winrt.v1"" />" }
$manifest = @(
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">'
    '  <file name="LoomWindows.dll">'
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
