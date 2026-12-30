"""Bootstrap the pinned compiler on a clean GitHub Actions runner."""
import hashlib
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

VERSION = "0.0.28"
ARCHIVES = {
    "linux": ("linux-x86_64.tar.gz", "6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b"),
    "darwin": ("macos-arm64.tar.gz", "67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1"),
    "win32": ("windows-x86_64.zip", "096ab95093b94792736121437f43f5eed7a240d14030196c126db79dd1f6aa0b"),
}
base = f"https://github.com/anomalyco/blood/releases/download/v{VERSION}"
directory = Path(tempfile.mkdtemp(dir=os.environ["RUNNER_TEMP"]))
root = directory / "toolchain"


def fetch(url, digest):
    dest = directory / url.rsplit("/", 1)[1]
    subprocess.run(["curl", "--fail", "--location", "--silent", "--show-error", "--retry", "3",
                    "--proto", "=https", "-o", str(dest), url], check=True)
    if hashlib.sha256(dest.read_bytes()).hexdigest() != digest:
        raise RuntimeError("Unexpected Blood compiler digest")
    return dest


suffix, checksum = ARCHIVES[sys.platform]
if sys.platform == "linux" and platform.machine() == "aarch64":
    suffix, checksum = "linux-arm64.tar.gz", "657610f36a2c0b04148a651f2f1308f58ef304e11f2991a4b7e0ad2207db1bce"
archive = fetch(f"{base}/blood-{VERSION}-{suffix}", checksum)
if sys.platform == "win32":
    installer = fetch(f"https://raw.githubusercontent.com/anomalyco/blood/v{VERSION}/tools/install/install.ps1",
                      "f61a2ef0cac6a53b01fede3aec66e14a67085d99371b6b1c7f7e8d3a12a784af")
    sums = fetch(f"{base}/SHA256SUMS.txt", "4aeba791cf32f29ca111e3b9774d04d0cbb91a7f79244fd4e271384c8a890150")
    subprocess.run(["pwsh", "-NoProfile", "-File", installer, "-Version", VERSION, "-InstallRoot", root,
                    "-NoPathUpdate", "-ArchivePath", archive, "-ChecksumsPath", sums, "-ExpectedSha256", checksum],
                   check=True)
    root /= "bin"
else:
    root.mkdir()
    subprocess.run(["tar", "-xzf", archive, "-C", root], check=True)
with open(os.environ["GITHUB_PATH"], "a", encoding="utf-8") as output:
    print(root, file=output)
