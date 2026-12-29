param([Parameter(Mandatory=$true)][string]$Destination)
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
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
    if ($env:TEST_INSTALLED_CODEX -eq '1') {
        python -I scripts/test-codex.py "$out\ka-client.exe"
        if ($LASTEXITCODE) { throw 'Installed Codex probe failed' }
        bun --no-env-file scripts/test-sessions.mjs "$out\ka-client.exe"
        if ($LASTEXITCODE) { throw 'Authenticated session probe failed' }
    }
    Copy-Item "$root\VERSION" "$out\VERSION"
} finally {
    Pop-Location
}
