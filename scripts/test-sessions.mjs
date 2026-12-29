// Loopback-only exercise of the native worker, authenticated channel, tray pipe and Codex.
import assert from "node:assert/strict";
import { createCipheriv, createDecipheriv, hkdfSync, randomBytes, randomUUID } from "node:crypto";
import { EventEmitter, on } from "node:events";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const windows = process.platform === "win32";
const source = resolve(process.argv[2]);
const root = resolve(import.meta.dir, "..");
const version = readFileSync(join(root, "VERSION"), "utf8").trim();
const codexVersion = JSON.parse(readFileSync(join(root, "package.json"), "utf8")).devDependencies["@openai/codex"];
const glob = new Bun.Glob("node_modules/@openai/codex-*/vendor/*/bin/" + (windows ? "codex.exe" : "codex"));
const binaries = [...glob.scanSync({ cwd: root, absolute: true, followSymlinks: true })];
assert.equal(binaries.length, 1, "Expected one pinned native Codex CLI");

// An independent protocol peer using the same wire format as the web server.
const aad = Buffer.from("ai-karilaa/v2");
const randomKey = () => randomBytes(32).toString("base64");
const shared = randomBytes(32);
const serverKey = randomKey();
const peer = randomKey();
function channel(context) {
  const derive = role => Buffer.from(hkdfSync("sha256", shared, context, "ai-karilaa/v2/" + role, 32));
  const outbound = derive("server"), inbound = derive("client");
  const nonce = i => Buffer.from(String(i).padStart(12, "0"));
  let sent = 0, received = 0;
  return {
    encode(message) {
      const cipher = createCipheriv("aes-256-gcm", outbound, nonce(sent++));
      cipher.setAAD(aad);
      return Buffer.concat([cipher.update(JSON.stringify(message)), cipher.final(), cipher.getAuthTag()]).toString("base64");
    },
    decode(frame) {
      const data = Buffer.from(frame, "base64");
      assert.equal(frame, data.toString("base64"));
      const cipher = createDecipheriv("aes-256-gcm", inbound, nonce(received++));
      cipher.setAAD(aad);
      cipher.setAuthTag(data.subarray(-16));
      return JSON.parse(Buffer.concat([cipher.update(data.subarray(0, -16)), cipher.final()]).toString("utf8"));
    },
  };
}

const events = new EventEmitter();
const queue = on(events, "socket");
const server = Bun.serve({
  hostname: "127.0.0.1", port: 0, development: false,
  fetch(request, server) {
    if (new URL(request.url).pathname === "/api/device/live" && server.upgrade(request, { data: request.headers })) return;
    return new Response(null, { status: 404 });
  },
  websocket: {
    open(ws) { events.emit("socket", "open", ws); },
    message(ws, data) { events.emit("socket", "message", ws, data); },
    close(ws) { events.emit("socket", "close", ws); },
  },
});
async function next(expected, socket) {
  const { value: [kind, ws, data] } = await queue.next();
  assert.equal(kind, expected);
  if (socket) assert.equal(ws, socket);
  return expected === "open" ? ws : data;
}

const profile = realpathSync(mkdtempSync(join(tmpdir(), "karilaa-sessions-")));
const project = join(profile, "My project");
const state = join(profile, process.platform === "darwin" ? "Library/Application Support" : "", "AI Karilaa");
const config = join(state, "connection.json");
const challenges = new Set();
async function connect(pinned = true) {
  const ws = await next("open");
  assert(existsSync(config), "An unauthenticated disconnect must preserve the pairing");
  assert.equal(ws.data.get("x-client-protocol"), "2");
  assert.equal(ws.data.get("x-device-key"), peer);
  for (const name of ["authorization", "x-device-full", "x-device-auto", "x-windows-sandbox"]) assert(!ws.data.has(name));
  const nonce = ws.data.get("x-device-nonce");
  assert.match(nonce, /^[A-Za-z0-9+/]{43}=$/);
  assert(!challenges.has(nonce), "Expected a fresh client nonce");
  challenges.add(nonce);
  const challenge = randomKey();
  const { encode, decode } = channel(["live", serverKey, peer, nonce, challenge].join("/"));
  const reply = async () => decode(await next("message", ws));
  ws.sendText(challenge);
  const hello = await reply();
  assert.equal(hello.action, "capabilities");
  assert.equal(hello.full, false);
  assert.equal(hello.sandbox, windows ? "mxc" : "");
  assert.equal(hello.clientVersion, version);
  assert.equal(hello.codexVersion, codexVersion);
  assert.equal(hello.clientUpdate, true);
  assert.equal(hello.codexUpdate, !pinned, "Pinned Codex paths cannot be replaced remotely");
  return { ws, encode, reply, hello };
}

