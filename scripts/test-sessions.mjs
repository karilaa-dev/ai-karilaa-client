// Loopback-only exercise of the native worker, authenticated channel, tray pipe and Codex.
import assert from "node:assert/strict";
import { createCipheriv, createDecipheriv, createHash, createPublicKey, diffieHellman, generateKeyPairSync, hkdfSync, randomBytes, randomUUID } from "node:crypto";
import { EventEmitter, on } from "node:events";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, readlinkSync, realpathSync, rmSync, statSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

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
const identity = generateKeyPairSync("x25519");
const serverKey = Buffer.from(identity.publicKey.export({ format: "jwk" }).x, "base64url").toString("base64");
const invitation = randomBytes(16).toString("hex").toUpperCase();
let peer, shared, pairStatus = 403, pairRequests = 0;
let pendingEnrollment;
function channel(context) {
  const derive = role => Buffer.from(hkdfSync("sha256", shared, context, "ai-karilaa/v2/" + role, 32));
  const outbound = derive("server"), inbound = derive("client");
  const nonce = i => Buffer.from(String(i).padStart(12, "0"));
  let sent = 0, received = 0;
  return {
    encode(message) {
      const cipher = createCipheriv("aes-256-gcm", outbound, nonce(sent++));
      cipher.setAAD(aad);
      return Buffer.concat([cipher.update(typeof message === "string" ? message : JSON.stringify(message)), cipher.final(), cipher.getAuthTag()]).toString("base64");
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
  async fetch(request, server) {
    if (new URL(request.url).pathname === "/api/device/pair") {
      pairRequests++;
      assert.equal(request.method, "POST");
      assert.equal(request.headers.get("x-client-protocol"), "2");
      assert.equal(request.headers.get("x-chat-request"), "1");
      assert(!request.headers.has("authorization"));
      const body = await request.json();
      if (pairStatus !== 200) return new Response(null, { status: pairStatus });
      if (pendingEnrollment) {
        const hold = pendingEnrollment;
        pendingEnrollment = undefined;
        hold.started.resolve();
        await hold.finish.promise;
      }
      peer = body.peer;
      const publicKey = createPublicKey({ format: "jwk", key: {
        kty: "OKP", crv: "X25519", x: Buffer.from(peer, "base64").toString("base64url"),
      } });
      shared = diffieHellman({ privateKey: identity.privateKey, publicKey });
      const link = channel(["pair", serverKey, peer].join("/"));
      const proposed = link.decode(body.payload);
      assert.equal(proposed.name, "Test computer");
      assert.equal(proposed.code, invitation);
      assert.deepEqual(Object.keys(proposed).sort(), ["code", "defaultFolder", "name", "platform"]);
      return Response.json({ payload: link.encode("paired") });
    }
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
async function authenticate() {
  const ws = await next("open");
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
  return { ws, encode, reply };
}
async function connect(pinned = true) {
  const { ws, encode, reply } = await authenticate();
  assert(existsSync(config), "An unauthenticated disconnect must preserve the pairing");
  const hello = await reply();
  assert.equal(hello.action, "capabilities");
  assert.equal(hello.full, false);
  assert.equal(hello.sandbox, windows ? "mxc" : "");
  assert.equal(hello.clientVersion, version);
  assert.equal(hello.codexVersion, codexVersion);
  assert.equal(hello.uploadRevisions, true);
  assert.equal(hello.verifiedToolImageSnapshots, true);
  assert.equal(hello.clientUpdate, true);
  assert.equal(hello.codexUpdate, !pinned, "Pinned Codex paths cannot be replaced remotely");
  return { ws, encode, reply, hello };
}

// Feed the real Linux exec-server through the encrypted Blood relay. Use
// synthetic home files, never the runner's own home or Codex credentials.
async function checkLinuxAuto(session, folder, send, reply) {
  const rpc = packet => send({ action: "packet", id: session, packet });
  const receive = async () => {
    const message = await reply();
    assert.equal(message.id, session);
    assert.ok(message.packet, message.executorError);
    return message.packet;
  };
  const privateFile = join(profile, "outside.txt");
  writeFileSync(privateFile, "private");
  mkdirSync(join(profile, ".codex"), { recursive: true });
  writeFileSync(join(profile, ".codex", "private.txt"), "private");
  symlinkSync(privateFile, join(folder, "outside-link"));
  const url = path => pathToFileURL(path).href;
  rpc({ method: "initialized" });
  // App Server omits the sandbox on some metadata requests during Git discovery.
  rpc({ id: 2, method: "fs/getMetadata", params: { path: url(privateFile) } });
  const outside = await receive();
  assert.equal(outside.error?.code, -32004, `Outside metadata must be hidden. ${outside.error?.message ?? "Unexpected success"}`);
  rpc({ id: 3, method: "fs/getMetadata", params: { path: url(join(folder, "scope.txt")) } });
  assert.equal((await receive()).result?.isFile, true);
  const scope = { cwd: url(folder), workspaceRoots: [url(folder)] };
  const permissions = { type: "managed", network: "restricted", file_system: { type: "restricted", entries: [
    { access: "read", path: { type: "special", value: { kind: "minimal" } } },
    { access: "write", path: { type: "special", value: { kind: "project_roots" } } },
  ] } };
  const probe = `
    [[ -r scope.txt ]] || exit 1
    [[ ! -r "$HOME/outside.txt" && ! -r "$HOME/.codex/private.txt" && ! -r outside-link ]] || exit 2
    if echo changed > "$HOME/outside.txt" 2>/dev/null; then exit 3; fi
    pid_ns=$(readlink /proc/self/ns/pid) && [[ -n "$pid_ns" && "$pid_ns" != "$HOST_PID_NS" ]] || exit 4
    if (echo ping > /dev/tcp/127.0.0.1/${server.port}) 2>/dev/null; then exit 5; fi
    printf done > proof.txt
  `;
  rpc({ id: 4, method: "process/start", params: {
    processId: "auto", argv: ["/bin/bash", "--noprofile", "--norc", "-c", probe], cwd: scope.cwd, tty: false,
    env: { HOME: profile, PATH: "/usr/bin:/bin", HOST_PID_NS: readlinkSync("/proc/self/ns/pid") },
    sandbox: { ...scope, policyContext: scope, permissions, windowsSandboxLevel: "disabled", useLegacyLandlock: false },
  } });
  let started = false, exited = false;
  for (;;) {
    const packet = await receive();
    assert.equal(packet.error, undefined);
    if (packet.id === 4) started = packet.result?.sandboxType === "linuxSeccomp";
    if (packet.method === "process/exited") {
      assert.equal(packet.params.exitCode, 0, "Linux Auto isolation check failed");
      exited = true;
    }
    if (packet.method === "process/closed") break;
  }
  assert(started && exited);
  assert.equal(readFileSync(join(folder, "proof.txt"), "utf8"), "done");
  assert.equal(readFileSync(privateFile, "utf8"), "private");
  console.log("Linux Auto verified project writes, private files, metadata, PID and network isolation.");
}

// Independent browser peer. The desktop holds its completed temporary file
// until the caller can persist the opaque revision for later reconciliation.
async function checkComputerFiles(folder, send, reply) {
  const exchange = async (request, ok = true) => {
    const id = randomUUID();
    send({ id, folder, mode: "auto", ...request });
    const result = await reply();
    assert.equal(result.id, id);
    assert.equal(result.ok, ok, request.action);
    return result;
  };
  const rpc = async request => (await exchange(request)).data;
  const publicKey = createPublicKey({ format: "jwk", key: { kty: "OKP", crv: "X25519",
    x: Buffer.from(await rpc({ action: "key" }), "base64").toString("base64url") } });
  const browser = generateKeyPairSync("x25519");
  const secret = diffieHellman({ privateKey: browser.privateKey, publicKey });
  const peer = Buffer.from(browser.publicKey.export({ format: "jwk" }).x, "base64url").toString("base64");
  await checkSnapshots(folder, exchange, secret, peer);
  for (const edit of [false, true]) {
    const session = randomUUID();
    const path = ".karilaa-files/" + randomUUID() + "/" + session + "-doc.txt";
    const target = join(folder, path);
    const iv = randomBytes(12);
    const aes = Buffer.from(hkdfSync("sha256", secret, session, "ai-karilaa-file-v1/upload", 32));
    const cipher = createCipheriv("aes-256-gcm", aes, iv);
    cipher.setAAD(Buffer.from("0/1"));
    const data = Buffer.concat([iv, cipher.update("hello"), cipher.final(), cipher.getAuthTag()]).toString("base64");
    const revision = await rpc({ action: "upload", stage: true, offset: 0, end: true, session, path, peer, data });
    assert.match(revision, /^[a-f0-9]{64}$/);
    assert(!existsSync(target));
    await rpc({ action: "publish", session, path, data: revision });
    assert.equal(readFileSync(target, "utf8"), "hello");
    if (edit) writeFileSync(target, "HELLO");
    const discard = { action: "discard-upload", session, path, data: revision, limit: 5 };
    assert.equal(await rpc(discard), edit ? "changed" : "removed");
    if (edit) assert.equal(readFileSync(target, "utf8"), "HELLO");
    else {
      assert(!existsSync(target));
      assert.equal(await rpc(discard), "absent");
    }
  }
}

// Two views of the same path must still show their respective bytes after
// the source changes or disappears. Only a browser peer gets the plaintext.
async function checkSnapshots(folder, exchange, secret, peer) {
  const path = "frame.PNG";
  const first = randomUUID(), second = randomUUID();
  const digest = bytes => createHash("sha256").update(bytes).digest("hex");
  const image = readFileSync(join(root, "assets/icon-192.png"));
  const replacement = readFileSync(join(root, "assets/icon-512.png"));
  const target = join(folder, path);
  writeFileSync(target, image);
  const capture = { action: "snapshot", path, snapshot: first, limit: 12 * 1024 * 1024, snapshotSha256: digest(readFileSync(target)) };
  for (const snapshotSha256 of [undefined, "", "a".repeat(63), "g".repeat(64), capture.snapshotSha256.toUpperCase(), digest(replacement)]) {
    await exchange({ ...capture, snapshotSha256 }, false);
  }
  for (const fields of [{ snapshot: "" }, { snapshot: "invalid" }, { path: "../frame.PNG" }, { limit: image.length - 1 },
    { mode: "full" }, { path: ".git/frame.png" }, { path: "scope.txt" }]) {
    await exchange({ ...capture, ...fields }, false);
  }
  if (!windows) {
    symlinkSync(target, join(folder, "alias.png"));
    symlinkSync(folder, join(folder, "nested"));
    for (const bad of ["alias.png", "nested/frame.PNG"]) await exchange({ ...capture, path: bad }, false);
  }
  const result = await exchange(capture);
  assert.equal(result.data, "");
  assert.equal(result.size, image.length);
  const cache = join(state, "tool-images");
  const [name] = readdirSync(cache);
  assert.match(name, /^[a-f0-9]{64}$/);
  if (!windows) {
    assert.equal(statSync(cache).mode & 0o077, 0);
    assert.equal(statSync(join(cache, name)).mode & 0o077, 0);
  }
  // A later view of the same path can race a program overwriting the screenshot.
  const pending = { ...capture, snapshot: second, snapshotSha256: digest(readFileSync(target)) };
  writeFileSync(target, replacement);
  await exchange(pending, false);
  assert.deepEqual(readdirSync(cache), [name]);
  const updated = digest(readFileSync(target));
  await exchange({ ...capture, snapshotSha256: updated }, false);
  await exchange({ ...pending, snapshotSha256: updated });
  const stat = { action: "stat", path, snapshot: first };
  assert.equal((await exchange({ action: "stat", path })).size, replacement.length);
  await exchange({ ...stat, snapshot: "" }, false);
  await exchange({ ...stat, snapshot: randomUUID() }, false);
  await exchange({ ...stat, path: "other.png" }, false);
  mkdirSync(join(folder, "other"));
  await exchange({ ...stat, folder: join(folder, "other") }, false);
  await exchange({ ...stat, action: "read" }, false);
  writeFileSync(target, "<svg>content</svg>");
  await exchange({ ...capture, snapshot: randomUUID(), snapshotSha256: digest(readFileSync(target)) }, false);
  rmSync(target);
  for (const [snapshot, bytes] of [[first, image], [second, replacement]]) {
    assert.equal((await exchange({ ...stat, snapshot })).size, bytes.length);
    const session = randomUUID();
    const key = Buffer.from(hkdfSync("sha256", secret, session, "ai-karilaa-file-v1/preview", 32));
    const preview = { action: "preview", snapshot, path, session, peer, limit: 1024 * 1024 };
    await exchange({ ...preview, peer: "" }, false);
    const response = await exchange(preview);
    const data = Buffer.from(response.data, "base64");
    assert.equal(response.end, true);
    const decipher = createDecipheriv("aes-256-gcm", key, data.subarray(0, 12));
    decipher.setAAD(Buffer.from("0/1"));
    decipher.setAuthTag(data.subarray(-16));
    assert.deepEqual(Buffer.concat([decipher.update(data.subarray(12, -16)), decipher.final()]), bytes);
  }
  // Fill the remaining slots without hundreds of network round trips. The
  // first snapshot is oldest, so a new view must evict only that version.
  utimesSync(join(cache, name), 1_600_000_000, 1_600_000_000);
  for (let i = 0; i < 254; i++) writeFileSync(join(cache, i.toString(16).padStart(64, "0")), "fixture");
  writeFileSync(target, image);
  await exchange({ ...capture, snapshot: randomUUID() });
  assert.equal(readdirSync(cache).length, 256);
  await exchange(stat, false);
  assert.equal((await exchange({ ...stat, snapshot: second })).size, replacement.length);
  console.log("Private snapshots, path isolation, eviction and encrypted previews after screenshot replacement passed.");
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
  if (process.platform === "linux") await checkLinuxAuto(second, folder, send, reply);
  await checkComputerFiles(folder, send, reply);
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
  mkdirSync(state, { recursive: true });
  const offline = "http://127.0.0.1:1";
  const previous = JSON.stringify({ Origin: offline, Folder: project, Key: randomKey(), Peer: randomKey(), Server: randomKey() });
  writeFileSync(config, previous, { mode: 0o600 });
  const env = { ...process.env, HOME: profile, USERPROFILE: profile, LOCALAPPDATA: profile, XDG_CONFIG_HOME: profile,
    CODEX_HOME: join(profile, ".codex"), AI_KARILAA_CODEX: binaries[0] };
  const defaults = Bun.spawnSync([worker, "setup-defaults"], { cwd: profile, env });
  assert.equal(defaults.exitCode, 0);
  assert.equal(defaults.stdout.toString(), offline + "\n" + project + "\n");
  const settings = Bun.spawnSync([worker, "settings-local"], { cwd: profile, env });
  assert.equal(settings.exitCode, 0);
  assert.equal(settings.stdout.toString(), [version, codexVersion, "0", "0", ""].join("\n"));
  const code = ["K2", invitation, serverKey].join(".");
  async function enroll(address, token, expected) {
    const input = [address, token, "Test computer", project, ""].join("\n");
    const before = existsSync(config) ? readFileSync(config, "utf8") : undefined;
    const proc = Bun.spawn([worker, "setup"], { cwd: profile, env, stdin: Buffer.from(input), stdout: "pipe", stderr: "pipe" });
    const [result, out, err] = await Promise.all([proc.exited, new Response(proc.stdout).text(), new Response(proc.stderr).text()]);
    assert.equal(result, expected, "Unexpected setup result");
    assert(!out.includes(code) && !err.includes(code));
    if (expected !== 0) assert.equal(existsSync(config) ? readFileSync(config, "utf8") : undefined, before);
  }
  await enroll(server.url.origin, code, 75);
  assert.equal(pairRequests, 0, "A linked worker must not contact another website");
  assert.equal(readFileSync(config, "utf8"), previous);
  const cliBefore = join(state, "codex.path");
  writeFileSync(cliBefore, binaries[0]);
  const prefs = join(state, "tray.txt");
  writeFileSync(prefs, "login full");
  const disconnected = Bun.spawnSync([worker, "disconnect"], { cwd: profile, env: { ...env, AI_KARILAA_CODEX: "absent" } });
  assert.equal(disconnected.exitCode, 0);
  assert.equal(disconnected.stdout.toString().trim(), "offline");
  assert(!existsSync(config));
  assert.equal(readFileSync(cliBefore, "utf8"), binaries[0]);
  assert.equal(readFileSync(prefs, "utf8"), "login full");
  assert.equal(Bun.spawnSync([worker, "status"], { cwd: profile, env }).exitCode, 42);
  await enroll(server.url.origin + "/wrong", code, 44);
  await enroll(server.url.origin, "BAD-CODE", 45);
  assert.equal(pairRequests, 0);
  await enroll(server.url.origin + "/", code, 48);
  pairStatus = 429;
  await enroll(server.url.origin, code, 51);
  for (const [http, status] of [[400, 56], [404, 57], [415, 60], [502, 58]]) {
    pairStatus = http;
    await enroll(server.url.origin, code, status);
  }
  pairStatus = 200;
  const hold = pendingEnrollment = { started: Promise.withResolvers(), finish: Promise.withResolvers() };
  const first = enroll(server.url.origin + "/chat/?view=computers", code, 0);
  try {
    await Promise.race([hold.started.promise, first.then(() => { throw Error("Missing pairing attempt"); })]);
    await enroll(server.url.origin, code, 75);
  } finally { hold.finish.resolve(); }
  await first;
  await enroll(server.url.origin, code, 75);
  assert.equal(pairRequests, 7);
  const paired = JSON.parse(readFileSync(config, "utf8"));
  assert(!("Token" in paired));
  assert.equal(paired.Origin, server.url.origin);
  assert.equal(paired.Peer, peer);
  child = Bun.spawn([worker, "disconnect"], { cwd: profile, env, stdout: "pipe", stderr: "inherit" });
  const unlink = await Promise.race([authenticate(), child.exited.then(() => { throw Error("No unlink request"); })]);
  assert(!existsSync(config), "Clear local credentials before notifying the site");
  assert.deepEqual(await unlink.reply(), { action: "disconnect" });
  unlink.ws.sendText(unlink.encode({ action: "revoke" }));
  assert.equal(await child.exited, 0);
  assert.equal(await new Response(child.stdout).text(), "");
  await next("close", unlink.ws);
  await enroll(server.url.origin, code, 0);
  assert.notEqual(peer, paired.Peer, "Re-pairing must create a new identity");
  writeFileSync(join(project, "scope.txt"), peer);
  assert.equal(readFileSync(prefs, "utf8"), "login full");
  console.log("Single-site setup, concurrent pairing exclusion, offline disconnect, retained settings, retry and encrypted pairing passed.");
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
  assert.deepEqual(readdirSync(join(state, "tool-images")), [], "Revocation must clear local previews");
  assert.match(activity, /^0*10+$/, "Expected one busy period followed by idle");
  console.log("Authenticated handshake, tamper and replay rejection, session isolation, tray activity and revocation passed.");
} finally {
  clearTimeout(timer);
  if (child && child.exitCode === null) { child.kill(); await child.exited; }
  await server.stop(true);
  rmSync(profile, { recursive: true, force: true });
}
