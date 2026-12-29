# AI KaRiLaA desktop client

**Beta for testing on disposable computers.** While the client runs, the connected website can read your files and run commands as you. The website owner may have that access too. Use a site you trust and keep sensitive data off the test computer. The [Blood TLS library](https://github.com/anomalyco/blood/blob/v0.0.26/pkg/tls/README.md) is pre-alpha and unaudited. Its maintainers advise against production use.

The website hosts the model, credentials for AI services, conversations and Codex orchestration. The client opens an outbound connection to that site, exchanges files and connects a local Codex executor to the server. Command output and files the assistant reads can reach the site. No inbound port or local AI account is needed.

## Connect a computer

1. Sign in to the website and choose **Settings → Computers → Add new computer**. You can also open this page from **Use a computer** in a new chat.
2. Select your operating system. Download a published installer from the site or [Releases](https://github.com/karilaa-dev/ai-karilaa-client/releases/latest). When no release exists, build a test copy using the instructions below.
3. Run setup. Enter the website's HTTPS origin, a single-use pairing code from your own account and a computer name. Choose a default folder for new chats. Never share the pairing code.
4. In a new chat choose **Use a computer**, select the connected device and optionally enter an existing absolute folder path on that device. Leave the path empty to create a separate folder for this chat inside your default folder.

**Auto** uses the native Codex sandbox to limit writes to the project. It can still read outside the folder. **Full access** can change files wherever your account can write. The site requires a warning and a five-second wait before you can accept Full access. Both modes run without per-command approval. The server controls the executor, so these controls depend on a trusted website.

### Windows 11 x64

Run `ai-karilaa-windows-x64-setup.exe` as your regular user. Start **AI KaRiLaA** after installation. Setup tests the Codex sandbox. If the first check fails, it asks before using the alternative Windows sandbox, which may need administrator approval. Setup stops if neither works.

### macOS 15 or later on Apple Silicon

Open `ai-karilaa-macos-arm64.dmg`, drag **AI KaRiLaA** to Applications and launch it. Choose the folder in the native picker. macOS can request permission when you first use protected folders or enable login items. The monochrome menu bar icon follows the system appearance.

On both desktop platforms, **Auto start** controls launch at login. **Disable Auto mode** blocks Auto sessions and leaves Full access available. **Close** disconnects the computer and stops its worker. Use **Settings → Computers** on the website to revoke the pairing. Relaunch the app after revocation to pair again.

### Linux x86-64 and ARM64

Use a regular user with a running systemd user manager. From the download directory, run the following without sudo.

```sh
tar -xzf "ai-karilaa-linux-$(uname -m).tar.gz"
cd "ai-karilaa-linux-$(uname -m)"
./install.sh
systemctl --user status ai-karilaa.service
```

The installer asks before enabling the service at login. Stop it with `systemctl --user stop ai-karilaa.service`. To block Auto mode, run `systemctl --user edit ai-karilaa.service`, add the following override and restart the user service.

```ini
[Service]
Environment=AI_KARILAA_OPTIONS=--disable-auto
```

Revoke the pairing on the website to remove the computer. Run the installer again to pair it with a fresh code.

## Download a test build

Sign in to GitHub and open a successful `main` push in [Desktop client CI](https://github.com/karilaa-dev/ai-karilaa-client/actions/workflows/client-ci.yml). Under **Artifacts**, choose the Windows x64 setup EXE, Apple Silicon DMG, or Linux archive for your CPU (`x86_64` or `aarch64`). Each is a complete package with the local executor. Follow the platform instructions above.

Test downloads are kept for 14 days. Windows test installers are unsigned. Mac test builds use an ad hoc signature and have no Apple notarization. Use a disposable test computer.

## Build and test

The runtime is written in [Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26). Blood libraries provide HTTP, WebSockets, TLS, JSON, process and file handling. The Windows tray and macOS menu bar use Blood's native bindings to the OS interfaces. The installer packages upstream Codex 0.180.0 and its platform helpers. Bun fetches that dependency at build time. No Bun runtime is needed on a user's computer.

Install the pinned Blood toolchain, a compatible Clang and Bun 1.5.0. In the repository root, run these checks.

```sh
bun install --frozen-lockfile --ignore-scripts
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