async function check() {
  const select = { action: "prepare", mode: "auto", folder: project, id: randomUUID(), session: randomUUID() };
  const tamper = await connect();
  const modified = Buffer.from(tamper.encode({ action: "revoke" }), "base64");
  modified[modified.length - 1] ^= 1;
  tamper.ws.sendText(modified.toString("base64"));
  await next("close", tamper.ws);

  const replay = await connect();
  const firstFrame = replay.encode(select);
  replay.ws.sendText(firstFrame);
  const proof = await replay.reply();
  assert.equal(proof.id, select.id);
  assert.equal(proof.ok, true);
  // Windows can give Bun a short TEMP path. The website always uses the
  // canonical project path returned by prepare for commands and transfers.
  const folder = proof.folder;
  assert.equal(readFileSync(join(folder, "scope.txt"), "utf8"), peer);
  const key = { action: "key", mode: "auto", folder, id: randomUUID() };
  replay.ws.sendText(firstFrame);
  await next("close", replay.ws);

  // Even at the correct sequence number, a prior connection's frame must fail.
  const reconnect = await connect();
  reconnect.ws.sendText(firstFrame);
  await next("close", reconnect.ws);

  const { ws, encode, reply, hello } = await connect();
  const send = message => ws.sendText(encode(message));
  const refresh = randomUUID();
  send({ id: refresh, action: "refresh" });
  assert.deepEqual(await reply(), hello);
  assert.equal((await reply()).id, refresh);
  send({ id: randomUUID(), action: "update-codex" });
  assert.equal((await reply()).ok, false);
  const first = randomUUID(), second = randomUUID();
  for (const session of [first, second]) {
    const id = randomUUID();
    send({ action: "open", mode: "auto", folder, session, id });
    const opened = await reply();
    assert.equal(opened.id, id);
    assert.equal(opened.ok, true);
  }
  send({ id: randomUUID(), action: "update-client" });
  assert.equal((await reply()).ok, false, "An update must not interrupt active sessions");
  // The unsandboxed request must be rejected before reaching the child.
  send({ action: "packet", id: first, packet: { method: "process/start", params: { sandbox: null } } });
  assert.deepEqual(await reply(), { id: first, executorError: "sandbox" });
  send({ action: "packet", id: second, packet: {
    id: 1, method: "initialize", params: { clientName: "test", resumeSessionId: null },
  } });
  const answer = await reply();
  assert.equal(answer.id, second);
  assert("result" in answer.packet);
  send({ action: "close", id: randomUUID(), session: second });
  send(key);
  assert.equal((await reply()).ok, true);
  send({ action: "revoke" });
}

let child, timer;
try {
  const core = join(profile, "core");
  mkdirSync(core);
  const worker = join(core, windows ? "ka-client.exe" : "ka-client");
  copyFileSync(source, worker);
  writeFileSync(join(process.platform === "linux" ? profile : core, "VERSION"), version);
  mkdirSync(project);
  writeFileSync(join(project, "scope.txt"), peer);
  mkdirSync(state, { recursive: true });
  writeFileSync(config, JSON.stringify({
    Origin: server.url.origin, Key: shared.toString("base64"), Server: serverKey, Peer: peer, Folder: project,
  }), { mode: 0o600 });
  if (windows) writeFileSync(join(state, "sandbox.txt"), "mxc");
  function start(pinned = true) {
    const env = { ...process.env, HOME: profile, USERPROFILE: profile, LOCALAPPDATA: profile, XDG_CONFIG_HOME: profile,
      CODEX_HOME: join(profile, ".codex"), AI_KARILAA_CODEX: binaries[0] };
    if (!pinned) delete env.AI_KARILAA_CODEX;
    child = Bun.spawn([worker, "tray"], { env, cwd: profile, stdin: "ignore", stdout: "pipe", stderr: "inherit" });
    return child;
  }
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error("Authenticated client test timed out")), 60_000);
  });
  // Exit codes delegate to the native tray. Never invoke a real installer here.
  writeFileSync(join(state, "codex.path"), binaries[0]);
  for (const [operation, expected] of [["update-client", 44], ["update-codex", 45]]) {
    const proc = start(false);
    const session = await Promise.race([connect(false), timeout]);
    const id = randomUUID();
    session.ws.sendText(session.encode({ id, action: operation }));
    const result = await Promise.race([session.reply(), timeout]);
    assert.equal(result.ok, true);
    assert.equal(result.id, id);
    assert.equal(await Promise.race([proc.exited, timeout]), expected);
    await Promise.race([next("close", session.ws), timeout]);
    assert(existsSync(config));
  }
  start();
  const [, , activity] = await Promise.race([
    Promise.all([check(), child.exited.then(code => assert.equal(code, 42)), new Response(child.stdout).text()]), timeout,
  ]);
  assert(!existsSync(config), "Authenticated revocation must forget the pairing");
  assert.match(activity, /^0*10+$/, "Expected one busy period followed by idle");
  console.log("Authenticated handshake, tamper and replay rejection, session isolation, tray activity and revocation passed.");
} finally {
  clearTimeout(timer);
  if (child && child.exitCode === null) { child.kill(); await child.exited; }
  await server.stop(true);
  rmSync(profile, { recursive: true, force: true });
}
