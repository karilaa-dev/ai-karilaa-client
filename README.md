# AI KaRiLaA desktop client

**Beta for testing on disposable computers.** While the client runs, the connected website can read your files and run commands as you. The website owner may have that access too. Use a site you trust and keep sensitive data off the test computer. The [Blood TLS library](https://github.com/anomalyco/blood/blob/v0.0.26/pkg/tls/README.md) is pre-alpha and unaudited. Its maintainers advise against production use.

The server runs the model and keeps the conversation, file references and command output. The client opens an outbound connection and starts the installed Codex execution service. Browser uploads and previews travel through the server as encrypted chunks. Files stay on the computer. Open a preview with the client running and the file in its original location. Content printed by commands can still reach the model and the server. The website supplies the browser code and distributes public keys, so use a site you trust.

## Connection security

The updated client requires a fresh **K2** code from a trusted, signed-in website. Check the address before copying it. The code pins the server public key and contains a single-use invitation. Setup authenticates the enrollment response before saving the pairing. When upgrading from v0.0.2, use a new code on the same website and account. If the old pairing file is still present and registered, the client proves continuity and keeps your device name and existing chat links. The old credential stops working. Re-enable Full access locally if you need it.

The client uses X25519 and [HKDF-SHA256](https://www.rfc-editor.org/rfc/rfc5869.html) to derive separate keys for each direction. Both endpoints contribute fresh challenges on every connection. [AES-GCM](https://www.rfc-editor.org/rfc/rfc5116.html) protects the contents and order of commands, replies and capability reports inside the WebSocket. A failed check ends the connection. There is no fallback to the legacy protocol.

This protects an established connection against traffic changes at a relay. A relay can still block traffic. A compromised website, account, endpoint or initial pairing screen can still grant access. Keep the local pairing file private. This protocol has not been independently audited.

## Connect a computer

1. Setup checks for the official [OpenAI Codex CLI](https://developers.openai.com/codex/cli/) version 0.177.1 or newer with `codex exec-server`. If the CLI is missing or outdated, you can approve the official OpenAI installer directly in setup. It runs as your user and may update PATH. AI KaRiLaA checks the result before pairing. You can decline and install Codex yourself. No local AI login is required.
2. Sign in to the website and choose **Settings → Computers → Add new computer**. Pick your platform and download the installer. You can also use [Releases](https://github.com/karilaa-dev/ai-karilaa-client/releases/latest).
3. During setup, check the prefilled address `https://aitg.karilaa.dev`, enter your single-use code and choose your default folder. Keep your code private. The computer starts with the system name. You can rename it in **Settings → Computers**.
4. Open the **Cloud** menu in a new chat and select your computer. **Default** creates a folder for that chat under your chosen directory. You can also enter an existing absolute folder path on the computer.

**Auto** uses the native Codex sandbox to restrict writes to the selected project and limit networking. **Full access** allows commands to use the network and modify any files your account can change. Both modes run without per-command approval. Full access is off until you enable it locally. To use it for a new chat, click **Auto** beside the attachment button, choose **Full access** and read the warning. The website waits five seconds on first confirmation in a browser. Later chats still require an explicit choice. Clearing browser storage resets the timer.

At startup the client checks the installed CLI. It checks the previously selected executable, PATH and common installation locations. To specify another executable, set `AI_KARILAA_CODEX` to an absolute path in the launching environment. Windows requires a native executable. The worker honors an explicit `CODEX_HOME`. Keep Codex up to date. The execution protocol can change between versions.

### Windows 11 x64

Run `ai-karilaa-windows-x64-setup.exe` as your regular user. Start **AI KaRiLaA** after installation. Windows PowerShell is required. The default folder is **Documents\AI KaRiLaA**. Setup tests the Codex sandbox. If the first check fails, it asks before using the alternative Windows sandbox, which may need administrator approval. Setup stops if neither works.

### macOS 15 or later on Apple Silicon

Open `ai-karilaa-macos-arm64.dmg`, drag **AI KaRiLaA** to Applications and launch it. The default folder is **Documents/AI KaRiLaA**. Use ⌘V or Ctrl+V to paste your pairing code. To enable Full access during setup or later, read the timed warning and click **Enable**. macOS still controls which files your account can access. For protected files, choose **Open Settings** and grant AI KaRiLaA **Full Disk Access**, then reopen the app if prompted. The client no longer probes the macOS privacy database.

On both desktop platforms, **Auto start** controls launch at login. **Enable full access mode** controls whether the website can start Full access chats. Changing this setting disconnects active commands. A dot on the icon indicates an active chat session or file transfer. **Close** disconnects the computer and stops its worker. Use **Settings → Computers** on the website to revoke the pairing. Relaunch the app after revocation to pair again.

### Linux x86-64 and ARM64

Use a regular user with a running systemd user manager. Run the following command in an interactive terminal. It detects x86-64 or ARM64, fetches the latest stable release and checks the archive against the release checksums.

```sh
curl -fsSL https://raw.githubusercontent.com/karilaa-dev/ai-karilaa-client/main/install.sh | bash
```

The default directory is `~/.ai-karilaa`. The installer follows your locale. Set `AI_KARILAA_LANGUAGE` to `en`, `ru` or `uk` to choose another language. The installer asks before enabling the service at login.

Allow registration with sudo to install the shared `/usr/local/bin/ai-karilaa` command. Each user needs their own installation and pairing. The client, its files and its systemd service run under that user's account. If you decline or sudo is unavailable, the installer places the command in `~/.local/bin`. If necessary, add that directory to your shell's PATH with `export PATH="$HOME/.local/bin:$PATH"`. Run `ai-karilaa register` to retry registration.

| Command | What it does |
| --- | --- |
| `ai-karilaa status` | Show the client and Codex versions, pairing, service and local Full access state. |
| `ai-karilaa start`, `stop` or `restart` | Manage the systemd user service. |
| `ai-karilaa access` | Toggle Full access locally and restart the client. |
| `ai-karilaa pair` | Connect using a fresh code and reset Full access to off. |
| `ai-karilaa update --check` | Check for a newer client release. |
| `ai-karilaa update` | Install the latest stable client after confirmation. |
| `ai-karilaa codex version` | Show which version of Codex the client uses. |
| `ai-karilaa codex update` | Install or update the official Codex CLI and restart the client if running. |

Revoke the pairing on the website to remove the computer.

### Pairing help

Check that the website displayed above the code matches the website in setup. During an upgrade, setup offers your previous website and folder if the local pairing file is still available. You can paste the Computers page URL directly. Use a fresh code beginning with `K2.` and keep legacy pairing off. Requesting a new code replaces the previous one. Codes also expire after ten minutes or a server restart.

Connecting to a public website does not require local network discovery or Full access. On macOS, setup reads the computer name locally. If the default folder is inaccessible, select another writable folder.

## Updates

**Settings → Computers** shows the versions reported by each connected client. When a newer stable version is available, choose the component to update and confirm. The client must be idle. Only the two built-in updaters can be requested. The website cannot supply an installer, URL or command. A pinned `AI_KARILAA_CODEX` installation requires manual updates. Check the reported version after the client reconnects.

Install the current release manually once if you still use v0.0.1. On Windows and Mac, **Update** checks for a newer stable GitHub release at startup and every four hours. It stays disabled while current or busy. When you choose to update, the client verifies the download digest and signing identity before installing. Automatic replacement requires a signed installation. On a Mac, place the application in a writable Applications folder first.

On Linux, use `ai-karilaa update`. If upgrading from v0.0.2, run `~/.local/lib/ai-karilaa/update.sh` once. Updates preserve compatible pairings and local access choices. An older pairing may need a new code. If prompted, run `ai-karilaa pair` to reconnect.

## Download a test build

Sign in to GitHub and open a successful `main` push in [Desktop client CI](https://github.com/karilaa-dev/ai-karilaa-client/actions/workflows/client-ci.yml). Under **Artifacts**, choose the Windows x64 setup EXE, Apple Silicon DMG, or Linux archive for your CPU (`x86_64` or `aarch64`). Each package uses a separate Codex CLI installation. Follow the platform instructions above.

Test downloads are kept for 14 days. Windows test installers are unsigned. Mac test builds use an ad hoc signature and have no Apple notarization. Use a disposable test computer.

## Build and test

The runtime is written in [Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26). Blood libraries provide HTTP, WebSockets, TLS, JSON, process and file handling. The Windows tray and macOS menu bar use Blood's native bindings to the OS interfaces. CI uses Bun to fetch a pinned official Codex CLI for discovery tests only. The runtime and release packages use the existing local Codex installation.

Install the pinned Blood toolchain, a compatible Clang. In the repository root, run these checks.

```sh
blood pkg fetch
blood load .
blood test
```

Build on the target platform. The scripts produce local test packages in `dist/`.

| Target | Build command | Additional tools |
| --- | --- | --- |
| Windows | `./scripts/package-windows.ps1` | PowerShell 7, Windows SDK, Inno Setup 6 |
| macOS | `./scripts/package-macos.sh` | Xcode command line tools |
| Linux | `./scripts/package-linux.sh` | Bash, tar, gzip |

The desktop CI workflow builds on all four platforms. Windows checks installation, setup and uninstall in an isolated profile. macOS loads AppKit, creates the menu and template image, and verifies the disk image. Linux checks the installer with a simulated user service manager. Never use CI test artifacts as public downloads.

## Releases

Release automation lives in this repository. A push to main runs tests. Only a manual **Release desktop clients** run from main can sign and publish. Supply the exact version from `VERSION`. The workflow verifies the commit and unused version, reruns CI, signs and timestamps the Windows binaries and installer, signs and notarizes the Mac app and disk image, and packages Linux for both architectures. The Windows and Apple jobs have separate protected environments.

The workflow downloads the draft assets and checks them against `SHA256SUMS` before publishing a stable release here. The website looks for these published assets. No bot branch or deployment tag changes.
