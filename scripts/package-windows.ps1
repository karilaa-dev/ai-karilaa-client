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
$icons = Join-Path $root "assets"
$icon = Join-Path $work "logo.ico"
$version = (Get-Content (Join-Path $root "VERSION") -Raw).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "Expected a numeric client version" }

# Keep the original logo for idle. Render a high-contrast green indicator at
# both source resolutions so Windows can rescale it with the display.
function Write-ClientIcon([string]$Path, [switch]$Busy) {
    $frames = [Collections.Generic.List[byte[]]]::new()
    $images = [ordered]@{ "favicon.png" = 64; "icon-192.png" = 192 }
    foreach ($item in $images.GetEnumerator()) {
        $source = Join-Path $icons $item.Key
        if (!$Busy) {
            $frames.Add([IO.File]::ReadAllBytes($source))
            continue
        }
        $logo = [Drawing.Image]::FromFile($source)
        $size = $item.Value
        $frame = [Drawing.Bitmap]::new($size, $size)
        $stream = [IO.MemoryStream]::new()
        $graphics = [Drawing.Graphics]::FromImage($frame)
        $green = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(74, 222, 128))
        try {
            $graphics.DrawImage($logo, 0, 0, $size, $size)
            $graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $graphics.FillEllipse([Drawing.Brushes]::Black, $size / 2, $size / 2, $size / 2, $size / 2)
            $graphics.FillEllipse($green, $size * 9 / 16, $size * 9 / 16, $size * 3 / 8, $size * 3 / 8)
            $frame.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
            $frames.Add($stream.ToArray())
        } finally {
            $green.Dispose()
            $graphics.Dispose()
            $frame.Dispose()
            $stream.Dispose()
            $logo.Dispose()
        }
    }
    $writer = [IO.BinaryWriter]::new([IO.File]::Create($Path))
    try {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$frames.Count)
        $offset = 6 + $frames.Count * 16
        $i = 0
        foreach ($size in $images.Values) {
            $length = $frames[$i++].Length
            $writer.Write([byte[]]@($size, $size, 0, 0))
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]$length)
            $writer.Write([uint32]$offset)
            $offset += $length
        }
        foreach ($frameBytes in $frames) { $writer.Write($frameBytes) }
    } finally {
        $writer.Dispose()
    }
}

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
    Add-Type -AssemblyName System.Drawing.Common
    Write-ClientIcon -Path $icon
    Copy-Item $icon "$files\logo.ico"
    Write-ClientIcon -Path "$files\logo-busy.ico" -Busy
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
    foreach ($file in @($icon, "$files\AI KaRiLaA.exe", "$core\ka-client.exe", "$core\WinSparkle.dll", "$files\logo.ico", "$files\logo-busy.ico")) {
        if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing staging file $file" }
    }
    if ($phase -ne 'Stage') {
        # Signers can replace the staged binaries between calls. Pack them verbatim.
        New-Item -ItemType Directory -Force $dist | Out-Null
        ISCC.exe "/DVersion=$version" "/DIcon=$icon" "/DFiles=$files" "/DDestination=$dist" "$root\platform\windows\setup.iss"
        if ($LASTEXITCODE) { throw "Installer build failed" }
    }
} finally {
    if ($phase -eq 'BuildAndPack' -and (Test-Path -LiteralPath $work)) {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
