"""Exercise discovery against a pinned, external CLI on a clean CI host."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent.parent
windows = sys.platform == "win32"
worker = Path(sys.argv[1]).resolve()
if sorted(worker.parent.iterdir()) != [worker]:
    raise SystemExit("Unexpected bundled executable or asset in core")
name = "codex.exe" if windows else "codex"
cli, = (root / "node_modules" / "@openai").glob(f"codex-*/vendor/*/bin/{name}")
with tempfile.TemporaryDirectory() as profile:
    env = os.environ.copy()
    env.update(HOME=profile, LOCALAPPDATA=profile, XDG_CONFIG_HOME=profile,
               CODEX_HOME=str(Path(profile) / ".codex"))
    env.pop("AI_KARILAA_CODEX", None)
    env["PATH"] = str(cli.parent) + os.pathsep + env["PATH"]
    subprocess.run([worker, "check"], env=env, cwd=profile, timeout=75, check=True)
    invalid_paths = [name, str(Path(profile) / name)]
    if not windows:
        outdated = Path(profile) / "old-codex"
        outdated.write_text("#!/bin/sh\ncase $1 in --version) echo 'codex-cli 0.10.0' ;; *) echo '--listen' ;; esac\n")
        outdated.chmod(0o700)
        invalid_paths.append(str(outdated))
    for invalid in invalid_paths:
        env["AI_KARILAA_CODEX"] = invalid
        result = subprocess.run([worker, "check"], env=env, cwd=profile, timeout=75)
        if result.returncode != 43:
            raise SystemExit("Missing or untrusted CLI accepted")
print("Installed Codex CLI detected and invalid overrides rejected.")
