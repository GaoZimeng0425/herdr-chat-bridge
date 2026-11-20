import { afterEach, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { makeWhoisVerifier, checkListenHost } from "../../src/ws/whois";
import { ensureToken } from "../../src/token";

const cleanupDirs: string[] = [];
afterEach(() => {
  for (const d of cleanupDirs.splice(0)) rmSync(d, { recursive: true, force: true });
});

const fakeWhoisScript = join(import.meta.dir, "fakeTailscale.ts");

describe("whois 校验", () => {
  test("loopback 直接过", async () => {
    const verify = makeWhoisVerifier({ command: [process.execPath, fakeWhoisScript] });
    expect(await verify("127.0.0.1")).toBe(true);
    expect(await verify("::1")).toBe(true);
    expect(await verify("::ffff:127.0.0.1")).toBe(true);
  });

  test("whois 成功且 User.Name 解析 → 放行；expectedUser 匹配才放行", async () => {
    const verify = makeWhoisVerifier({ command: [process.execPath, fakeWhoisScript] });
    expect(await verify("100.119.43.15")).toBe(true); // fake 输出 gaozimeng0425@gmail.com
    const strict = makeWhoisVerifier({ command: [process.execPath, fakeWhoisScript], expectedUser: "gaozimeng0425@gmail.com" });
    expect(await strict("100.119.43.15")).toBe(true);
    const wrong = makeWhoisVerifier({ command: [process.execPath, fakeWhoisScript], expectedUser: "other@x.com" });
    expect(await wrong("100.119.43.15")).toBe(false);
  });

  test("whois 拒绝（exit != 0）→ 抛错（连接层按 4403 处理）", async () => {
    const verify = makeWhoisVerifier({ command: [process.execPath, fakeWhoisScript, "--deny"] });
    await expect(verify("100.1.2.3")).rejects.toThrow();
  });
});

describe("checkListenHost（启动时 tailscale IP 校验）", () => {
  test("loopback 监听跳过校验", () => {
    expect(checkListenHost("127.0.0.1", async () => ["100.1.1.1"])).resolves.toBe(true);
    expect(checkListenHost("localhost", async () => [])).resolves.toBe(true);
  });

  test("tailscale 地址匹配放行；不匹配拒绝（绝不退回 0.0.0.0）", async () => {
    const ips = async () => ["100.119.43.15"];
    expect(await checkListenHost("100.119.43.15", ips)).toBe(true);
    expect(await checkListenHost("0.0.0.0", ips)).toBe(false);
    expect(await checkListenHost("192.168.1.5", ips)).toBe(false);
  });
});

describe("ensureToken", () => {
  test("首次生成（600 权限），二次读取同一 token", () => {
    const dir = mkdtempSync(join(tmpdir(), "tok-"));
    cleanupDirs.push(dir);
    const path = join(dir, "token");
    const first = ensureToken(path);
    expect(first).toMatch(/^[0-9a-f]{64}$/);
    expect(statSync(path).mode & 0o777).toBe(0o600);
    expect(ensureToken(path)).toBe(first);
  });
});
