"""One-off PR size comparison. Only build scratch copies. Never package them."""
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile


def edit(path, *changes):
    file = root / path
    s = file.read_text()
    for old, new in changes:
        if isinstance(old, tuple):
            start, end = old
            old = s[s.index(start):s.index(end, s.index(start) + len(start))]
        assert old in s, old
        s = s.replace(old, new)
    file.write_text(s)


def local_only():
    edit("src/maintenance.blood", ("clientUpdate: managed", "clientUpdate: false"))
    edit("src/link.blood",
         (('if req.action == "update-client"', 'if !send_frame'), '''if req.action == "update-codex" {
                    let ok = caps.codexUpdate && !active && tray
                    '''),
         ('maintenance = if client { 44 } else { 45 }', 'maintenance = 45'))
    edit("platform/windows/src/main.blood",
         ("        44 => .Update\n", ""), (("            if task == .Update", "            return task"), ""))
    edit("platform/macos/src/main.blood", (("                    if task == 44", "                    if task == 45"), ""))


def no_updater():
    # Keep Codex updates, the settings layout and native ABI placeholders.
    edit("src/main.blood", (('        if args.len() == 1 && args[0] == "check-update"', '        if args.len() == 2 && args[0] == "probe"'), ""))
    edit("src/updates.blood", ("if online && windows() { check_code(check_update()) } else { 0u8 }", "0u8"))
    edit("src/updates.blood", (("const REPO:", "fn download_cmd("), ""),
         (("fn redirected_version(", "fn newer_codex("), ""))
    updates = root / "src/updates.blood"
    s = updates.read_text()
    updates.write_text(s[:s.index('fn winsparkle(')])
    (root / "src/winsparkle.c").write_text('unsigned char ka_winsparkle(const void *v, const void *p, int probe) { return 12; }\n')
    edit("platform/windows/src/main.blood",
         (('        let options = std.sys.SpawnOptions.piped()\n        options.stderr = .Null\n        let monitor', '        loop {'), ""),
         ("        check_release(mut d, mut monitor)\n", ""),
         (("        if d.window.is_none() && panel.take_offer", "        // Keep confirmed"), ""),
         (", mut monitor: std.sys.IoChild", ""), (", mut monitor", ""),
         (("        if action == 5 && !d.model.available", "        if action == 1 &&"), ""))
    edit("platform/windows/src/setup.blood", (", mut monitor: std.sys.IoChild", ""),
         (("        check_release(mut d, mut monitor)", "        if action == .Cancel"), "        let action = step_panel(mut d)\n"))
    edit("platform/windows/src/update.blood", (("fn check_release(", "struct Activity"), ""))
    win = root / "platform/windows/src/update.blood"
    win.write_text(win.read_text().split("fn failed_update(")[0])
    (root / "platform/macos/sparkle.m").write_text('''#include <stdbool.h>
bool ka_sparkle_start(void) { return false; }
unsigned char ka_sparkle_check(bool start) { return 12; }
void ka_sparkle_install(bool approved) {}
''')
    edit("platform/macos/src/main.blood", ("Cocoa.sparkle_start()", "false"),
         (("                if selected(update)", "                if selected(login)"), ""),
         (("                let offer = !open_settings", "                    state.busy = busy"), """                let offer = false
                if open_settings {
                    show_settings = false
                    let state = read_settings(exe, home, false)
"""),
         (("                    if result == .Update", "                    lang = state.lang"), ""))
    edit("platform/macos/src/setup.blood", (("        let _ = poll_updates(mut discovery", "        let action = window.step"), ""),
         (("        if s.offer {", "        if action == .Cancel"), ""))
    edit("platform/panel/src/views.blood", ("    if s.offer { update_offer(s, mut v, background); return }\n", ""))
    edit("platform/panel/src/startup.blood", (("fn update_offer(", 'test "launch offers'), ""))
    edit("platform/macos/src/updates.blood", (("    if !d.checking && now", "\n}"), "    false"))


def count():
    total = 0
    for directory in ("src", "platform/windows", "platform/macos", "platform/panel"):
        for path in (root / directory).rglob("*"):
            if path.suffix not in {".blood", ".m", ".c"}:
                continue
            testing = False
            for line in path.read_text(encoding="utf-8").splitlines():
                if line.startswith("test "):
                    testing = True
                if not testing and line.strip() and not line.strip().startswith("//"):
                    total += 1
                if line == "}":
                    testing = False
    return total


def measure(name):
    print("Updater size", name, "runtime source lines", count(), flush=True)
    sizes = []
    for cwd, entry in ((root, "karilaa.main"), (root / "platform", "tray.main" if windows else "status.main")):
        if sys.platform == "linux":
            subprocess.run(["blood", "--frozen", "load", "."], cwd=cwd, check=True)
            continue
        binary = root / (entry + (".exe" if windows else ".bin"))
        subprocess.run(["blood", "--frozen", "build", entry, "--release", "-o", str(binary)], cwd=cwd, check=True)
        sizes.append(binary.stat().st_size)
    print("Updater size", name, "worker and tray bytes", sizes, "sum", sum(sizes), flush=True)


windows = sys.platform == "win32"
if not windows:
    os.environ["MACOSX_DEPLOYMENT_TARGET"] = "15.0"
with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as tmp:
    root = Path(tmp)
    for path in ("src", "platform"):
        shutil.copytree(path, root / path)
    for path in ("package.blood", "package.lock", "VERSION"):
        shutil.copy(path, root)
    measure("paired")
    local_only()
    measure("local")
    no_updater()
    measure("disabled")
