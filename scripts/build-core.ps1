param([Parameter(Mandatory=$true)][string]$Destination)
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$vendor = Join-Path $root 'node_modules\@openai\codex-win32-x64\vendor\x86_64-pc-windows-msvc'
if (!(Test-Path "$vendor\bin\codex.exe")) { throw 'Run bun install --frozen-lockfile in the project root first.' }
New-Item -ItemType Directory -Force $Destination | Out-Null
$out = (Resolve-Path $Destination).Path
Push-Location $root
try {
    blood pkg fetch
    if ($LASTEXITCODE) { throw "Blood package fetch failed" }
    blood load .
    if ($LASTEXITCODE) { throw "Blood dependency loading failed" }
    blood test
    if ($LASTEXITCODE) { throw 'Blood tests failed' }
    blood build --release -o "$out\ka-client.exe"
    if ($LASTEXITCODE) { throw 'Blood build failed' }
    Copy-Item "$vendor\bin\*" $out -Recurse -Force
    foreach ($item in "codex-resources", "codex-path", "codex-package.json") {
        if (Test-Path "$vendor\$item") { Copy-Item "$vendor\$item" $out -Recurse -Force }
    }
} finally {
    Pop-Location
}
