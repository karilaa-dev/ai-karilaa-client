# Intended for a clean, disposable GitHub-hosted Windows runner only.
param([string]$Installer = "$PSScriptRoot\..\dist\ai-karilaa-windows-x64-setup.exe")
$ErrorActionPreference = 'Stop'
if (!$IsWindows -or $env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP) {
    throw 'Run this native installer smoke check on a disposable Windows CI runner.'
}
$state = Join-Path $env:LOCALAPPDATA 'AI Karilaa'
if ((Test-Path $state) -or (Test-Path 'HKCU:\Software\AI Karilaa') -or
    (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\AI-KaRiLaA-Client_is1') -or
    ($null -ne [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run', 'AI KaRiLaA', $null))) {
    throw 'Refusing to replace an existing client or configuration.'
}
$installerPath = (Resolve-Path -LiteralPath $Installer).Path
$work = Join-Path $env:RUNNER_TEMP ([Guid]::NewGuid().ToString('N'))
$install = Join-Path $work 'Installed client'
$profilePath = Join-Path $work 'Isolated profile'
$exe = Join-Path $install 'AI KaRiLaA.exe'
$uninstaller = Join-Path $install 'unins000.exe'
$silent = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-'
# Both unsigned and signed CI jobs install the pinned external test dependency.
$cli = @(Get-Item "$PSScriptRoot\..\node_modules\@openai\codex-win32-x64\vendor\*\bin\codex.exe")
if ($cli.Count -ne 1) { throw 'Expected the pinned external Codex CLI' }
$isolated = @{
    LOCALAPPDATA = $profilePath
    AI_KARILAA_CODEX = $cli[0].FullName
    CODEX_HOME = (Join-Path $profilePath '.codex')
}
function Test-AndCloseSetup([Diagnostics.Process]$Process) {
    try {
        for ($i = 0; $i -lt 450 -and !$Process.HasExited; $i++) {
            $Process.Refresh()
            if ($Process.MainWindowTitle -eq 'Connect AI KaRiLaA') { break }
            Start-Sleep -Milliseconds 100
        }
        if ($Process.HasExited -or $Process.MainWindowTitle -ne 'Connect AI KaRiLaA') { throw 'Setup did not open.' }
        if (!$Process.CloseMainWindow() -or !$Process.WaitForExit(5000) -or $Process.ExitCode) { throw 'Could not cancel setup.' }
    } finally { if (!$Process.HasExited) { $Process.Kill($true) } }
    if (Test-Path "$profilePath\AI Karilaa\connection.json") { throw 'Setup wrote a connection without consent' }
}
New-Item -ItemType Directory -Force $profilePath | Out-Null
try {
    $process = Start-Process -FilePath $installerPath -ArgumentList "$silent /DIR=`"$install`"" -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw "Inno Setup failed with code $($process.ExitCode)" }
    foreach ($binary in @($exe, "$install\core\ka-client.exe", "$install\logo.ico", "$install\logo-busy.ico")) {
        if (!(Test-Path -LiteralPath $binary)) { throw "Missing installed binary $binary" }
    }
    if (Get-ChildItem "$install\core" -Filter 'codex*') { throw 'Unexpected bundled Codex runtime' }
    Add-Type -AssemblyName System.Drawing.Common
    $icons = foreach ($path in @("$install\logo.ico", "$install\logo-busy.ico")) {
        $ico = [Drawing.Icon]::new($path, 16, 16)
        try { (Get-FileHash -LiteralPath $path).Hash } finally { $ico.Dispose() }
    }
    if ($icons[0] -eq $icons[1]) { throw 'Tray activity icons were identical' }
    $setup = Start-Process -FilePath $exe -ArgumentList 'en' -PassThru -Environment $isolated
    Test-AndCloseSetup $setup

    # Exercise Inno's update relaunch without a live server, a real token or a network download.
    $prefs = Join-Path $profilePath 'AI Karilaa'
    Set-Content "$prefs\language.txt" -Value 'en' -NoNewline
    Set-Content "$prefs\tray.txt" -Value 'login' -NoNewline
    $update = Start-Process -FilePath $installerPath -PassThru -Environment $isolated -ArgumentList "$silent /LANG=en /UPDATE=1"
    if (!$update.WaitForExit(60000) -or $update.ExitCode) { throw 'Update failed.' }
    for ($i = 0; $i -lt 100; $i++) {
        $started = @(Get-Process -Name 'AI KaRiLaA' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })
        if ($started.Count) { break }
        Start-Sleep -Milliseconds 100
    }
    if ($started.Count -ne 1) { throw 'Update did not relaunch the installed client exactly once.' }
    Test-AndCloseSetup $started[0]
    if ((Get-Content "$prefs\tray.txt" -Raw) -ne 'login') { throw 'Update reset tray preferences' }
} finally {
    if (Test-Path -LiteralPath $uninstaller) {
        $remove = Start-Process -FilePath $uninstaller -ArgumentList $silent -PassThru -Wait
        if ($remove.ExitCode -ne 0 -or (Test-Path -LiteralPath $exe)) { throw 'Silent uninstall failed.' }
    }
    Remove-Item -LiteralPath $work -Recurse -Force
    if ((Test-Path $state) -and !(Get-ChildItem -LiteralPath $state -Force)) {
        Remove-Item -LiteralPath $state
    }
}
Write-Host 'Windows installation, setup cancellation, update relaunch and uninstall passed.'
