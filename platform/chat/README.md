# AI KaRiLaA Chat for Mac

Open the disk image and drag **AI KaRiLaA Chat** into Applications. The app requires Apple Silicon and macOS 15 or later. This local test image has no Developer ID signature or notarization. Verify its checksum and source before opening it.

## Sign in

1. Choose **Sign in on the website**. Chat opens `https://aitg.karilaa.dev/chat/` in your default browser.
2. Sign in as usual with Telegram or a passkey, check the account shown, and approve the request you started. The chat window updates automatically.
3. To close the app session, use **Account → Sign out**. Your browser and any computer pairings stay signed in.

The matching website build must serve the desktop authorization routes and the chat consent page. Deploy the server and web assets together before using this image with the live site. A request to `GET /api/auth/desktop` returns `{"available":true,"pkce":"S256"}` when sign-in is configured.

The app uses a temporary loopback listener on `127.0.0.1` and a one-use code with PKCE. Only the app's separate session goes into the macOS Keychain. There is no embedded browser. The site remains responsible for passkey management, computer pairing and interactive browser sessions. The app opens those pages on request. It renders common response cards locally and offers a link to the original conversation for unsupported widgets.

## Computer access is optional

Every new chat starts in the cloud. **Settings → Computers → Use this Mac** opens a confirmation. Continue to open the separate AI KaRiLaA computer client if it is installed, or visit the website to install and pair it. Review the [computer client permissions](../../README.md#connection-security) first. With the computer client connected, choose a device, folder and access level from the cloud selector before starting a chat. Full access requires separate confirmation.

The Chat bundle contains the native Blood UI application, its assets and the private `chat-transport` process. The process handles HTTPS, Keychain sessions and requested attachments over pipes owned by Chat. It exits with Chat. The bundle includes no computer worker, Codex service, installer, background login item or admin dashboard. Microphone access is requested when you choose dictation.

## Build the unsigned test image

On an Apple Silicon Mac with Xcode Command Line Tools, Blood 0.0.26 and Go 1.24 or later on PATH, run from the repository root in a desktop session.

```sh
./scripts/package-chat-macos.sh
```

The script tests the transport and Blood package, builds both in release mode, creates an unsigned image containing the app and an Applications shortcut, verifies the image, mounts it read-only and briefly opens the native sign-in window. It uses ad-hoc signatures for Mach-O executables. The output is `dist/ai-karilaa-chat-<VERSION>-macos-arm64-unsigned.dmg`. It never signs in to an account, requests a certificate or publishes a release.

For development on Linux or macOS, run the following checks from the repository root.

```sh
(cd platform && blood pkg fetch && blood --frozen load . && blood --frozen test chat)
(cd platform/chat/transport && go vet ./... && go test -race ./...)
```

The Linux host for UI tests uses in-memory sessions with no microphone or system file picker. `chat.gallery.main` is a separate development entry point for rendering fixture screens. The packaged executable starts at `chat.main` and uses only the website API.

The checked-in brand images are derived from the website. Icon masks use Tabler Icons under the [MIT license](assets/Tabler-LICENSE.txt). To regenerate them, install the website's pinned dependencies and run `node scripts/chat-assets.mjs ../ai-tg-bot` from the client repository with ImageMagick and `rsvg-convert` available.
