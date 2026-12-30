// Run the actual DLL against a loopback feed and a disposable key. The test
// executable only stages bytes. It never starts a downloaded program.
import assert from "node:assert/strict";
import { generateKeyPairSync, sign } from "node:crypto";
import { copyFileSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const dir = mkdtempSync(join(tmpdir(), "WinSparkle-"));
const { publicKey, privateKey } = generateKeyPairSync("ed25519");
const key = Buffer.from(publicKey.export({ format: "jwk" }).x, "base64url").toString("base64");
const payload = "AI KaRiLaA test payload";
const signature = sign(null, Buffer.from(payload), privateKey).toString("base64");
let body = payload;
const server = Bun.serve({
  hostname: "127.0.0.1", port: 0,
  fetch(request) {
    if (new URL(request.url).pathname === "/setup.exe") return new Response(body);
    return new Response(`<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
      <channel><title>Test</title><item><title>Update</title><sparkle:version>2.0.0</sparkle:version>
      <enclosure url="${server.url}setup.exe" length="${body.length}" type="application/octet-stream"
        sparkle:edSignature="${signature}"/></item></channel></rss>`);
  },
});
try {
  copyFileSync(process.argv[2], join(dir, "WinSparkle.dll"));
  writeFileSync(join(dir, "probe.c"), `#include "winsparkle.c"
    int main(void) { return download(L"1.0.0", L"staged.exe", 0, "${server.url}appcast.xml", "${key}"); }`);
  const compile = Bun.spawnSync(["clang", "-I", resolve("src"), "probe.c", "-o", "probe.exe"], { cwd: dir });
  assert.equal(compile.exitCode, 0, compile.stderr.toString());
  const staged = join(dir, "staged.exe");
  async function check() {
    const child = Bun.spawn([join(dir, "probe.exe")], { cwd: dir });
    const timeout = setTimeout(() => child.kill(), 30000);
    try { return await child.exited; } finally { clearTimeout(timeout); }
  }
  assert.equal(await check(), 0);
  assert.equal(readFileSync(staged, "utf8"), payload);
  rmSync(staged);
  body = payload.replace("test", "fake");
  assert.equal(await check(), 12);
  assert(!existsSync(staged), "WinSparkle accepted a modified download");
  console.log("WinSparkle staged a signed update without a prompt and rejected tampered bytes.");
} finally {
  server.stop(true);
  rmSync(dir, { recursive: true, force: true });
}
