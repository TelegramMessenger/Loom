param(
    [ValidateSet('debug', 'release')][string]$Configuration = 'release',
    [string]$Loom = (Join-Path $PSScriptRoot '..\..\..'),
    [string]$LoomGraphics = (Join-Path $Loom '..\LoomGraphics'),
    [string]$ScratchPath = (Join-Path $PSScriptRoot '.build'),
    [int]$Jobs = [Environment]::ProcessorCount,
    [string]$Certificate,
    [switch]$Msix,
    [switch]$Run
)
$ErrorActionPreference = 'Stop'
$name = 'App'
$windows = Join-Path $PSScriptRoot 'Windows'
$generated = Join-Path $ScratchPath 'windows'
$output = Join-Path $ScratchPath "$name-$Configuration"

function Find-Latest([string]$Pattern, [string]$What) {
    $found = Get-Item $Pattern -ErrorAction SilentlyContinue | Sort-Object { [version]($_.FullName -split '\\' -match '^\d+(\.\d+)+$' | Select-Object -Last 1) } | Select-Object -Last 1
    if (-not $found) { throw "$What was not found" }
    $found.FullName
}

function Invoke-Tool([string]$Tool, [string[]]$Arguments) {
    & $Tool @Arguments
    if ($LASTEXITCODE) { throw "$(Split-Path $Tool -Leaf) failed ($LASTEXITCODE)" }
}

$sdk = Split-Path (Find-Latest "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\rc.exe" 'The Windows SDK')
$studio = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $studio) { throw 'Visual Studio with the C++ x64 tools was not found' }
$dumpbin = Find-Latest "$studio\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" 'dumpbin.exe'
$crt = Find-Latest "$studio\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" 'The Visual C++ runtime'
$swiftCore = Get-Command swiftCore.dll -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $swiftCore) { throw 'The Swift runtime was not found' }
$swift = Split-Path $swiftCore.Source
$dll = Join-Path $LoomGraphics 'out\LoomGraphics.dll'
if (-not (Test-Path $dll)) { throw "$dll was not found: run build.cmd in LoomGraphics first" }
$classes = & (Join-Path $Loom 'scripts\loom-graphics-classes.ps1') -LoomGraphics $LoomGraphics

function Write-Manifest([string]$From, [string]$To, [string]$Format) {
    $entries = ($classes | ForEach-Object { $Format -f $_ }) -join "`r`n"
    (Get-Content $From -Raw).Replace('{{classes}}', $entries) | Set-Content $To -NoNewline -Encoding utf8NoBOM
}

New-Item -ItemType Directory -Force $generated | Out-Null
Write-Manifest "$windows\App.manifest" "$generated\App.generated.manifest" '    <activatableClass name="{0}" threadingModel="both" xmlns="urn:schemas-microsoft-com:winrt.v1" />'
$resources = Join-Path $generated 'App.res'
Invoke-Tool "$sdk\rc.exe" @('/nologo', '/i', $generated, '/fo', $resources, "$windows\App.rc")

$build = @('build', '--package-path', $PSScriptRoot, '--scratch-path', $ScratchPath, '-c', $Configuration, '-j', $Jobs, '-debug-info-format', 'codeview', '-Xlinker', $resources)
Invoke-Tool swift $build
$products = Invoke-Tool swift ($build + '--show-bin-path')

if (Test-Path $output) { Remove-Item $output -Recurse -Force }
New-Item -ItemType Directory $output | Out-Null
Copy-Item "$products\$name.exe" $output
Copy-Item $dll $output
Get-ChildItem $products -Directory -Filter "${name}_*" | Where-Object Extension -in '.bundle', '.resources' | Copy-Item -Destination $output -Recurse
Copy-Item "$products\$name.pdb" $ScratchPath -ErrorAction SilentlyContinue

$waiting = [System.Collections.Generic.Queue[string]]::new()
Get-ChildItem $output -File | ForEach-Object { $waiting.Enqueue($_.FullName) }
while ($waiting.Count) {
    $imports = Invoke-Tool $dumpbin @('/nologo', '/dependents', $waiting.Dequeue()) | Select-String '^\s+(\S+\.dll)$' | ForEach-Object { $_.Matches[0].Groups[1].Value }
    foreach ($import in $imports) {
        if (Test-Path "$output\$import") { continue }
        $source = @("$crt\$import", "$swift\$import") | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $source) { continue }
        Copy-Item $source $output
        $waiting.Enqueue($source)
    }
}
Write-Host "built $output\$name.exe"

if ($Msix) {
    $package = Join-Path $ScratchPath "$name.msix"
    Copy-Item "$windows\Assets" $output -Recurse -Force
    Write-Manifest "$windows\AppxManifest.xml" "$output\AppxManifest.xml" '        <ActivatableClass ActivatableClassId="{0}" ThreadingModel="both" />'
    Invoke-Tool "$sdk\makeappx.exe" @('pack', '/o', '/d', $output, '/p', $package) | Out-Null
    if ($Certificate) { Invoke-Tool "$sdk\signtool.exe" @('sign', '/fd', 'SHA256', '/sha1', $Certificate, $package) }
    Write-Host "built $package"
}

if ($Run) { & "$output\$name.exe" }
