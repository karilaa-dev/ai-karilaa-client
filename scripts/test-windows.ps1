# Intended for a clean, disposable GitHub-hosted Windows runner only.
param(
    [string]$Installer = "$PSScriptRoot\..\dist\ai-karilaa-windows-x64-setup.exe",
    [switch]$TestCodexInstall
)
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
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class SetupWindow {
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint id);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr window, uint message, IntPtr key, IntPtr data);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string type, string text);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int capacity);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);

    public static uint Owner(IntPtr window) {
        GetWindowThreadProcessId(window, out uint id);
        return id;
    }
    public static void Enter(IntPtr window, uint process) {
        if (window == IntPtr.Zero || Owner(window) != process ||
            !PostMessageW(window, 0x100, (IntPtr)13, (IntPtr)0x001c0001) ||
            !PostMessageW(window, 0x101, (IntPtr)13, (IntPtr)unchecked((int)0xc01c0001)))
            throw new InvalidOperationException("Could not send Enter to the expected client window.");
    }
    public static IntPtr Wizard() {
        return FindWindowEx(IntPtr.Zero, IntPtr.Zero, "TWizardForm", null);
    }
    public static void Next(IntPtr wizard, uint process) {
        if (Owner(wizard) != process || !IsWindowEnabled(wizard)) return;
        IntPtr button = IntPtr.Zero;
        while ((button = FindWindowEx(wizard, button, "TNewButton", null)) != IntPtr.Zero) {
            if (Owner(button) != process || !IsWindowVisible(button) || !IsWindowEnabled(button)) continue;
            var text = new StringBuilder(64);
            GetWindowText(button, text, text.Capacity);
            var label = text.ToString().Replace("&", "").TrimEnd(' ', '>');
            if (label != "Next" && label != "Install") continue;
            if (!PostMessageW(button, 0xf5, IntPtr.Zero, IntPtr.Zero))
                throw new InvalidOperationException("Could not advance the installer.");
            break;
        }
    }
}
'@
function Wait-SetupTitle([Diagnostics.Process]$Process, [string]$Title, [int]$Seconds = 45, [string]$Leaving) {
    $start = [DateTime]::UtcNow
    $deadline = $start.AddSeconds($Seconds)
    $installing = $false
    while ([DateTime]::UtcNow -lt $deadline) {
        $Process.Refresh()
        if ($Process.HasExited) { throw "Client exited with $($Process.ExitCode) before opening '$Title'." }
        $current = $Process.MainWindowTitle
        if ($current -eq $Title) { return }
        # PostMessage is asynchronous. Ignore the old failure only until
        # the UI first leaves it, so a failed retry still fails immediately.
        if ($Leaving -and $current -eq $Leaving -and [DateTime]::UtcNow -lt $start.AddSeconds(15)) {
            Start-Sleep -Milliseconds 100
            continue
        }
        $Leaving = ''
        if ($current -like 'Check setup · AI KaRiLaA*') { throw "Prerequisite check failed ($current)." }
        if ($current -eq 'Installing Codex · AI KaRiLaA') { $installing = $true }
        if ($current -eq 'Install Codex · AI KaRiLaA' -and ($installing -or [DateTime]::UtcNow -gt $start.AddSeconds(15))) {
            throw 'The Codex install prompt is still open after confirmation.'
        }
        Start-Sleep -Milliseconds 100
    }
    throw "Timed out waiting for '$Title'. Last window title '$current'."
}
function Wait-ClientLaunch {
    for ($i = 0; $i -lt 150; $i++) {
        $started = @(Get-Process -Name 'AI KaRiLaA' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })
        if ($started.Count) { break }
        Start-Sleep -Milliseconds 100
    }
    if ($started.Count -ne 1) { throw 'Expected the installer to launch exactly one client.' }
    return $started[0]
}
function Start-FreshProcess([string]$File, [string[]]$Arguments, [hashtable]$Fresh, [switch]$Capture, [switch]$CaptureErrors) {
    # Start-Process -Environment merges PATH with the machine and user PATH.
    # Use the exact minimal PATH for both the installer and subsequent checks.
    $info = [Diagnostics.ProcessStartInfo]::new($File)
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $Capture.IsPresent
    $info.RedirectStandardError = $CaptureErrors.IsPresent
    foreach ($arg in $Arguments) { $info.ArgumentList.Add($arg) }
    foreach ($key in $Fresh.Keys) { $info.Environment[$key] = $Fresh[$key] }
    $null = $info.Environment.Remove('AI_KARILAA_CODEX')
    return [Diagnostics.Process]::Start($info)
}
function Test-InstallProgress([hashtable]$Fresh) {
    # Reuse the completed standalone installation. Check only the public
    # progress protocol and never write captured installer output to CI logs.
    $probe = Start-FreshProcess "$install\core\ka-client.exe" @('install-codex', '--progress') $Fresh -Capture -CaptureErrors
    $stdout = $probe.StandardOutput.ReadToEndAsync()
    $stderr = $probe.StandardError.ReadToEndAsync()
    if (!$probe.WaitForExit(180000)) { $probe.Kill($true); throw 'Repeat Codex installation timed out.' }
    if ($probe.ExitCode) { throw "Repeat Codex installation failed with $($probe.ExitCode)." }
    if ($stderr.Result.Length) { throw 'Repeat Codex installation exposed installer diagnostics.' }
    $stages = ''
    foreach ($line in ($stdout.Result -split '\r?\n')) {
        if ($line -ceq '' -or $line -cmatch '^V[0-9]+\.[0-9]+\.[0-9]+$') { continue }
        if ($line -cnotmatch '^S[1-6]$') { throw 'Unexpected text in the Codex progress stream.' }
        $stages += $line[1]
    }
    if ($stages -notmatch '^1+2+3*4*5+6+$') { throw "Missing or misordered Codex progress stages ($stages)." }
    Write-Host 'Repeated install emitted only Codex progress stages and optional version information.'
}
function Test-AndCloseSetup([Diagnostics.Process]$Process, [hashtable]$Fresh) {
    try {
        if ($Fresh) {
            Wait-SetupTitle $Process 'Install Codex · AI KaRiLaA'
            $standalone = Join-Path $Fresh.LOCALAPPDATA 'Programs\OpenAI\Codex\bin\codex.exe'
            $saved = Join-Path $Fresh.LOCALAPPDATA 'AI Karilaa\codex.path'
            if (Test-Path -LiteralPath $standalone) { throw 'Codex installed before the user confirmed.' }
            $window = $Process.MainWindowHandle
            $failure = 'Check setup · AI KaRiLaA (68)'
            # Block the temporary profile's Codex directory with a regular
            # file. CreateNew refuses to overwrite an existing file or folder.
            $blocker = $Fresh.CODEX_HOME
            [IO.File]::Open($blocker, [IO.FileMode]::CreateNew).Dispose()
            try {
                [SetupWindow]::Enter($window, $Process.Id)
                Wait-SetupTitle $Process $failure 120
                if ($Process.MainWindowHandle -ne $window -or (Test-Path -LiteralPath $saved) -or (Test-Path -LiteralPath $standalone)) {
                    throw 'Failed installation closed setup or recorded a Codex installation.'
                }
            } finally {
                [IO.File]::Delete($blocker)
            }
            [SetupWindow]::Enter($window, $Process.Id)
            Wait-SetupTitle $Process 'Ready · AI KaRiLaA' 660 -Leaving $failure
            if ($Process.MainWindowHandle -ne $window) { throw 'Retry replaced the setup window.' }
            Write-Host 'Codex folder conflict reported error 68 and recovered in the same window.'
            if (!(Test-Path -LiteralPath $standalone) -or (Get-Content -LiteralPath $saved -Raw) -ne $standalone) {
                throw 'The official installation was not discovered in the new profile.'
            }
            $registered = [Environment]::GetEnvironmentVariable('Path', 'User') -split ';'
            if ($registered -notcontains (Split-Path $standalone)) {
                throw 'The official CLI was not registered on the Windows user PATH.'
            }
            # Upgrades must re-discover a working external CLI even when the
            # previous selection was removed or Explorer inherited a stale PATH.
            [IO.File]::WriteAllText($saved, (Join-Path $Fresh.USERPROFILE 'removed\codex.exe'))
            foreach ($arg in 'check', 'codex-version') {
                $probe = Start-FreshProcess "$install\core\ka-client.exe" @($arg) $Fresh -Capture
                if (!$probe.WaitForExit(45000)) { $probe.Kill($true); throw "Timed out during '$arg'." }
                if ($probe.ExitCode) { throw "'$arg' failed with $($probe.ExitCode)." }
                $version = $probe.StandardOutput.ReadToEnd().Trim()
            }
            if ($version -notmatch '^\d+\.\d+\.\d+$' -or [version]$version -lt [version]'0.177.1') { throw 'Incompatible Codex version.' }
            Write-Host "Fresh profile installed and detected official Codex CLI $version."
            if ((Get-Content -LiteralPath $saved -Raw) -ne $standalone) { throw 'Stale Codex selection survived a successful check.' }
            Write-Host 'Verified Windows user PATH registration and recovery from a stale Codex selection.'
            # Reproduce a failed Windows 11 PATH junction without changing
            # the real profile or moving any part of the OpenAI installation.
            $missingLink = $Fresh.Clone()
            $missingLink.LOCALAPPDATA = Join-Path $Fresh.USERPROFILE 'Without link'
            $selected = Join-Path $Fresh.CODEX_HOME 'packages\standalone\current\bin\codex.exe'
            $detected = Join-Path $missingLink.LOCALAPPDATA 'AI Karilaa\codex.path'
            $probe = Start-FreshProcess "$install\core\ka-client.exe" @('check') $missingLink -Capture
            if (!$probe.WaitForExit(45000)) { $probe.Kill($true); throw 'Standalone discovery timed out.' }
            if ($probe.ExitCode -or (Get-Content -LiteralPath $detected -Raw) -ne $selected) {
                throw 'Could not use the selected Codex release without its Windows PATH link.'
            }
            Write-Host 'Codex works without its Windows PATH junction.'
            Test-InstallProgress $Fresh
        } else {
            Wait-SetupTitle $Process 'Ready · AI KaRiLaA'
        }
        [SetupWindow]::Enter($Process.MainWindowHandle, $Process.Id)
        Wait-SetupTitle $Process 'Connect AI KaRiLaA'
        if (!$Process.CloseMainWindow() -or !$Process.WaitForExit(5000) -or $Process.ExitCode) { throw 'Could not cancel setup.' }
    } finally { if (!$Process.HasExited) { $Process.Kill($true) } }
    $local = if ($Fresh) { $Fresh.LOCALAPPDATA } else { $profilePath }
    if (Test-Path "$local\AI Karilaa\connection.json") { throw 'Setup wrote a connection without consent' }
}
function Test-FreshInstall {
    $user = Join-Path $work 'Fresh user'
    $fresh = @{
        USERPROFILE = $user
        HOME = $user
        APPDATA = Join-Path $user 'AppData\Roaming'
        LOCALAPPDATA = Join-Path $user 'AppData\Local'
        CODEX_HOME = Join-Path $user '.codex'
        TEMP = Join-Path $user 'Temp'
        TMP = Join-Path $user 'Temp'
        PATH = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
    }
    New-Item -ItemType Directory -Force -Path $fresh.APPDATA, $fresh.LOCALAPPDATA, $fresh.TEMP | Out-Null
    # The official installer updates the real HKCU PATH even with an isolated
    # profile. Preserve expansion tokens and the registry value's original type.
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    $original = $key.GetValue('Path', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    if ($null -ne $original) { $kind = $key.GetValueKind('Path') }
    try {
        $wizard = Start-FreshProcess $installerPath @('/SP-', '/LANG=en', '/NORESTART', "/DIR=$install") $fresh
        $deadline = [DateTime]::UtcNow.AddSeconds(90)
        $verifiedId = 0
        while (!$wizard.HasExited -and [DateTime]::UtcNow -lt $deadline) {
            $window = [SetupWindow]::Wizard()
            if ($window -ne [IntPtr]::Zero) {
                $owner = [SetupWindow]::Owner($window)
                if ($owner -and $verifiedId -ne $owner) {
                    # Inno can delegate the wizard to its temporary child.
                    $parent = (Get-CimInstance Win32_Process -Filter "ProcessId=$owner").ParentProcessId
                    if ($owner -ne $wizard.Id -and $parent -ne $wizard.Id) { throw 'Unrelated installer window detected.' }
                    $verifiedId = $owner
                }
                if ($verifiedId) { [SetupWindow]::Next($window, $verifiedId) }
            }
            Start-Sleep -Milliseconds 350
        }
        if (!$wizard.HasExited) { throw 'Interactive setup did not finish.' }
        if ($wizard.ExitCode) { throw "Interactive setup failed with $($wizard.ExitCode)." }
        Test-AndCloseSetup (Wait-ClientLaunch) $fresh
    } finally {
        if ($wizard -and !$wizard.HasExited) { $wizard.Kill($true) }
        try {
            if ($null -eq $original) { $key.DeleteValue('Path', $false) }
            else { $key.SetValue('Path', $original, $kind) }
        } finally { $key.Dispose() }
    }
}
New-Item -ItemType Directory -Force $profilePath | Out-Null
try {
    if ($TestCodexInstall) { Test-FreshInstall }
    $process = Start-Process -FilePath $installerPath -ArgumentList "$silent /DIR=`"$install`"" -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw "Inno Setup failed with code $($process.ExitCode)" }
    if (Get-Process -Name 'AI KaRiLaA' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) {
        throw 'A regular silent install started the client.'
    }
    foreach ($binary in @($exe, "$install\core\ka-client.exe", "$install\logo.ico", "$install\logo-busy.ico")) {
        if (!(Test-Path -LiteralPath $binary)) { throw "Missing installed binary $binary" }
    }
    $version = (Get-Content "$install\core\VERSION" -Raw).Trim()
    $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($installerPath)
    $actual = ($info.FileMajorPart, $info.FileMinorPart, $info.FileBuildPart, $info.FilePrivatePart) -join '.'
    if ($actual -ne "$version.0") {
        throw "Setup version $actual does not match release $version.0"
    }
    $probe = Start-Process -FilePath "$install\core\ka-client.exe" -PassThru -Environment $isolated -ArgumentList 'verify-updater'
    if (!$probe.WaitForExit(10000) -or $probe.ExitCode) { throw 'WinSparkle DLL or verification key failed to load.' }
    if (Get-ChildItem "$install\core" -Filter 'codex*') { throw 'Unexpected bundled Codex runtime' }
    Add-Type -AssemblyName System.Drawing.Common
    if ((Get-Item "$install\logo.rgba").Length -ne 64 * 64 * 4) { throw 'Invalid panel logo' }
    foreach ($path in @($installerPath, $uninstaller, $exe, "$install\core\ka-client.exe")) {
        $icon = [Drawing.Icon]::ExtractIcon($path, 0, 32)
        if (!$icon) { throw "Missing embedded icon in $path" }
        $icon.Dispose()
    }
    foreach ($name in 'welcome.bmp', 'header.bmp') {
        $art = [Drawing.Bitmap]::new("$PSScriptRoot\..\platform\windows\$name")
        try {
            $center = $art.GetPixel($art.Width / 2, $art.Height / 2)
            if ($center.A -eq 0 -or $center.GetBrightness() -le $art.GetPixel(0, 0).GetBrightness()) {
                throw "Missing visible logo in $name"
            }
        } finally { $art.Dispose() }
    }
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
    Test-AndCloseSetup (Wait-ClientLaunch)
    if ((Get-Content "$prefs\tray.txt" -Raw) -ne 'login') { throw 'Update reset tray preferences' }
} finally {
    Get-Process -Name 'AI KaRiLaA' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $exe } | ForEach-Object { $_.Kill($true); $null = $_.WaitForExit(5000) }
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
