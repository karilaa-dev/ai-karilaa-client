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
New-Item -ItemType Directory -Force $profilePath | Out-Null
try {
    $process = Start-Process -FilePath $installerPath -ArgumentList "$silent /DIR=`"$install`"" -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw "Inno Setup failed with code $($process.ExitCode)" }
    $resources = "$install\core\codex-resources"
    foreach ($binary in @($exe, $uninstaller, "$install\core\ka-client.exe", "$install\logo.ico", "$install\core\codex.exe",
            "$resources\codex-command-runner.exe", "$resources\codex-windows-sandbox-setup.exe")) {
        if (!(Test-Path -LiteralPath $binary)) { throw "Missing installed binary $binary" }
    }
    # Parse the launcher's flags without starting a sandbox or requesting UAC.
    $helpText = & "$install\core\codex.exe" -c windows.sandbox=mxc sandbox --include-managed-config --permission-profile ':workspace' --help
    if ($LASTEXITCODE -ne 0 -or !($helpText -match '--include-managed-config') -or !($helpText -match '--permission-profile')) {
        throw 'The installed Codex CLI does not accept the Windows sandbox probe options.'
    }
    $setup = Start-Process -FilePath $exe -PassThru -Environment @{ LOCALAPPDATA = $profilePath }
    try {
        for ($i = 0; $i -lt 100 -and !$setup.HasExited; $i++) {
            $setup.Refresh()
            if ($setup.MainWindowTitle -eq 'Connect AI KaRiLaA') { break }
            Start-Sleep -Milliseconds 100
        }
        if ($setup.HasExited -or $setup.MainWindowTitle -ne 'Connect AI KaRiLaA') { throw 'Setup did not open.' }
        if (!$setup.CloseMainWindow() -or !$setup.WaitForExit(5000) -or $setup.ExitCode) { throw 'Could not cancel setup.' }
    } finally { if (!$setup.HasExited) { $setup.Kill($true) } }
    if (Test-Path "$profilePath\AI Karilaa\connection.json") { throw 'Setup wrote a connection without consent' }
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
Write-Host 'Per-user Windows installation and uninstall passed.'
