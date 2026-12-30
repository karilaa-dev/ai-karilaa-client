# Run from PowerShell 7 with Inno Setup 6 on PATH.
[CmdletBinding(DefaultParameterSetName = 'BuildAndPack')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Stage')][ValidateNotNullOrEmpty()][string]$StageOnly,
    [Parameter(Mandatory, ParameterSetName = 'Pack')][ValidateNotNullOrEmpty()][string]$PackOnly
)
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$dist = Join-Path $root "dist"
$phase = $PSCmdlet.ParameterSetName
$work = switch ($phase) {
    'Stage' { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($StageOnly) }
    'Pack' { (Resolve-Path -LiteralPath $PackOnly).Path }
    'BuildAndPack' { Join-Path $dist ([Guid]::NewGuid().ToString("N")) }
}
$files = Join-Path $work "app"
$core = Join-Path $files "core"
$version = (Get-Content (Join-Path $root "VERSION") -Raw).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "Expected a numeric client version" }

function Install-WinSparkle {
    $zip = Join-Path $work "WinSparkle.zip"
    Invoke-WebRequest -Uri "https://github.com/vslavik/winsparkle/releases/download/v0.9.4/WinSparkle-0.9.4.zip" -OutFile $zip -MaximumRetryCount 3
    if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne '6037df37fc263bd1650a1c4949681a9d40ffe991d01f35892a406cb5d103c976') {
        throw 'WinSparkle archive checksum mismatch'
    }
    Expand-Archive -LiteralPath $zip -DestinationPath $work
    $sdk = Join-Path $work "WinSparkle-0.9.4"
    Copy-Item "$sdk\x64\Release\WinSparkle.dll" $core
    Copy-Item "$sdk\COPYING" "$core\WinSparkle-LICENSE"
    Copy-Item "$sdk\COPYING.expat" "$core\Expat-LICENSE"
}

function New-ClientStage {
    if ((Test-Path -LiteralPath $files) -and (Get-ChildItem -LiteralPath $files -Force)) {
        throw "The staging app directory must be empty"
    }
    New-Item -ItemType Directory -Force $core | Out-Null
    & "$PSScriptRoot\build-core.ps1" $core
    if (!(Test-Path "$core\ka-client.exe")) { throw "Missing client core" }

    Install-WinSparkle
    if ((Get-FileHash "$root\assets\logo.ico").Hash -ne (Get-FileHash "$root\platform\windows\logo.ico").Hash) {
        throw "Worker and tray icons differ. Run scripts/refresh-icons.sh."
    }
    Copy-Item "$root\platform\windows\logo.ico", "$root\platform\windows\logo-busy.ico", "$root\assets\logo.rgba" $files
    Push-Location "$root\platform"
    try {
        blood pkg fetch
        if ($LASTEXITCODE) { throw 'Windows UI dependencies failed' }
        blood --frozen load .
        if ($LASTEXITCODE) { throw 'Windows UI loading failed' }
        blood --frozen build tray.main --release -o "$files\AI KaRiLaA.exe"
        if ($LASTEXITCODE) { throw 'Windows tray build failed' }
    } finally {
        Pop-Location
    }
}

try {
    if ($phase -ne 'Pack') { New-ClientStage }
    foreach ($file in @("$files\logo.rgba", "$files\AI KaRiLaA.exe", "$core\ka-client.exe", "$core\WinSparkle.dll", "$files\logo.ico", "$files\logo-busy.ico")) {
        if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing staging file $file" }
    }
    if ($phase -ne 'Stage') {
        # Signers can replace the staged binaries between calls. Pack them verbatim.
        New-Item -ItemType Directory -Force $dist | Out-Null
        ISCC.exe "/DVersion=$version" "/DFiles=$files" "/DDestination=$dist" "$root\platform\windows\setup.iss"
        if ($LASTEXITCODE) { throw "Installer build failed" }
    }
} finally {
    if ($phase -eq 'BuildAndPack' -and (Test-Path -LiteralPath $work)) {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
