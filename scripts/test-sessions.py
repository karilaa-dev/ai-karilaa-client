"""Loopback-only smoke check with the real worker, tray pipe and Codex process."""
import base64
import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import uuid


def frame(stream, msg):
    data = json.dumps(msg).encode()
    if len(data) > 125:
        header = b"\x81\x7e" + len(data).to_bytes(2, "big")
    else:
        header = bytes([129, len(data)])
    stream.write(header + data)
    stream.flush()


def reply(stream):
    opcode, length = stream.read(2)
    assert opcode == 129 and length & 128
    length &= 127
    if length == 126:
        length = int.from_bytes(stream.read(2), "big")
    assert length < 8192
    key = stream.read(4)
    return json.loads(bytes(v ^ key[i % 4] for i, v in enumerate(stream.read(length))))


def check(listener, worker, profile, env):
    home = Path(profile)
    project = home / "My project"
    project.mkdir()
    state = home / "Library/Application Support" if sys.platform == "darwin" else home
    state = state / "AI Karilaa"
    state.mkdir(parents=True)
    port = listener.getsockname()[1]
    cfg = {"Origin": f"http://127.0.0.1:{port}", "Token": "x" * 43, "Folder": str(project)}
    (state / "connection.json").write_text(json.dumps(cfg))
    # No commands are executed by this test. Each worker refuses the
    # synthetic unsandboxed request before forwarding it to the child.
    if os.name == "nt":
        (state / "sandbox.txt").write_text("mxc")
    child = subprocess.Popen([worker, "tray"], env=env, cwd=profile, stdout=subprocess.PIPE)
    try:
        conn, _ = listener.accept()
        conn.settimeout(15)
        with conn, conn.makefile("rwb") as stream:
            assert stream.readline().startswith(b"GET /api/device/live ")
            headers = {}
            while (line := stream.readline().strip()):
                name, value = line.split(b":", 1)
                headers[name.lower()] = value.strip()
            assert b"x-device-full" not in headers
            accept = base64.b64encode(hashlib.sha1(headers[b"sec-websocket-key"] +
                                                  b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
            stream.write(b"HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\n"
                         b"Upgrade: websocket\r\nSec-WebSocket-Accept: " + accept + b"\r\n\r\n")
            stream.flush()
            first, second = str(uuid.uuid4()), str(uuid.uuid4())
            for session in (first, second):
                frame(stream, {"action": "open", "mode": "auto", "folder": str(project),
                               "session": session, "id": str(uuid.uuid4())})
                assert reply(stream)["ok"]
            frame(stream, {"action": "packet", "id": first,
                           "packet": {"method": "process/start", "params": {"sandbox": None}}})
            assert reply(stream) == {"id": first, "executorError": "sandbox"}
            frame(stream, {"action": "packet", "id": second, "packet": {
                "id": 1, "method": "initialize", "params": {"clientName": "test", "resumeSessionId": None}}})
            answer = reply(stream)
            assert answer["id"] == second and "result" in answer["packet"], list(answer.keys())
            frame(stream, {"action": "close", "id": str(uuid.uuid4()), "session": second})
            frame(stream, {"action": "key", "mode": "auto", "folder": str(project), "id": str(uuid.uuid4())})
            assert reply(stream)["ok"]
            stream.write(b"\x88\x02\x0f\xa1")
            stream.flush()
            output, _ = child.communicate(timeout=10)
            assert child.returncode == 42 and output.rstrip(b"0") == b"1" and output.endswith(b"0"), output
    finally:
        if child.poll() is None:
            child.kill()
            child.wait()


root = Path(__file__).resolve().parent.parent
worker = Path(sys.argv[1]).resolve()
cli, = (root / "node_modules/@openai").glob("codex-*/vendor/*/bin/" + ("codex.exe" if os.name == "nt" else "codex"))
with tempfile.TemporaryDirectory() as tmp, socket.socket() as listener:
    profile = str(Path(tmp).resolve())
    env = dict(os.environ, HOME=profile, USERPROFILE=profile, LOCALAPPDATA=profile, XDG_CONFIG_HOME=profile,
               CODEX_HOME=str(Path(profile) / ".codex"), AI_KARILAA_CODEX=str(cli))
    listener.bind(("127.0.0.1", 0))
    listener.settimeout(20)
    listener.listen()
    check(listener, worker, profile, env)
print("Tray transitions, sandbox rejection and surviving Codex session passed.")
